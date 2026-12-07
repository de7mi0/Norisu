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
