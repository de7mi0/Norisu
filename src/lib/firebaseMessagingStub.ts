/**
 * Stands in for Google's `firebase/messaging` web library, which is never used.
 *
 * `@capacitor-firebase/messaging` ships a web implementation that imports it.
 * Saloni only loads that plugin inside the phone apps (lib/nativePush.ts), where
 * the native implementation answers and this file is never reached; on the web,
 * push is web-push (lib/push.ts). Installing the real library would add Google's
 * SDK to the site's build for nothing, so vite.config.ts points the import here.
 *
 * Every function refuses loudly, so if the web path were ever reached by
 * mistake it fails visibly rather than appearing to subscribe somebody.
 */
const refuse = (): never => {
  throw new Error('firebase/messaging is not bundled: native push runs only in the phone apps');
};

export const getMessaging = refuse;
export const getToken = refuse;
export const deleteToken = refuse;
export const isSupported = async (): Promise<boolean> => false;
export const onMessage = refuse;
