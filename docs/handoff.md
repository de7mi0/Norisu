# Where things stand — handoff for a new session (7 December 2026)

Read `CLAUDE.md` first; it is the full brief. This page is only what is in flight.

## Done recently (all merged or on `claude/dazzling-pasteur-keql98`)

- **Security audit** (OWASP-style) and every finding closed: migrations 0029–0031, the
  worker secret, Android backup off, a Content-Security-Policy on the site.
- **App-store reviewer sign-in** (`review-sign-in` Edge Function, 0031 lockout).
  Confirmed working against real Supabase by the owner.
- **CI**: `.github/workflows/tests.yml` runs every check on each pull request; the
  deploy waits for it.
- **Store listing drafts**: `docs/store-listing/` (text EN/AR, privacy answers,
  reviewer notes, 28 screenshots).
- **Native push** for the phone apps through Firebase Cloud Messaging: 0032, `fcm.ts`
  in the worker, `src/lib/nativePush.ts`. The owner applied 0032, set the
  `FCM_SERVICE_ACCOUNT` secret and redeployed the worker; `VITE_NATIVE_PUSH=true`.
- **The Android app runs on the owner's phone** (built on Windows, Android Studio,
  Java 21, USB).

## Next, in order

1. **Test on the phone** — `docs/android-app.md` "What to check on that first run":
   top of screen under the status bar, back button, Arabic layout, signing in.
   *Before testing (7 December):* the status-bar CSS was found to move nothing and
   was fixed (`.safe` in `global.css`, browser check 26), and the clock's colour now
   follows the screen (`hooks/useSystemBarStyle.ts`). Pull, `npm run android`, Run
   again before checking — the build on the phone predates it.
2. **Test native push on the phone** — `supabase/README.md` "Notifications in the
   Android and iPhone apps", step 5: join a waitlist, allow notifications, check
   `push_subscriptions` has an `android` row, cancel that slot from another account,
   expect the offer within a minute with the phone locked. If not,
   `select status, error from notifications order by created_at desc limit 5;`.
   Never seen working yet.
3. **Google Play**: build the signed release file (`docs/android-app.md` section 5),
   create the Play Console listing from `docs/store-listing/`.
4. **Apple** (enrolment approved, D-U-N-S 986475202 obtained): register bundle ID
   `com.saloni.app` with Push Notifications; create an APNs key and upload it to
   Firebase → Cloud Messaging; add the iOS app in Firebase; create the App Store
   Connect record. Still unanswered: was enrolment as an Organization or an Individual?
   The iOS project itself needs a Mac or a cloud build (e.g. Codemagic).

## Later

- Payments (Model A now: pay at the salon, Saloni invoices commission; Model B later
  via a SAMA-licensed gateway). **Add an app/online-platform activity to the CR first**
  — it lists only automotive activities, and gateways check.
- A domain of Saloni's own, then e-mail notices through Resend.
- Supabase Pro before launch.
- Lawyer review of the privacy policy and terms.
- `npm audit` shows 3 build-time-only advisories (tar, glob, minimatch) inside
  `@capacitor/cli`; they clear when Capacitor accepts newer versions. Do not force them.

## Rules that bit this session

- Never paste a secret into chat or the repo (`FCM_SERVICE_ACCOUNT`, `REVIEW_CODE`,
  `sb_secret_`, APNs `.p8`). The build's secret scan reads only *tracked* files, so
  run it after `git add`, not before.
- No analytics or Gemini in Firebase — the privacy policy promises none.
- The owner is not a developer: click-by-click steps, plain language.
