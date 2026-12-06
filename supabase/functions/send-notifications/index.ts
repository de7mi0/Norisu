// Saloni — the worker that drains the notifications outbox.
//
// Claims a batch of due messages, pushes each to every device its owner has
// registered, and marks it sent or failed. All three steps go through database
// functions granted to service_role alone (0010, 0011), because draining the
// outbox means reading who is waiting and how to reach them.
//
// HONESTY ABOUT WHAT IS TESTED. This has delivered a push to an Android phone:
// claiming, composing, sending and marking sent have all run against a live
// push service. A note here once claimed that prematurely, on a report alone,
// while the cron job was answering 401 and this function was never being
// called — so it is worth saying what makes the claim safe now: a registered
// device exists, and the cron job gets a 200. Of its three parts:
//
//   * The words a customer reads are composed in ./message.ts, which is pure
//     and is covered by scripts/test-notification-text.mjs — 17 checks in both
//     languages, including the Gregorian calendar and Latin digits that have
//     gone wrong in this project before.
//   * The encryption and VAPID signing are web-push's, and its API was checked
//     rather than recalled: generateRequestDetails() on a real P-256
//     subscription returns a POST with Content-Encoding aes128gcm and a
//     `vapid t=` Authorization header, which is the protocol.
//   * Claiming, composing, sending and marking sent have run for real. Retiring
//     a dead endpoint has not: it needs a subscription the push service has
//     forgotten, which happens only after an uninstall or a revoked permission.
//
// Deploy:   supabase functions deploy send-notifications
// Schedule: every minute or two. Holds are 15 minutes, so anything slower
//           wastes them.
//
// Secrets (supabase secrets set NAME=value). None belong in .env, which is
// committed and inlined into the browser bundle:
//
//   SUPABASE_URL                the project URL — provided automatically
//   SUPABASE_SERVICE_ROLE_KEY   the secret key. Bypasses every policy. Also
//                               provided automatically, but Supabase now calls
//                               this a "legacy" variable and plans to retire
//                               it. If it ever comes back empty, set
//                               SALONI_SERVICE_KEY yourself to the sb_secret_
//                               value and this keeps working.
//   VAPID_PUBLIC_KEY            the public half — the same value as the app's
//                               VITE_VAPID_PUBLIC_KEY, or nothing will decrypt
//   VAPID_PRIVATE_KEY           the private half. Never anywhere else.
//   VAPID_SUBJECT               a mailto: or https: URL identifying you, which
//                               push services require so they can complain
import { createClient } from 'jsr:@supabase/supabase-js@2';
import webpush from 'npm:web-push@3';
import { composeEmail, composeMessage, type Locale, type OfferPayload, type PushMessage } from './message.ts';
import { fcmMessage, readFcmAnswer, readServiceAccount, sendUrl, signedAssertion, TOKEN_URL } from './fcm.ts';

const BATCH = 20;

interface Device {
  endpoint: string;
  p256dh: string;
  auth: string;
  platform: 'web' | 'ios' | 'android';
}

interface Claimed {
  id: string;
  channel: 'push' | 'whatsapp' | 'sms' | 'email';
  template: string;
  locale: Locale;
  payload: OfferPayload & { expires_at?: string };
  attempts: number;
  to_phone: string | null;
  to_name: string | null;
  devices: Device[];
  /** 0028: the address the person signs in with, for e-mail rows. */
  to_email?: string | null;
}

// SUPABASE_SERVICE_ROLE_KEY is injected by Supabase, but is now labelled a
// legacy variable on its way out. Rather than guess at the shape of whatever
// replaces it, fall back to a name we set ourselves — one secret to add on the
// day it disappears, instead of a worker that stops sending and says 401.
const serviceKey =
  Deno.env.get('SALONI_SERVICE_KEY') ?? Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');

if (!serviceKey) {
  throw new Error(
    'No service key. Set SALONI_SERVICE_KEY in Edge Function secrets to the ' +
      'project\'s sb_secret_ value.',
  );
}

const admin = createClient(Deno.env.get('SUPABASE_URL')!, serviceKey, {
  auth: { persistSession: false },
});

webpush.setVapidDetails(
  Deno.env.get('VAPID_SUBJECT') ?? 'mailto:hello@example.com',
  Deno.env.get('VAPID_PUBLIC_KEY')!,
  Deno.env.get('VAPID_PRIVATE_KEY')!,
);

/**
 * How long the push service should keep trying, in seconds.
 *
 * Bounded by the hold: a notification delivered after the seat has passed to
 * the next person is worse than none, because it is the kind that teaches
 * people to stop opening them. A phone that has been off for the whole hold
 * should simply never receive this.
 */
function ttlSeconds(payload: { expires_at?: string }): number {
  if (!payload.expires_at) return 600;
  const left = Math.floor((new Date(payload.expires_at).getTime() - Date.now()) / 1000);
  return Math.max(60, Math.min(left, 3600));
}

