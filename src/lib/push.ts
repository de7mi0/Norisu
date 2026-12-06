/**
 * Push notifications, so a freed seat reaches the customer rather than waiting
 * for them to open the app.
 *
 * Web Push to begin with: an installed page can be notified while it is
 * closed, which is the whole point, and it needs no app store and no developer
 * account. The Capacitor wrap will register a native device against the same
 * `push_subscriptions` table through the same `register_push_device()` call,
 * so only the sender's last hop changes.
 *
 * Like `lib/auth.ts`, every call answers with `PushFailure | null` rather than
 * throwing. Being refused permission is an ordinary outcome, not an exception,
 * and the codes are translated by the dictionaries so the reasons read in
 * Arabic too.
 *
 * Nothing here promises the customer anything unless `VITE_VAPID_PUBLIC_KEY`
 * is set. Without it there is no key to subscribe with and no worker deployed
 * to send, so the app keeps its existing honest wording instead of offering to
 * notify somebody and then not doing it.
 */
import { isNativeApp } from './native';
import {
  isNativePushAvailable,
  nativePermission,
  nativeSubscribe,
  nativeSyncExisting,
  nativeUnsubscribe,
} from './nativePush';
import { supabase } from './supabase';

const vapidPublicKey: string = import.meta.env.VITE_VAPID_PUBLIC_KEY ?? '';

/**
 * False until the sender can reach this device. In a browser that means VAPID
 * keys exist and the worker is deployed (supabase/README.md); in the phone apps
 * it means native push is switched on (`VITE_NATIVE_PUSH`, lib/nativePush.ts).
 */
export const isPushConfigured = isNativeApp() ? isNativePushAvailable() : Boolean(vapidPublicKey);

export interface PushFailure {
  code:
    | 'notConfigured'
    | 'unsupported'
    | 'denied'
    | 'dismissed'
    | 'notSignedIn'
    | 'network'
    | 'unknown';
  detail?: string;
}

/**
 * Whether this browser can do it at all.
 *
 * iOS is the case that matters: Safari only exposes `PushManager` once the
 * page has been added to the home screen, so this is false in the ordinary
 * browser there and true in the installed copy. That is a real limitation to
 * design around, not a bug — see `isInstalled()`.
 */
export function isPushSupported(): boolean {
  // Inside the native shell, web push is impossible — a system WebView has no
  // push service — and the phone uses Firebase instead (lib/nativePush.ts).
  // Until that is switched on the app says it cannot message you
  // (`waitlistNoPush`), which is true, and the seat is still held and still
  // waiting when the app is next opened.
  if (isNativeApp()) return isNativePushAvailable();

  return (
    typeof window !== 'undefined' &&
    'serviceWorker' in navigator &&
    'PushManager' in window &&
    'Notification' in window
  );
}

/** True when running from a home screen rather than a browser tab. */
export function isInstalled(): boolean {
  if (typeof window === 'undefined') return false;
  return (
    window.matchMedia?.('(display-mode: standalone)').matches === true ||
    // Safari's own, which predates the standard property.
    (window.navigator as Navigator & { standalone?: boolean }).standalone === true
  );
}

/** What the browser currently thinks, without asking again. */
export function permission(): NotificationPermission | 'unsupported' {
  if (!isPushSupported()) return 'unsupported';
  if (isNativeApp()) {
    const p = nativePermission();
    return p === 'prompt' ? 'default' : p;
  }
  return Notification.permission;
}

/**
 * The VAPID public key travels as base64url and the subscribe call wants raw
 * bytes. Public by design — it is the key the push service checks our messages
 * against, and it ships in the bundle like the Supabase publishable key.
 */
function keyBytes(base64url: string): Uint8Array {
  const padded = (base64url + '='.repeat((4 - (base64url.length % 4)) % 4))
    .replace(/-/g, '+')
    .replace(/_/g, '/');
  const raw = atob(padded);
  const bytes = new Uint8Array(raw.length);
  for (let i = 0; i < raw.length; i += 1) bytes[i] = raw.charCodeAt(i);
  return bytes;
}

