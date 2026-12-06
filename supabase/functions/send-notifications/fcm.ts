/**
 * Native push — the Android and iPhone apps — through Firebase Cloud Messaging.
 *
 * Both native apps register an FCM token (src/lib/nativePush.ts), so one sender
 * covers both: Firebase hands iPhone messages on to Apple with the APNs key the
 * owner uploaded to the Firebase project. The browser keeps web-push.
 *
 * What lives here is everything that can be decided without a network: reading
 * the service account, signing the token Google exchanges for an access token,
 * shaping the message, and reading Google's answer. index.ts does the fetching.
 * scripts/test-fcm.mjs tests this file, signature included, with no network.
 *
 * Secret (Edge Functions → Secrets), never in the repository or in a chat:
 *   FCM_SERVICE_ACCOUNT   the whole JSON file Firebase gives you under Project
 *                         settings → Service accounts → Generate new private key.
 *                         It is a key that can send to every Saloni phone.
 */

import type { PushMessage } from './message.ts';

export interface ServiceAccount {
  projectId: string;
  clientEmail: string;
  privateKeyPem: string;
}

/** The parts of the service account JSON that are used, or null if it is not one. */
export function readServiceAccount(raw: string | undefined): ServiceAccount | null {
  if (!raw) return null;
  try {
    const json = JSON.parse(raw) as Record<string, unknown>;
    const projectId = json.project_id;
    const clientEmail = json.client_email;
    const privateKeyPem = json.private_key;
    if (typeof projectId !== 'string' || typeof clientEmail !== 'string' || typeof privateKeyPem !== 'string') {
      return null;
    }
    if (!privateKeyPem.includes('PRIVATE KEY')) return null;
    return { projectId, clientEmail, privateKeyPem };
  } catch {
    return null;
  }
}

const SCOPE = 'https://www.googleapis.com/auth/firebase.messaging';
export const TOKEN_URL = 'https://oauth2.googleapis.com/token';

function base64url(bytes: Uint8Array): string {
  let binary = '';
  for (const b of bytes) binary += String.fromCharCode(b);
  return btoa(binary).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

const text = (value: string) => new TextEncoder().encode(value);

/** The PEM's base64 body as bytes (PKCS#8, which is what Google issues). */
function pemBytes(pem: string): Uint8Array<ArrayBuffer> {
  const body = pem
    .replace(/-----BEGIN [A-Z ]+-----/, '')
    .replace(/-----END [A-Z ]+-----/, '')
    .replace(/\\n/g, '')
    .replace(/\s+/g, '');
  const raw = atob(body);
  // Backed by a plain ArrayBuffer, which is what crypto.subtle.importKey takes.
  const out = new Uint8Array(new ArrayBuffer(raw.length));
  for (let i = 0; i < raw.length; i += 1) out[i] = raw.charCodeAt(i);
  return out;
}

/**
 * The signed JWT Google trades for an access token (RFC 7523): an hour's
 * validity, for the FCM scope only. `now` is in seconds, passed in so a test
 * can fix it.
 */
export async function signedAssertion(account: ServiceAccount, now: number): Promise<string> {
  const header = { alg: 'RS256', typ: 'JWT' };
  const claims = {
    iss: account.clientEmail,
    scope: SCOPE,
    aud: TOKEN_URL,
    iat: now,
    exp: now + 3600,
  };
  const unsigned =
    `${base64url(text(JSON.stringify(header)))}.${base64url(text(JSON.stringify(claims)))}`;
  const key = await crypto.subtle.importKey(
    'pkcs8',
    pemBytes(account.privateKeyPem),
    { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' },
    false,
    ['sign'],
  );
  const signature = await crypto.subtle.sign('RSASSA-PKCS1-v1_5', key, text(unsigned));
  return `${unsigned}.${base64url(new Uint8Array(signature))}`;
}

export function sendUrl(account: ServiceAccount): string {
  return `https://fcm.googleapis.com/v1/projects/${encodeURIComponent(account.projectId)}/messages:send`;
}

/**
 * The FCM v1 message for one device.
 *
 * Mirrors what web-push sends: the same title, body, link and tag, composed in
 * message.ts. `data.url` is what the app opens when the notification is tapped
 * (the claim link for a seat). High priority on both platforms for the reason
 * index.ts gives for web-push: a seat held fifteen minutes cannot wait for the
 * phone to leave Doze. The time to live is the hold's own, so a phone that has
 * been off for the whole hold never receives an offer that has passed.
 */
export function fcmMessage(token: string, push: PushMessage, ttlSeconds: number) {
  return {
    message: {
      token,
      notification: { title: push.title, body: push.body },
      data: { url: push.url, tag: push.tag, lang: push.lang },
      android: {
        priority: 'HIGH',
        ttl: `${Math.max(0, Math.floor(ttlSeconds))}s`,
        // A second message with the same tag replaces the first on the lock
        // screen rather than stacking, as the service worker does on the web.
        // The channel is the app's own high-importance one (nativePush.ts), so
        // a freed seat appears at the top of the screen rather than quietly in
        // the tray under "Miscellaneous".
        notification: { tag: push.tag, channel_id: 'saloni', icon: 'ic_stat_saloni', color: '#C9A227' },
      },
      apns: {
        headers: {
          'apns-priority': '10',
          'apns-expiration': String(Math.floor(Date.now() / 1000) + Math.max(0, Math.floor(ttlSeconds))),
          'apns-collapse-id': push.tag.slice(0, 64),
        },
        payload: { aps: { sound: 'default' } },
      },
    },
  };
}

export type FcmOutcome = 'sent' | 'gone' | 'failed';

/**
 * Google's answer, in the three things the worker does about it. A token the
 * app was uninstalled from comes back 404, or with the UNREGISTERED error code
 * — retire it, as index.ts does for a web endpoint the push service forgot.
 */
export function readFcmAnswer(status: number, body: unknown): FcmOutcome {
  if (status >= 200 && status < 300) return 'sent';
  if (status === 404) return 'gone';
  const details = (body as { error?: { details?: { errorCode?: string }[] } } | null)?.error?.details ?? [];
  if (details.some((d) => d?.errorCode === 'UNREGISTERED')) return 'gone';
  return 'failed';
}