/**
 * The push services browsers actually use — the same list as 0029's
 * is_push_service_endpoint(). The database refuses anything else, and this
 * checks again because the worker is the side that makes the request: a row
 * that got past one check must not get past both. Without it, a registered
 * "device" at http://169.254.169.254/ was a request this worker made for
 * whoever registered it.
 */
const PUSH_SERVICE =
  /^https:\/\/(fcm\.googleapis\.com|updates\.push\.services\.mozilla\.com|web\.push\.apple\.com|[a-z0-9-]+\.notify\.windows\.com)\//;

function isPushServiceEndpoint(endpoint: string): boolean {
  return endpoint.length <= 1000 && PUSH_SERVICE.test(endpoint);
}

/**
 * Per device, and per message. A push service answers in well under a second;
 * a host that never answers used to hold the whole batch — everybody's
 * messages — until the function was killed. The database keeps ten devices
 * per account (0029); the slice is the same rule, held here too.
 */
const DEVICE_TIMEOUT_MS = 5000;
const MAX_DEVICES = 10;

/** True when the push service says this endpoint is gone for good. */
function isDead(status: number): boolean {
  return status === 404 || status === 410;
}

/**
 * E-mail through Resend's HTTP API (https://resend.com). Two secrets, both in
 * the function's settings and nowhere else:
 *
 *   RESEND_API_KEY   the key from the Resend dashboard
 *   EMAIL_FROM       e.g. "Saloni <bookings@your-domain.sa>" — on a domain
 *                    verified in Resend. A gmail.com address cannot be used:
 *                    providers refuse to send as a domain you do not control.
 *
 * Without them every e-mail row fails with a message saying so, which is what
 * the outbox shows rather than a silence.
 */
async function sendEmail(n: Claimed): Promise<void> {
  const key = Deno.env.get('RESEND_API_KEY');
  const from = Deno.env.get('EMAIL_FROM');
  if (!key || !from) throw new Error('e-mail not configured: set RESEND_API_KEY and EMAIL_FROM');
  if (!n.to_email) throw new Error('no e-mail address');
  const email = composeEmail(n.payload, n.locale);
  const response = await fetch('https://api.resend.com/emails', {
    method: 'POST',
    headers: { Authorization: `Bearer ${key}`, 'Content-Type': 'application/json' },
    body: JSON.stringify({ from, to: [n.to_email], subject: email.subject, text: email.text, html: email.html }),
  });
  if (!response.ok) {
    throw new Error(`resend ${response.status}: ${(await response.text()).slice(0, 200)}`);
  }
}

/**
 * The Android and iPhone apps, through Firebase Cloud Messaging (./fcm.ts).
 * Off until FCM_SERVICE_ACCOUNT is set; a phone that registered before then is
 * reported as such in the outbox rather than silently skipped.
 */
const fcmAccount = readServiceAccount(Deno.env.get('FCM_SERVICE_ACCOUNT'));
let fcmToken: { value: string; expires: number } | null = null;

/** Google's access token, reused until five minutes before it lapses. */
async function fcmAccessToken(): Promise<string> {
  if (!fcmAccount) throw new Error('FCM_SERVICE_ACCOUNT is not set');
  const now = Math.floor(Date.now() / 1000);
  if (fcmToken && fcmToken.expires - 300 > now) return fcmToken.value;
  const response = await fetch(TOKEN_URL, {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({
      grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer',
      assertion: await signedAssertion(fcmAccount, now),
    }),
    signal: AbortSignal.timeout(DEVICE_TIMEOUT_MS),
  });
  const body = await response.json().catch(() => ({}));
  if (!response.ok || typeof body.access_token !== 'string') {
    throw new Error(`google token ${response.status}: ${String(body.error ?? '').slice(0, 80)}`);
  }
  fcmToken = { value: body.access_token, expires: now + Number(body.expires_in ?? 3600) };
  return fcmToken.value;
}

async function sendNative(device: Device, push: PushMessage, ttl: number): Promise<'sent' | 'gone'> {
  const response = await fetch(sendUrl(fcmAccount!), {
    method: 'POST',
    headers: { Authorization: `Bearer ${await fcmAccessToken()}`, 'Content-Type': 'application/json' },
    body: JSON.stringify(fcmMessage(device.endpoint, push, ttl)),
    signal: AbortSignal.timeout(DEVICE_TIMEOUT_MS),
  });
  const body = await response.json().catch(() => null);
  const outcome = readFcmAnswer(response.status, body);
  if (outcome === 'failed') {
    const why = (body as { error?: { status?: string } } | null)?.error?.status ?? '';
    throw new Error(`fcm ${response.status} ${why}`.trim());
  }
  return outcome;
}

