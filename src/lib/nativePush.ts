/**
 * Push inside the Android and iPhone apps, through Firebase Cloud Messaging.
 *
 * The browser keeps web-push (`lib/push.ts`); a system WebView cannot do it.
 * Here the phone gets an FCM registration token from `@capacitor-firebase/
 * messaging` and records it with the same `register_push_device()` the browser
 * uses — platform 'android' or 'ios', no keys — so the database, the outbox and
 * the opt-outs are unchanged. The worker sends to Firebase, which hands iPhone
 * messages on to Apple (`supabase/functions/send-notifications/fcm.ts`).
 *
 * Off until `VITE_NATIVE_PUSH=true`. The app must not offer to notify anybody
 * until the server can actually send to a phone — FCM_SERVICE_ACCOUNT set and
 * the worker redeployed — or it would ask for a permission it never uses,
 * which is the failure CLAUDE.md §2 describes for the WebView. With the flag
 * off a phone behaves exactly as before: "we can't message you yet".
 *
 * The plugin is imported only when running inside the native shell, so the
 * website never loads it and keeps contacting nobody but Supabase.
 *
 * NOT RUN ON A PHONE from here — there is no device in the development sandbox.
 * The first real test is the owner's own phone, and CLAUDE.md says so.
 */
import { isNativeApp, nativePlatform } from './native';
import { inAppTarget } from './notificationLink';
import { supabase } from './supabase';

export const isNativePushEnabled = import.meta.env.VITE_NATIVE_PUSH === 'true';

/** Whether this is a phone app that can be notified at all. */
export function isNativePushAvailable(): boolean {
  return isNativePushEnabled && isNativeApp() && ['android', 'ios'].includes(nativePlatform());
}

type Permission = 'granted' | 'denied' | 'prompt';

/**
 * The last answer the phone gave. `lib/push.ts` reads it synchronously, as it
 * reads `Notification.permission` in a browser; `startNativePush()` fills it on
 * launch and every request updates it.
 */
let permission: Permission = 'prompt';
export function nativePermission(): Permission {
  return permission;
}

async function plugin() {
  const { FirebaseMessaging } = await import('@capacitor-firebase/messaging');
  return FirebaseMessaging;
}

function toPermission(state: string): Permission {
  if (state === 'granted') return 'granted';
  if (state === 'denied') return 'denied';
  return 'prompt';
}

function platform(): 'android' | 'ios' {
  return nativePlatform() === 'ios' ? 'ios' : 'android';
}

async function saveToken(token: string): Promise<'notSignedIn' | 'network' | null> {
  if (!supabase || !token) return 'network';
  const { error } = await supabase.rpc('register_push_device', {
    p_endpoint: token,
    p_p256dh: '',
    p_auth: '',
    p_platform: platform(),
    p_label: platform() === 'ios' ? 'iPhone app' : 'Android app',
  });
  if (!error) return null;
  return error.code === '42501' ? 'notSignedIn' : 'network';
}

/** Ask (if not asked yet), then register this phone. For `subscribe()` in lib/push.ts. */
export async function nativeSubscribe(): Promise<'denied' | 'notSignedIn' | 'network' | 'unknown' | null> {
  try {
    const messaging = await plugin();
    permission = toPermission((await messaging.requestPermissions()).receive);
    if (permission !== 'granted') return 'denied';
    const { token } = await messaging.getToken();
    return await saveToken(token);
  } catch {
    return 'unknown';
  }
}

/** Re-register a phone that already said yes, without asking. For an account appearing. */
export async function nativeSyncExisting(): Promise<void> {
  try {
    const messaging = await plugin();
    permission = toPermission((await messaging.checkPermissions()).receive);
    if (permission !== 'granted') return;
    const { token } = await messaging.getToken();
    await saveToken(token);
  } catch {
    // A phone that will not answer is not worth an error on screen.
  }
}

/** Stop notifying this phone, here and in the database. */
export async function nativeUnsubscribe(): Promise<void> {
  try {
    const messaging = await plugin();
    const { token } = await messaging.getToken();
    await messaging.deleteToken();
    await supabase?.rpc('forget_push_device', { p_endpoint: token });
  } catch {
    // The row is harmless; Firebase will report the token gone and the worker retires it.
  }
}

/** The Android notification channel; must match res/values/notification.xml and fcm.ts. */
const NATIVE_CHANNEL = 'saloni';

/**
 * On launch: learn what the phone allows, keep the token current (Firebase
 * rotates them), and open what a tapped notification points at. Safe to call
 * once; does nothing in a browser or with the flag off.
 */
export async function startNativePush(): Promise<void> {
  if (!isNativePushAvailable()) return;
  try {
    const messaging = await plugin();
    permission = toPermission((await messaging.checkPermissions()).receive);

    // Android files a notification under a channel the person can mute in the
    // phone's settings. Without one of our own it lands in "Miscellaneous" at
    // normal importance — no banner — which is wrong for a seat held fifteen
    // minutes. Created on every launch, which also renames it into the app's
    // current language; Android keeps the person's own choices for it.
    if (platform() === 'android') {
      const arabic = document.documentElement.lang === 'ar';
      await messaging.createChannel({
        id: NATIVE_CHANNEL,
        name: arabic ? 'الحجوزات والعروض' : 'Bookings and offers',
        description: arabic
          ? 'مقعد توفّر في قائمة الانتظار، وتأكيد الحجوزات وتذكيرها'
          : 'A freed seat from the waitlist, and booking confirmations and reminders',
        importance: 4,
        vibration: true,
      });
    }

    await messaging.addListener('tokenReceived', ({ token }) => {
      if (permission === 'granted') void saveToken(token);
    });

    await messaging.addListener('notificationActionPerformed', ({ notification }) => {
      const data = (notification?.data ?? {}) as { url?: unknown };
      const target = typeof data.url === 'string' ? inAppTarget(data.url, window.location.href) : null;
      // A full load, so the claim is read and stripped by the same code that
      // handles a link opened in a browser (AppContext's ?claim= effect).
      if (target && target !== window.location.href) window.location.assign(target);
    });
  } catch {
    // The plugin missing or refusing leaves the app exactly as it was without push.
  }
}