function encodeKey(buffer: ArrayBuffer | null): string {
  if (!buffer) return '';
  const bytes = new Uint8Array(buffer);
  let binary = '';
  for (let i = 0; i < bytes.length; i += 1) binary += String.fromCharCode(bytes[i]);
  return btoa(binary).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

/**
 * Registers the worker. Safe to call on every load — the browser only installs
 * it once, and re-registering an unchanged file does nothing.
 */
export async function registerWorker(): Promise<ServiceWorkerRegistration | null> {
  if (!isPushSupported() || isNativeApp()) return null;
  try {
    // Relative, so it works from a domain root and from the /Norisu/ sub-path
    // GitHub Pages serves. The scope follows the directory it sits in.
    return await navigator.serviceWorker.register(
      new URL('sw.js', document.baseURI).toString(),
      { scope: new URL('.', document.baseURI).toString() },
    );
  } catch {
    return null;
  }
}

/** A short label so somebody can tell one of their own devices from another. */
function deviceLabel(): string {
  const ua = navigator.userAgent;
  const platform =
    /iPhone|iPad|iPod/.test(ua) ? 'iPhone'
    : /Android/.test(ua) ? 'Android'
    : /Macintosh/.test(ua) ? 'Mac'
    : /Windows/.test(ua) ? 'Windows'
    : 'Browser';
  return isInstalled() ? `${platform} (installed)` : platform;
}

async function saveSubscription(sub: PushSubscription): Promise<PushFailure | null> {
  if (!supabase) return { code: 'notConfigured' };
  const { error } = await supabase.rpc('register_push_device', {
    p_endpoint: sub.endpoint,
    p_p256dh: encodeKey(sub.getKey('p256dh')),
    p_auth: encodeKey(sub.getKey('auth')),
    p_platform: 'web',
    p_label: deviceLabel(),
  });
  if (!error) return null;
  // 42501 is the function's own "sign in first".
  if (error.code === '42501') return { code: 'notSignedIn' };
  return { code: 'network', detail: error.message };
}

/**
 * Get this browser's push subscription — creating one if it has none — and
 * record it against the signed-in account.
 *
 * The "creating one if it has none" is the whole point, and its absence was a
 * real bug: permission being granted does not mean a subscription exists.
 * Granting permission and then failing to save the row — offline for a moment,
 * signed out, the VAPID key not yet deployed — used to leave the browser
 * permanently in a state where permission said yes and no device was ever
 * registered, because every later attempt saw "granted" and concluded there
 * was nothing to do. One customer, six waitlist offers, no notifications, and
 * nothing anywhere reporting a problem.
 */
async function ensureSubscribed(
  registration: ServiceWorkerRegistration,
): Promise<PushFailure | null> {
  const existing = await registration.pushManager.getSubscription();
  const sub =
    existing ??
    (await registration.pushManager.subscribe({
      // Required by every browser: we may only push something the customer
      // actually sees. Silent background pushes are not on offer.
      userVisibleOnly: true,
      applicationServerKey: keyBytes(vapidPublicKey) as BufferSource,
    }));
  return saveSubscription(sub);
}

/**
 * Asks permission if it has not been given, then makes sure this browser is
 * registered to be notified.
 *
 * Safe to call when permission is already granted: `requestPermission()`
 * resolves immediately in that case, and going through here anyway is what
 * repairs a registration that failed the first time.
 *
 * Only ever call this from something the customer just did — joining the
 * waitlist — never on load. A permission prompt that arrives unprompted is the
 * one most people refuse, and a refusal is close to permanent: the browser
 * stops asking, and there is no way back except the site settings menu.
 */
export async function subscribe(): Promise<PushFailure | null> {
  if (!isPushConfigured) return { code: 'notConfigured' };
  if (!isPushSupported()) return { code: 'unsupported' };

  if (isNativeApp()) {
    const failure = await nativeSubscribe();
    return failure ? { code: failure } : null;
  }

  let granted: NotificationPermission;
  try {
    granted = await Notification.requestPermission();
  } catch (e) {
    return { code: 'unknown', detail: e instanceof Error ? e.message : undefined };
  }
  if (granted === 'denied') return { code: 'denied' };
  if (granted !== 'granted') return { code: 'dismissed' };

  const registration = await registerWorker();
  if (!registration) return { code: 'unsupported' };

  try {
    await navigator.serviceWorker.ready;
    return await ensureSubscribed(registration);
  } catch (e) {
    return { code: 'unknown', detail: e instanceof Error ? e.message : undefined };
  }
}

/**
 * Makes sure an account that has already granted permission has a device on
 * file, without ever prompting.
 *
 * Runs when an account appears, because a subscription made before signing in
 * belongs to nobody, push services rotate endpoints on their own schedule, and
 * — the case that actually bit — a browser can hold permission without ever
 * having completed a registration. `register_push_device()` is idempotent, so
 * this costs one request.
 */
export async function syncExisting(): Promise<void> {
  if (!isPushConfigured || !isPushSupported()) return;
  if (isNativeApp()) {
    await nativeSyncExisting();
    return;
  }
  if (Notification.permission !== 'granted') return;
  try {
    const registration = (await navigator.serviceWorker.getRegistration()) ?? (await registerWorker());
    if (!registration) return;
    await navigator.serviceWorker.ready;
    await ensureSubscribed(registration);
  } catch {
    // A browser that will not tell us is not worth an error on screen.
  }
}

/** Stops this browser being notified, here and in the database. */
export async function unsubscribe(): Promise<void> {
  if (!isPushSupported()) return;
  if (isNativeApp()) {
    await nativeUnsubscribe();
    return;
  }
  try {
    const registration = await navigator.serviceWorker.getRegistration();
    const sub = await registration?.pushManager.getSubscription();
    if (!sub) return;
    const endpoint = sub.endpoint;
    await sub.unsubscribe();
    await supabase?.rpc('forget_push_device', { p_endpoint: endpoint });
  } catch {
    // Nothing useful to say if the browser refuses; the row is harmless.
  }
}

/**
 * What to tell the customer, as one value the screens can switch on.
 *
 * `install` is the iPhone case and the reason this is not a boolean: Safari
 * hides push behind adding the page to the home screen, so the honest thing to
 * say there is "add Saloni to your home screen", not "your browser cannot do
 * this".
 */
export type PushState = 'off' | 'unsupported' | 'install' | 'ask' | 'on' | 'denied';

export function pushState(): PushState {
  if (!isPushConfigured) return 'off';
  if (!isPushSupported()) {
    // "Add it to your home screen" is the fix in an iPhone browser tab and
    // nonsense inside an installed app — the native build IS the installed
    // app, and adding it again would change nothing. It falls through to
    // `unsupported`, whose wording ("we can't message you yet") is exactly
    // right while native push is switched off.
    if (isNativeApp()) return 'unsupported';
    const ua = typeof navigator === 'undefined' ? '' : navigator.userAgent;
    const isApple = /iPhone|iPad|iPod/.test(ua);
    return isApple && !isInstalled() ? 'install' : 'unsupported';
  }
  const current = permission();
  if (current === 'granted') return 'on';
  if (current === 'denied') return 'denied';
  return 'ask';
}