async function pushToDevices(n: Claimed): Promise<void> {
  if (n.devices.length === 0) throw new Error('no registered device');

  const push = composeMessage(n.payload, n.locale);
  const message = JSON.stringify(push);
  const ttl = ttlSeconds(n.payload);

  let delivered = 0;
  const problems: string[] = [];

  for (const device of n.devices.slice(0, MAX_DEVICES)) {
    // The native apps hold an FCM token, not a web-push endpoint. A failure on
    // one device never stops the others: one old phone must not block the
    // laptop that would have worked.
    if (device.platform === 'android' || device.platform === 'ios') {
      if (!fcmAccount) {
        problems.push(`${device.platform}: FCM_SERVICE_ACCOUNT not set`);
        continue;
      }
      try {
        if ((await sendNative(device, push, ttl)) === 'gone') {
          await admin.rpc('retire_push_device', { p_endpoint: device.endpoint });
          problems.push(`${device.platform}: gone, retired`);
        } else {
          delivered += 1;
        }
      } catch (e) {
        problems.push(`${device.platform}: ${(e as Error).message}`.slice(0, 120));
      }
      continue;
    }
    if (device.platform !== 'web') {
      problems.push(`${device.platform}: no sender`);
      continue;
    }
    if (!isPushServiceEndpoint(device.endpoint)) {
      problems.push('not a push service, skipped');
      continue;
    }
    try {
      await webpush.sendNotification(
        { endpoint: device.endpoint, keys: { p256dh: device.p256dh, auth: device.auth } },
        message,
        {
          TTL: ttl,
          timeout: DEVICE_TIMEOUT_MS,
          // web-push defaults this to "normal", which lets Android hold the
          // message until the phone next leaves Doze — in practice, until
          // somebody unlocks it. That is fine for a newsletter and useless for
          // a seat held for fifteen minutes, and it is exactly what makes a
          // push look like it "only works when the browser is open".
          //
          // "high" tells the push service to wake the device now. The Web Push
          // spec reserves it for messages the user would want interrupting
          // them for, which a seat about to be given away is.
          urgency: 'high',
        },
      );
      delivered += 1;
    } catch (e) {
      const status = (e as { statusCode?: number }).statusCode ?? 0;
      if (isDead(status)) {
        // Uninstalled, or permission revoked. The browser never tells us, so
        // this is the only moment we find out. Clear it out rather than
        // retrying it every offer forever.
        await admin.rpc('retire_push_device', { p_endpoint: device.endpoint });
        problems.push(`${status} gone, retired`);
      } else {
        problems.push(`${status || 'error'}: ${(e as Error).message}`.slice(0, 120));
      }
    }
  }

  // One device reached is a notification delivered. Only a clean sweep of
  // failures is a failure, or a customer with a dead old device would never be
  // told anything.
  if (delivered === 0) throw new Error(problems.join('; ') || 'no device accepted it');
}

/**
 * A shared word between the cron job and this function, if one is set.
 *
 * The function never looked at who was calling it. That cannot make it send
 * anything it should not — every row it sends was queued by the database, and
 * the payload is the database's — but anybody who knew the URL could make it
 * *run*, which spends the project's invocation budget and nothing else.
 *
 * Deliberately opt-in. Requiring a header the existing cron job does not send
 * would stop every notification the moment this deploys, which is a worse
 * outcome than the thing it fixes. Set SALONI_WORKER_SECRET in the function's
 * secrets and add the same value as an `x-saloni-worker` header on the cron
 * job — supabase/README.md has the SQL — and this closes. Until then it says
 * so in the response rather than pretending to be protected.
 */
const workerSecret = Deno.env.get('SALONI_WORKER_SECRET');

Deno.serve(async (request) => {
  if (workerSecret && request.headers.get('x-saloni-worker') !== workerSecret) {
    // No detail: a caller who guessed wrong learns only that they guessed.
    return Response.json({ error: 'not authorised' }, { status: 401 });
  }

  // Rows whose hold has lapsed or whose seat has been taken are filtered out
  // here rather than sent — see claim_pending_notifications().
  const { data, error } = await admin.rpc('claim_pending_notifications', { p_limit: BATCH });
  if (error) {
    return Response.json({ error: error.message }, { status: 500 });
  }

  const claimed = (data ?? []) as Claimed[];
  let sent = 0;
  let failed = 0;

  for (const n of claimed) {
    try {
      if (n.channel === 'email') {
        await sendEmail(n);
        await admin.rpc('mark_notification_sent', { p_id: n.id });
        sent += 1;
        continue;
      }
      if (n.channel !== 'push') {
        // WhatsApp is built in the database and switched off in
        // notification_settings.channels. If it is ever switched back on, this
        // is the branch to write — see docs/whatsapp-waitlist-template.md.
        // Saying so beats retrying a row five times in silence.
        throw new Error(`no sender for channel ${n.channel}`);
      }
      await pushToDevices(n);
      await admin.rpc('mark_notification_sent', { p_id: n.id });
      sent += 1;
    } catch (e) {
      await admin.rpc('mark_notification_failed', {
        p_id: n.id,
        p_error: e instanceof Error ? e.message : String(e),
      });
      failed += 1;
    }
  }

  // `guarded` is here so a glance at the cron job's own logs answers "is this
  // endpoint protected yet?" without reading the secrets page.
  return Response.json({ claimed: claimed.length, sent, failed, guarded: Boolean(workerSecret) });
});
