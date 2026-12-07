import { useEffect } from 'react';
import { isNativeApp } from '../lib/native';

/**
 * Dark or light icons in the phone's status bar and navigation bar.
 *
 * Inside the apps those bars are drawn over the strips `PhoneFrame` leaves at
 * the top and bottom, and their icons follow the PHONE's theme unless told
 * otherwise — so on a phone set to dark mode the clock came out white on the
 * app's near-white background, and on a light-mode phone it came out black on
 * the dark opening screen. Either way the clock was invisible on half the app.
 * This sets them from what the app is actually showing instead.
 *
 * Capacitor's names are about the BACKGROUND: `DARK` is light icons for a dark
 * background, `LIGHT` dark icons for a light one.
 *
 * A no-op in any browser, where the bars belong to the browser. The plugin is
 * part of `@capacitor/core` and is imported here rather than at the top so it
 * stays out of the web bundle, as `useHardwareBack` does with its own.
 */
export function useSystemBarStyle(tone: 'light' | 'dark') {
  useEffect(() => {
    if (!isNativeApp()) return;
    void (async () => {
      try {
        const { SystemBars, SystemBarsStyle } = await import('@capacitor/core');
        await SystemBars.setStyle({
          style: tone === 'dark' ? SystemBarsStyle.Dark : SystemBarsStyle.Light,
        });
      } catch {
        // Icons in the wrong colour are cosmetic; never take the app down for it.
      }
    })();
  }, [tone]);
}
