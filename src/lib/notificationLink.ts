// Pure, and kept apart from lib/nativePush.ts so scripts/test-notification-link.mjs
// can test it without a phone, a plugin or Supabase.

/**
 * Where a tapped notification should take the app.
 *
 * The worker sends the same link it sends a browser — on the website's own
 * address, `…/Norisu/?claim=<token>`. Inside the app that host is not the app
 * (it is `https://localhost`), and loading it would leave the app for the
 * browser. Only the query is the point — `?claim=` and `?salon=` are what the
 * app reads on load — so it is carried over onto the app's own address.
 * Anything else, including a link to another site, opens the app as it is.
 */
export function inAppTarget(link: string, here: string): string | null {
  try {
    const target = new URL(link, here);
    const params = new URLSearchParams();
    for (const key of ['claim', 'salon']) {
      const value = target.searchParams.get(key);
      if (value) params.set(key, value);
    }
    const query = params.toString();
    if (!query) return null;
    // From the app's own address, not URL.origin: the iPhone app runs at
    // capacitor://localhost, a scheme browsers give the origin "null" — which
    // made every tapped offer on an iPhone go to "null/?claim=…".
    const base = here.split(/[?#]/)[0];
    return `${base}?${query}`;
  } catch {
    return null;
  }
}
