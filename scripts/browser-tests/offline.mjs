// Every check runs as if the real Supabase did not exist.
//
// On a developer's sandbox it does not: the proxy blocks supabase.co, so a page
// that is not stubbed falls back to the bundled sample catalogue — which is what
// several checks (15-search, the first half of 16) are written against. On a
// GitHub runner it DOES exist, and the live project answered with the owner's
// real salon, so the same checks saw a catalogue they never expected and failed.
// They passed locally and failed in CI for that reason alone.
//
// Making the host unresolvable inside Chromium puts every run on the sandbox's
// footing. page.route() stubs are unaffected — Playwright answers them before
// any DNS lookup — so a test that stubs Supabase still sees its stub, and one
// that does not sees "unreachable", wherever it runs.
export const OFFLINE_ARGS = ['--host-resolver-rules=MAP *.supabase.co ~NOTFOUND'];

// Every check also starts on the opening chooser, as the app did before it
// learned to remember the side a signed-in person last used (29-after-phone-test
// covers that). Without this, a check that reloads and expects the chooser
// would find itself already inside one side. Called once on the browser: every
// page it opens forgets the remembered side on each load.
export function forgetSideOnEveryPage(browser) {
  const forget = () => { try { window.localStorage.removeItem('saloni.mode'); } catch { /* none */ } };
  const newContext = browser.newContext.bind(browser);
  browser.newContext = async (...args) => {
    const ctx = await newContext(...args);
    await ctx.addInitScript(forget);
    return ctx;
  };
  browser.newPage = async (...args) => {
    const ctx = await browser.newContext(...args);
    const page = await ctx.newPage();
    // Closing the page closes the context it came with, as newPage's does.
    page.on('close', () => { void ctx.close(); });
    return page;
  };
}
