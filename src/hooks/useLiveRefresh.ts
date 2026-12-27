import { useEffect, useRef } from 'react';
import { isNativeApp } from '../lib/native';

/**
 * Keeps something on screen current without a restart.
 *
 * There is no realtime channel, so what somebody else did — a customer
 * booking, a salon confirming, a review — used to appear only when the app was
 * opened afresh. This re-reads every `everyMs` while the app is in front of
 * the person, and at once whenever it comes back to the front: a tab shown
 * again, a window focused, or the phone app resumed.
 *
 * Nothing runs while the app is in the background, so a phone left with the
 * app open in a pocket does not keep asking. `enabled` false stops all of it.
 */
export function useLiveRefresh(refresh: () => unknown, everyMs: number, enabled: boolean): void {
  const latest = useRef(refresh);
  useEffect(() => {
    latest.current = refresh;
  }, [refresh]);

  useEffect(() => {
    if (!enabled) return;
    let last = Date.now();
    const run = () => {
      last = Date.now();
      void latest.current();
    };
    const visible = () => document.visibilityState === 'visible';

    const timer = window.setInterval(() => {
      if (visible()) run();
    }, everyMs);
    // Coming back: re-read straight away, unless it was only seconds ago.
    const back = () => {
      if (visible() && Date.now() - last > 2000) run();
    };
    document.addEventListener('visibilitychange', back);
    window.addEventListener('focus', back);

    let removeResume: (() => void) | undefined;
    let cancelled = false;
    if (isNativeApp()) {
      void import('@capacitor/app').then(async ({ App }) => {
        const handle = await App.addListener('resume', back);
        if (cancelled) void handle.remove();
        else removeResume = () => void handle.remove();
      });
    }

    return () => {
      cancelled = true;
      window.clearInterval(timer);
      document.removeEventListener('visibilitychange', back);
      window.removeEventListener('focus', back);
      removeResume?.();
    };
  }, [enabled, everyMs]);
}
