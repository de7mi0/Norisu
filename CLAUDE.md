# Saloni (صالوني) — project instructions

A bilingual salon-booking platform for Saudi Arabia. This document is the full brief: what
the app is, how it is built, what genuinely works, and what is still theatre. Read it before
proposing changes — several things that look unfinished are deliberate, and several things
that look finished are not.

**Repository:** `de7mi0/Norisu` · **Live:** https://de7mi0.github.io/Norisu/
**Default branch:** `claude/saloni-prototype-dev-idl8tr` — **not `main`; `main` does not exist.**
**Also in scope but empty:** `de7mi0/norisu-ai`, reserved for a future assistant service.

---

## 1. What it is

Two apps inside one shell, chosen on a first screen:

- **Customer** — find a salon, pick services, choose a specialist and a time, pay, manage bookings.
- **Vendor** — the salon owner's side: dashboard, calendar, services, staff, gallery, reviews, waitlist.

**Salons sign themselves up.** There is no back office typing them in, so registration is the front
door of the whole vendor side: until a salon can create its own row, every owner account owns
nothing and the portal has nobody to serve. A registered salon is **unverified and unpublished**
until a human checks its commercial registration — `supabase/README.md` has the click-by-click.

Fully bilingual English / Arabic with real right-to-left layout, not a translation layer bolted on.
It began as a Claude Design prototype (`Saloni Prototype.dc.html`, **not in the repo**) and was
built out as a real app. The implementation is the source of truth now.

**Target platform:** native apps on the App Store and Google Play, reached by wrapping this same
codebase with **Capacitor** — no rewrite. The web build is the development and testing surface.
**Android is wrapped** (`android/`, `capacitor.config.ts`, `docs/android-app.md`); **iOS is not,
and cannot be from here** — Xcode runs only on macOS, and `npx cap add ios` is the whole of it
once there is a Mac. **The Android app has run on the owner's own phone** (December 2026,
built on Windows in Android Studio, Java 21, installed over USB) — it opens and shows the app.
Nothing beyond that has been checked on a handset yet: the safe areas, the back button, Arabic,
sign-in and native push are the list in `docs/android-app.md` "What to check on that first run".

**Scale:** 76 TypeScript files, ~17,000 lines. ~4,000 lines of migrations, ~9,000 including tests and seed.

---

## 2. Tech stack

| Layer | Choice | Version |
| --- | --- | --- |
| UI | React | 19.2 |
| Language | TypeScript | 6.0 |
| Build | Vite | 8.2 |
| Lint | oxlint | 1.75 |
| Backend | Supabase (Postgres + Auth + RLS) | client `@supabase/supabase-js` 2.112 |
| Hosting | GitHub Pages via GitHub Actions | Node 22 in CI |

**The native shell is Capacitor, and it changes almost nothing.** The same `dist/` the web
build produces is bundled inside an Android app. Three things genuinely differ and each is
isolated to one file: the **hardware back button** (`hooks/useHardwareBack.ts`) — Capacitor's
default steps through WebView history and this app has none, so without it back closes the app
from any screen; **safe areas**, because Android 15 forces edge-to-edge for apps targeting
SDK 35+, so every screen sits inside `.safe`, a layer in `.viewport` whose edges are
`env(safe-area-inset-*)` — a no-op wherever the insets are zero. (The first attempt padded
`.viewport` and moved nothing: absolutely positioned screens fill the padding box, padding
included. Found and fixed before the first on-phone check; browser check 26 fakes the insets
through DevTools and measures. `hooks/useSystemBarStyle.ts` sets the clock's colour to match
the screen.) And **push**, which a system WebView cannot do, so `isPushSupported()`
returns false there unless **native push** is switched on. Native push is **built and
switched on** (`VITE_NATIVE_PUSH=true`, December 2026, after the owner set the secret,
redeployed the worker and applied 0032): `lib/nativePush.ts` gets a Firebase Cloud Messaging
token from `@capacitor-firebase/messaging` and registers it through the same
`register_push_device()` (platform `android`/`ios`, no keys; 0032 holds the token's shape),
and the worker sends it through FCM's HTTP v1 API (`send-notifications/fcm.ts`, a service-account
JWT signed with WebCrypto, secret `FCM_SERVICE_ACCOUNT`). One sender for both phones: Firebase
passes iPhone messages to Apple. Android gets its own high-importance channel `saloni` and a
monochrome scissors icon (`res/drawable/ic_stat_saloni.xml`). The plugin is imported only inside
the native shell; its unused web half imports Google's SDK, which `vite.config.ts` aliases to
`lib/firebaseMessagingStub.ts`, so the website never loads it. A tapped notification opens only
`?claim`/`?salon` on the app's own page (`lib/notificationLink.ts`). **Not yet seen arriving
on a phone** — the first Android build is the test; `supabase/README.md` "Notifications in
the Android and iPhone apps" step 5 says how to check it.

**Deliberately absent: no CSS framework, no state library, no router.** Styling is inline styles
plus a small `global.css`. Navigation is a `switch` on a screen name held in state. Do not
introduce Tailwind, Redux, Zustand or React Router without asking — their absence is a decision,
not an oversight.

**Commands:** `npm run dev` · `npm run build` (runs `tsc -b` first, so a type error fails the
deploy, and `scripts/check-secrets.mjs` before and after — see §8) · `npm run lint` · `./scripts/test-db.sh` · the browser checks in
`scripts/browser-tests/` (see its README — Playwright is installed ad hoc, not a dependency) ·
`node --experimental-strip-types scripts/test-notification-text.mjs`

The hosted Postgres version is whatever Supabase provisioned for the project — check the
dashboard rather than assuming. The local test harness runs against Postgres 16, and
`test-db.sh` now brings that Postgres up itself — see §7.

---

## 3. Repository layout

```
.env                          Supabase URL + publishable key (committed on purpose — see §7)
.github/workflows/deploy.yml  runs tests.yml, then builds and deploys to GitHub Pages
.github/workflows/tests.yml   every check: lint, build, Node suites, the database
                              assertions on Postgres 16, browser checks in 4 shards
index.html                    fonts, favicon, meta
scripts/
  test-db.sh                  applies migrations to a throwaway Postgres, runs assertions
  pg-start.sh                 starts that Postgres, creating the cluster on the first run
  pg-stop.sh                  stops it again; the cluster's files stay in /var/tmp
  build-setup-sql.sh          concatenates migrations into supabase/setup.sql
  build-function-bundle.sh    inlines the worker into one pasteable file
  check-secrets.mjs           fails the build if a secret is committed or in the site
  test-check-secrets.mjs      13 checks that it catches what it claims to
  browser-tests/              912 Chromium checks in both languages; see its README
  run-browser-tests.sh        builds, serves and runs them — all, or one CI shard
  test-review-sign-in.mjs     who the reviewers' sign-in lets in (27 checks)
  store-screenshots.mjs       the store screenshots, both languages, both stores' sizes
  check-store-text.mjs        every store-listing field within its character limit
  test-notification-text.mjs  the words a push carries, in both languages
  test-hours.mjs              "Open now" from a salon's own hours, in Riyadh time
  test-fcm.mjs                the native-push sender, its JWT signature included (28 checks)
  test-notification-link.mjs  what a tapped phone notification may open (11 checks)
  typecheck-functions.sh      both Edge Functions type-checked as deployed
src/
  App.tsx                     screen router, tab bars, floating overlays
  theme.ts                    colour / type / placeholder-tile tokens
  types.ts                    domain models
  styles/global.css           reset, fonts, keyframes, phone-frame CSS, .ltr-run
  lib/
    supabase.ts               client; `isSupabaseConfigured` false ⇒ demo mode
    auth.ts                 ★ passcode sign-in, identifier normalisation, profile reads
    images.ts               ★ resize, orientation, and removing a photograph's GPS
    search.ts               ★ finding a salon by name only; folds Arabic so it matches
    hours.ts                ★ open now / opens at, from working_hours, in Riyadh time
    database.types.ts         row types for the tables the app reads
  data/
    repository.ts           ★ loads the catalogue from Supabase, maps rows → app types
    bookings.ts             ★ writes and reads bookings; the price snapshot lives here
    availability.ts         ★ asks the database which times are actually free
    owner.ts                ★ the salon the signed-in user owns; hours + interval writes
    vendorBookings.ts       ★ the owner's own day, figures and reviews
    waitlist.ts             ★ the queue, both sides of it
    timeOff.ts              ★ periods the salon has taken off sale
    photos.ts               ★ the bucket, salon_media, and the path that is the permission
    commission.ts           ★ what the salon owes Saloni, from commission_statement()
    admin.ts                ★ Saloni's own register, and the four decisions on a salon
    conversations.ts        ★ messages between a customer and a salon, or Saloni (0025)
    salons/services/staff/reviews/payments/vendor.ts   bundled demo data (fallback)
  i18n/
    en.ts / ar.ts             dictionaries (identical keys, enforced by the `Dictionary` type)
    index.ts                  money / tags / category / unit formatting helpers
  state/
    appReducer.ts           ★ all app state + actions (one reducer)
    AppContext.tsx            provider: timers, catalogue loading, session, derived values
    context.ts                context object + `useApp()` hook + `dateAtOffset`
    useSession.ts             who is signed in; listens to Supabase, does not drive it
    account.ts                display name / label / initials for the signed-in user
    assistant.ts            ★ the Saloni Assistant: its answers in both languages, the
                              keyword matching, and when it hands over to a person
    replies.ts                two delays and a field cap — the canned replies are gone
  components/                 PhoneFrame, Screen, TabBar, SheetModal, NameSheet,
                              SampleDataNotice, Conversation, Toast, LangToggle, icons,
                              Photo.tsx — a photograph where a placeholder tile was,
                              DeleteAccountSheet.tsx — the store-required deletion,
                              CloseSalonSheet.tsx — the way out of owning one,
                              ThreadView.tsx + InboxList.tsx — one conversation and a
                              list of them, shared by all three modes
  screens/Auth.tsx            sign-in sheet; floats over any screen in either mode
  screens/customer/           14 screens (Inbox.tsx lists conversations; Chat.tsx is one),
                              including Legal.tsx — the privacy policy and
                              terms, also reachable at ?legal without signing in
  screens/admin/              Register.tsx (every salon, the ones awaiting a decision
                              first), AdminSalon.tsx (one salon, four decisions) and
                              Support.tsx (customers who asked for a person).
                              Reached only by an account whose profile says admin
  screens/vendor/             10 screens and Messages.tsx (the salon's inbox), plus AppointmentSheet.tsx (the owner's actions),
                              BlockSheet.tsx (taking time off sale),
                              WalkInSheet.tsx (the salon's own booking),
                              appointment.tsx (the row the dashboard and calendar share)
                              and status.ts (one status → label map for both)
  hooks/useDragScroll.ts      mouse-drag for horizontal rails
  hooks/useHardwareBack.ts  ★ the Android back button; a no-op in a browser
  lib/native.ts             ★ whether this is the native shell, and which platform
  lib/nativePush.ts         ★ FCM registration inside the phone apps; VITE_NATIVE_PUSH
capacitor.config.ts           app id, name, and the folder the native build loads
android/                      the generated Android Studio project (committed)
docs/android-app.md           installing Android Studio and running it on a phone
docs/store-listing/           listing text (EN/AR, both stores), privacy-form answers,
                              reviewer notes, and 28 screenshots — see its README
supabase/
  migrations/0001_schema.sql              14 tables, constraints, rating view
  migrations/0002_row_level_security.sql  30 policies + grants
  migrations/0003_availability.sql        available_slots() + salons.slot_step_minutes
  migrations/0004_owner_cannot_self_verify.sql  column grants: an owner may not approve itself
  migrations/0005_vendor_day.sql  salon_day() / salon_stats() / salon_reviews()
  migrations/0006_column_privileges.sql  which columns each side may write, and
                                         which status changes each side may make
  migrations/0007_review_reply.sql  reply_to_review(); the only way to answer one
  migrations/0008_create_booking.sql  create_booking() / reschedule_booking();
                                      the only way a booking comes into existence
  migrations/0009_waitlist.sql  the queue, the 15-minute holds, and claiming
  migrations/0010_notifications.sql  every offer queues a message.
                                     Also closes a function-privilege hole — see §7
  migrations/0011_push_devices.sql   registered devices; push replaces WhatsApp
  migrations/0012_claim_by_token.sql  the notification's link lands on the seat
  migrations/0013_salon_photos.sql    the bucket photographs live in, and who may write it
  migrations/0014_walkin_bookings.sql the salon's own diary: a booking with a name
                                      instead of an account. Also widens salon_day()
  migrations/0015_audit_column_privileges.sql  the second audit: INSERT is column-blind
                                      too, and a staff_id points anywhere. 12 findings
  migrations/0016_delete_my_account.sql  deleting an account: the person goes, the
                                      salon keeps its record of the day it worked
  migrations/0017_cap_and_device_takeover.sql  two the audit missed: a cap that
                                      counted only on INSERT, and a push endpoint
                                      that could be taken by anybody who knew it
  migrations/0018_commission.sql      the revenue model: a rate per salon, a
                                      snapshot per booking, and commission_statement()
  migrations/0019_close_salon.sql     closing a salon so its owner can leave: the
                                      owner goes, the business keeps its records
  migrations/0020_closed_salon_memory.sql  who closed it, so the portal can say so
                                      instead of "this account doesn't own one yet"
  migrations/0021_admin_back_office.sql  Saloni's own administration, moved out of
                                      the Supabase dashboard and into the app: a
                                      review trail, six is_admin()-guarded
                                      functions, and a refusal the owner reads
  migrations/0022_close_anon_execute.sql  the other half of the 0010 lesson:
                                      BOTH revokes are needed, and three
                                      functions must stay anon-executable
  migrations/0023_salon_cities_and_location.sql  the cities a salon serves and
                                      its Google Maps link, held to Google's hosts
  migrations/0024_public_reviews.sql  public_reviews(): a salon's reviews for its
                                      page, with "Nora A." and nothing else about her
  migrations/0026_photo_alt_ar.sql    an Arabic description beside alt_text, both capped
  migrations/0027_saved_salons.sql    the heart, on the account; private, capped at 200
  migrations/0028_booking_and_salon_notices.sql  confirmations, moves, salon
                                      cancellations, 24h + 2h reminders and salon
                                      decisions, by push and e-mail. OFF by default
  migrations/0029_audit_push_commission_time_off.sql  the third audit: push
                                      addresses held to push services, ten devices,
                                      a completed visit stays completed, and the
                                      time-off reason is the owner's alone
  migrations/0030_audit_identifiers_registration_names.sql  the rest of it:
                                      reviewer/owner ids hidden, one salon per
                                      account and per CR number, names <= 60
  migrations/0031_review_sign_in_lock.sql  five wrong reviewer codes an hour,
                                      counted where no browser role can reach
  migrations/0032_native_push_tokens.sql  a phone's FCM token as a device address,
                                      and nothing else under platform android/ios
  migrations/0033_owner_new_booking_alert.sql  a push to the salon owner when a
                                      customer books. OFF until switched on
  migrations/0034_auto_complete_visits.sql  a visit completes itself at its end;
                                      a 48-hour no-show correction for those
  migrations/0025_conversations.sql   messages: customer ↔ salon, customer ↔ Saloni.
                                      No table access at all; five functions that
                                      decide the caller's side themselves
  functions/send-notifications/  the worker that drains the outbox; deployed and
                                 scheduled. message.ts is pure and is tested;
                                 bundled.ts is GENERATED, for the dashboard editor
  functions/review-sign-in/      app-store reviewers' sign-in: one account, one
                                 fixed code. review.ts decides and is tested;
                                 bundled.ts is GENERATED, as above
  setup.sql                   GENERATED — every migration concatenated, for one-paste setup
  seed.sql                    4 demo salons, 11 services, 6 staff, opening hours (verified counts)
  email-templates/magic-link.html  the sign-in e-mail; bilingual, carries {{ .Token }}
  tests/00_local_shim.sql     recreates Supabase's auth schema/roles for local testing
  tests/01_policy_tests.sql   152 assertions
  README.md                   Supabase setup, approving a salon, applying a later migration
docs/whatsapp-waitlist-template.md  the message a customer gets when a seat opens,
                              in both languages, plus how to get it approved by Meta
ROADMAP.md                    backlog + the path to the app stores
```

---

## 4. Front-end architecture

**One reducer, one context.** All state lives in `src/state/appReducer.ts` as a single `AppState`
with a discriminated-union `Action` type and an `assertNever` exhaustiveness guard — TypeScript
errors if an action goes unhandled. `AppContext.tsx` wraps it and adds derived values (totals, the
active salon, staff name, date and slot summaries) and side-effecting actions. Screens call
`useApp()`, read what they need, and dispatch. **No screen owns cross-screen state.**

**Navigation** is `state.screen` plus `state.mode` (`'customer' | 'vendor' | null`). `App.tsx` maps
screen names to components via two lookup records. Back behaviour is a `BACK_MAP` in the reducer,
with special cases for reschedule and for chat/assistant, which remember where they were opened from.

**Who owns the vendor portal.** `data/owner.ts` answers "which salon is this person's?" — a plain
query, not a `security definer` function, because `salons_select_published` already lets an owner
read their own salon (published or not) and `salons_update_own` lets them write it. It loads that
salon's services and staff itself rather than reusing `loadCatalog()`, which only fetches
*published* salons and would leave an owner still setting up staring at an empty list of their own
services. The portal stays browsable signed out on purpose — it is how the demo is shown — so every
still-simulated section carries a `SampleDataNotice`. Only the **waitlist** still needs one:
`section="waitlist"` is the last of those markers left, and the whole-portal notice still appears
for a visitor who owns no salon.

**`data/vendorBookings.ts` is the other half**, and it *is* `security definer`, for a reason worth
keeping straight: `bookings_select` already lets an owner read their salon's appointments, so the
rows were never the problem. `profiles_select_own` is `id = auth.uid()`, so an owner can read no
profile but their own — the browser can fetch the bookings and still not know whose they are.
`salon_day()`, `salon_stats()` and `salon_reviews()` (0005) cross that boundary as narrowly as
possible: the customer's display name and nothing else about them.

**Remote state is the exception to the one-reducer rule.** The catalogue and the session are
async and owned by Supabase, so they live in `useState`/`useSession` inside `AppContext` rather
than the reducer. Only *UI* state for those features (the sign-in form's two steps, for instance)
goes in the reducer. Follow this split for anything new that talks to the backend.

**i18n.** `en.ts` is the source of truth; `ar.ts` is typed as `Dictionary`, so a missing key fails
the build. Direction flips via `dir` on the phone frame and on `<html>`. Helpers in `i18n/index.ts`
handle money (`SAR 150` / `150 ر.س`), tag and category translation, and unit localisation inside
seeded strings.

**Dates go through `i18n/index.ts`, never `toLocaleDateString` at the call site.** `monthLabel`,
`weekdayLabel`, `dayLabel` and `instantLabel` all resolve the locale from `lang`; `weekdayFromCode`
covers the seeded vendor week, whose days are stored as `"MON"` rather than as dates. Two details
are load-bearing: **`-ca-gregory`**, because Saudi locales otherwise default to the Hijri calendar
while every stored date is Gregorian, and **`-nu-latn`**, because the rest of the app writes Latin
digits (prices, appointment times, the day numbers in the strip) and Arabic locales would otherwise
render dates alone in Arabic-Indic digits, putting two numbering systems on one screen. Hardcoding
`'en-US'` anywhere is the bug this replaced — it left English weekday names sitting inside Arabic
sentences.

**Searching the catalogue is client-side, and Arabic is the reason it is not trivial.**
`lib/search.ts` filters the salons already in memory — `loadCatalog()` fetches every published
one — so there is no query, it works on the sample data with no backend, and it is instant.
Past a few hundred salons it wants a server-side search instead, and that is the point to
notice. The substance is `normalize()`, applied to **both** the query and the salon: vowel
marks and tatweel removed, every alef form folded to one, `ة`→`ه`, `ى`→`ي`, Arabic-Indic
digits folded to Latin, Latin accents stripped. Without it `ورده` does not find `وردة` and
`مِيزُون` does not find `ميزون` — matches that look identical on screen. Both languages are
always searched whichever the app is showing, because a salon's Latin name is what is on its
shopfront. A query **replaces** the category filter rather than combining with it: searching
inside a category returns an empty list with no visible cause, which reads as a fault.

**It matches the salon's NAME and nothing else**, which is a narrowing from how it first
shipped. That version also matched the district, the tags and the category, and the field felt
loose: a word that happened to sit in somebody's tag list returned salons whose names shared
nothing with what was typed, which reads as the search being wrong rather than broad. The
placeholder was worse — it read "Search by name, area or service" when services were never
searchable at all, so it promised something that did not exist. A field that says *search by
salon name* answers with salons whose name matches, and the browser checks now pin that from
both directions: a district and a tag must **not** match, and the placeholder is asserted
verbatim.

**Bidi gotcha — already fixed, do not regress.** Latin-and-digit runs like `-20%` and `0.8 km`
reorder inside Arabic text. They are wrapped in `.ltr-run` (`direction: ltr; unicode-bidi: isolate`).
**Any new mixed-script string needs the same.**

**Presentation.** A phone frame on desktop; full-screen below 430px. All in `global.css`
(`.stage`, `.bezel`, `.viewport`, `.notch`).

**Timers.** Every simulated delay is tracked in a ref `Set` and cleared on unmount.

---

## 5. Data flow

```
Supabase ──> repository.loadCatalog() ──> AppContext state ──> useApp() ──> screens
                     │
                     └── on failure/timeout/empty ──> demoCatalog() from src/data/*
```

`loadCatalog()` fetches salons, services, staff and `salon_ratings` in parallel, then maps rows to
the app's existing types so **screens never see database shapes**. Conversions: `price_halalas / 100
→ price`, `duration_minutes → "45 min"`, placeholder tiles assigned by index, and an
`"any professional"` option appended to every salon's staff list (a UI affordance, not a row).

`loadCatalog()` also reads `salon_media`, so a salon arrives with its photographs attached:
`Salon.photo` is the cover for the cards, `photosBySalon` the strip on the salon's own page.
That read is the one part of the catalogue allowed to fail on its own — a salon with no
photographs is the ordinary case and looks deliberate, so losing the pictures must not lose
the salons.

`catalogSource` is `'demo' | 'loading' | 'live' | 'error'`. Anything other than `live` shows a small
notice on the home screen and keeps the app fully usable on sample data.

**Handled honestly rather than faked:**
- A salon with no reviews shows **"New"**, not a score. `Salon.rating` is `number | null`.
- **Distance is empty** — the app does not ask for location yet, so it is omitted rather than invented.
- The salon-level discount badge and "from" price are **derived** from that salon's live services.

**Availability takes the same shape but a different route.** `data/availability.ts` calls the
`available_slots()` Postgres function rather than selecting rows, because row-level security
deliberately hides other customers' bookings — the browser cannot see what is taken, so the
database answers free/busy on its behalf. Its `source` is `'loading' | 'live' | 'demo' | 'error' |
'closed'`, and `'closed'` (the salon does not open that day) is deliberately distinct from a day
where every slot came back taken, because the screen says different things.

**The vendor portal reads through functions, not tables.** `data/vendorBookings.ts` maps the three
0005 functions to app types the same way, with the same `source` union minus `'closed'` — a closed
day is a fact about the day (`stats.isOpen`), not a failure to load one. `'demo'` there means the
viewer owns no salon, which is what keeps the portal browsable for a demo.

**Watch out:** `supabase-js` retries a failed request **four times internally**, and `.abortSignal()`
does not stop it. An unreachable database once sat silent for 19 seconds. Every read races a 6s
timeout — `LOAD_TIMEOUT_MS`, now defined once in `lib/supabase.ts` because it had been copied into
two modules with the same comment. Measured at 6.3s.

---

## 6. Authentication

**Passcodes only — there is no password anywhere in Saloni**, so nothing to reset, store or leak.
Both channels take the identical path (send a code to an identifier, verify it), which is why
switching from e-mail to SMS is one flag rather than a rewrite.

```
Auth.tsx  ──dispatch──>  appReducer (authForm: the two steps)
    │
    └── requestPasscode / submitPasscode (AppContext)
              └──> lib/auth.ts ──> Supabase Auth
                                        │
        useSession.ts <──onAuthStateChange──┘
              └──> profiles row ──> account.ts ──> Profile screen
```

- **`lib/auth.ts` is the only file that talks to Supabase Auth.** Every call returns
  `AuthFailure | null` rather than throwing: a wrong passcode is an ordinary outcome of signing in,
  not an exception. Failures come back as **codes** which `Auth.tsx` translates — so errors read in
  Arabic too, unlike Supabase's own English-only strings.
- **`normalizePhone`** accepts what a Saudi customer actually types (`05x`, `5x`, `+9665x`, `009665x`)
  and returns E.164, the only form Supabase takes.
- **`useSession.ts` listens to `onAuthStateChange` rather than driving the session** — supabase-js
  restores and refreshes it from storage itself, and listening means a sign-in in another tab lands
  here too. The profile is fetched from a **separate effect on purpose**: Supabase holds an internal
  lock while an auth-change callback runs, and querying from inside one can deadlock.
- **SMS is written but unexercised.** Set `VITE_AUTH_PHONE_OTP=true` once an SMS provider is
  configured in Supabase. Phone OTP is the Saudi norm and should become the primary channel.
- **One thing is gated: confirming a booking.** Browsing, picking services and the vendor portal
  still work signed out, because RLS lets anonymous visitors read the published catalogue. But a
  booking has to belong to somebody, so "Confirm booking" opens the sign-in sheet with
  `reason: 'booking'`, which tells the customer why they were interrupted. Nothing is written
  before they sign in.
- **`profiles.full_name` is written now**, by the "Personal details" row on the profile screen and
  by a one-off prompt after a booking is confirmed — both through the shared `components/NameSheet`.
  Giving a name stays optional; the salon sees the booking reference otherwise, because 0005 hands
  it no e-mail or phone number to fall back on. Capped at `NAME_MAX_LENGTH` (60) on the input and
  again on write.
- **App-store reviewers sign in with a fixed code, to one account only.** A reviewer cannot
  read the e-mail a passcode goes to, and adding passwords would break the promise above. So
  for the review address the app sends no code and hands the typed one to the
  `review-sign-in` Edge Function, which checks it against `REVIEW_CODE` (a function secret,
  never in the repo) and returns an ordinary session. It refuses an administrator account,
  creates no account, answers a wrong e-mail and a wrong code identically, and locks for an
  hour after five wrong codes from anybody (0031, assertion 149). The app knows the address
  only as a SHA-256 fingerprint, `VITE_REVIEW_EMAIL_SHA256` — `.env` is public and the address
  is a real person's inbox. Empty, or a missing secret, switches it off. `scripts/test-review-sign-in.mjs` and browser check 25.
  **Confirmed against real Supabase by the owner** (December 2026): the review address sends
  no e-mail, the right code signs in, a wrong one is refused. One trip-hazard from that test:
  a browser still holding the previous build treats the review address as ordinary — it is
  e-mailed a code and the fixed one reads as "expired". A hard refresh fixes it.
- **`profiles.locale`** is the one genuinely per-account behaviour today: the account's language
  wins on sign-in, and a later change is written back. Its reconciliation is a **single effect in
  `AppContext.tsx` guarded by a ref**. Split into two effects it races itself and overwrites the
  stored choice — this was a real bug, found by driving it in a browser. Do not "simplify" it.

**Supabase-side setup this depends on** (full walkthrough in `supabase/README.md` §3): the Magic
Link e-mail template must be replaced with `supabase/email-templates/magic-link.html` — the stock
template contains only a link and the app asks for a six-digit code — and the app's URL must be in
the Redirect URLs allow-list. Email OTP length must stay at 6; `CODE_LENGTH` in `lib/auth.ts`
hardcodes it.

**Why that e-mail is bilingual.** Supabase sends one identical template to everybody and cannot see
`profiles.locale`, so it has no way to know which language the recipient chose in the app. Rather
than pick one, the template says everything twice — English, then Arabic in its own `dir="rtl"`
block, with the code above both since digits need no translation. Note the split this illustrates:
Postgres stores Arabic byte-exact and the app translates Supabase's English-only *errors* itself,
so the e-mail was the only place Arabic genuinely could not reach.

---

## 7. Database

18 tables — `profiles, salons, salon_media, services, staff, staff_services, working_hours,
time_off, bookings, booking_items, waitlist_entries, waitlist_offers, notifications,
notification_settings, push_subscriptions, reviews, conversations, messages` — plus a `salon_ratings` view and the
functions in 0003–0012 —
`available_slots()`, `salon_day()`, `salon_stats()`, `salon_reviews()`, `reply_to_review()`,
`create_booking()`, `reschedule_booking()`, 0009's waitlist set, 0010's outbox set,
0012's `claim_offer_by_token()`, 0014's `create_walkin_booking()`, 0015's
`reassign_appointment()` and `my_salon_cr()`, 0016's `delete_my_account()`, 0018's
`commission_statement()`, 0019's `close_my_salon()`, 0020's `my_closed_salon()` and
0021's back office — `admin_salons()`, `admin_verify_salon()`, `admin_publish_salon()`,
`admin_reject_salon()`, `admin_close_salon()`, `admin_set_commission()` and the owner's
own `my_salon_review()`, and 0025's conversations — `start_conversation()`,
`post_message()`, `conversation_messages()`, `my_conversations()` and `staff_inbox()`.
31 RLS policies (plus four on storage.objects). 152 assertions.

**Row policies are not the whole boundary — column privileges are the other half.** 0002 grants
`insert, update, delete on all tables to authenticated`, which is column-blind, and a policy sees
whole rows. So "you may edit your own X" means "you may edit *every field* of your own X" unless a
grant says otherwise. 0004 said so for `salons`; **0006 says so for `profiles`, `bookings` and
`reviews`**, after an audit found three live holes (see §10). When adding a table or a column, ask
which columns the policy is really meant to expose — the answer is rarely "all of them".

**And it is not only UPDATE.** A second audit (0015) found the same mistake in three more
disguises, one of them critical:

- **INSERT is column-blind too.** 0004 stopped an owner *updating* `is_verified`; nothing stopped
  them *inserting* a salon with it already true, so any account could put a salon in the customer
  catalogue with no commercial registration ever seen. The `published_salons_are_verified`
  constraint did not help — setting both at once satisfies it.
- **SELECT is column-blind too**, and `select *` asks for all of it. Every visitor, signed out,
  was handed each salon's CR number. **Revoking a column from a table-wide grant does nothing**:
  the table grant has to go and the columns be named.
- **A foreign key points anywhere.** `time_off`, `staff_services` and `bookings` each carried a
  `staff_id` beside a `salon_id` with nothing comparing them, so one salon could take another's
  stylist off sale, make their services unbookable, or occupy their chairs. Triggers, because the
  answer lives in another table.
- **A grant outlives the thing it was for.** 0006 granted UPDATE on `starts_at`/`ends_at`/
  `staff_id` because rescheduling was an UPDATE; 0008 made it a function and the grant stayed, so
  a customer could stretch a booking across a whole day and hold the chair for free.

**Guarantees enforced by Postgres, not by app code:**
1. **No double-booking, including "any professional".** A GiST exclusion constraint on
   `(staff_id, tstzrange(starts_at, ends_at))` for active statuses settles two people tapping the
   same slot. It needs a `staff_id` to compare, which unassigned bookings never had — so
   `create_booking()` (0008) assigns a chair *before* inserting, and refuses when there is none
   left. Measured: four "any professional" requests against a two-chair salon used to write four
   bookings; they now write two. Assertion 62.
2. **Past bookings never change** — `booking_items` snapshots name, price and duration. Editing a
   service can never rewrite what a customer was charged.
3. **Tenant isolation** — a vendor can only read/write their own salon's rows. Tested both directions.
4. **Customers see only their own bookings** and cannot book in someone else's name.
5. **Reviews require a completed booking of your own.**
6. **A salon must be verified before it can be published, and cannot verify itself.** The
   constraint enforces the order; migration 0004 enforces *who* — `authenticated` has no UPDATE
   privilege on `is_verified` or `is_published`, which row-level security cannot express because a
   policy sees whole rows, not columns.
7. **A signed-in user reads and updates only their own profile** — and only the parts of it that
   are theirs. `profiles.role` is **not** writable by `authenticated` (0006). It has to be:
   `is_admin()` reads it, so a self-settable role was a one-line privilege escalation to the whole
   database. Assertion 53.
8. **A salon owner reads their own customers and nobody else's.** The 0005 functions are
   `security definer`, so RLS does not filter them — the `is_salon_owner()` guard at the top of each
   *is* the boundary, and a rival salon or a plain customer gets `42501`. They are granted to
   `authenticated` only, unlike `available_slots()`, which anon needs because browsing is ungated.
   Assertions 46 and 47.
9. **A customer's contact details never reach the salon.** The functions return
   `nullif(full_name, '')` and nothing else about the person — no e-mail, no phone.
10. **What a booking costs is the salon's to say, not the caller's.** The money columns are not
    writable by `authenticated` (0006), and since 0008 `authenticated` cannot INSERT a booking at
    all — `create_booking()` prices it from the salon's own `services` rows. So there is no moment
    at which a total is taken on trust, before or after. Assertions 56 and 65.
11. **A review cannot be rewritten by its subject.** `authenticated` has no UPDATE on `reviews` at
    all (0006) — the customer owns `rating`/`body` and the salon owns `reply`, and a grant cannot
    say "different columns for different people". Replying arrives as `reply_to_review()` (0007),
    a `security definer` function that can write `reply` and `replied_at` and nothing else.
    Assertions 55, 59 and 60.
12. **Only the salon may complete a booking.** `reviews_insert_after_visit` trusts
    `status = 'completed'` to decide who has earned a review, so a trigger (0006) limits the
    customer to cancelling. A grant restricts columns, not values. Assertion 57.
13. **A booking and its items are written together or not at all**, because they are one function
    call and therefore one transaction. A booking with no services on it is unreachable.
    Assertion 66.
14. **A booking belongs to an account or to a name the salon typed — never neither, and
    never both.** 0014 made `customer_id` nullable so a salon can write down the walk-in in
    front of it, and a check constraint stops that becoming "a booking attached to nobody".
    Only the salon's own owner may write one (`create_walkin_booking()` is guarded by
    `is_salon_owner()`), it is priced from the salon's own services like any other, and a
    chair is assigned before the insert so the no-double-booking constraint applies to it
    too. **The customer-facing gate is untouched**: `authenticated` still has no INSERT on
    `bookings`, and `create_booking()` still books for `auth.uid()` alone. Assertions 91,
    93 and 94.
15. **A customer's phone number still never reaches the salon.** 0014 gave `salon_day()` a
    phone column, and it returns `guest_phone` only — a number the salon typed itself while
    taking the booking. Coalescing `profiles.phone` beside it is the one-word change that
    would break guarantee 9, so assertion 92 fails if anybody makes it.
16. **Opening hours bound what can be booked, not just what is offered.** `create_booking()`
    checks the same window `available_slots()` steps across, so calling the API directly cannot
    take a time the salon never offered. Assertion 67.
17. **A place in the queue is not something you can write yourself.** `waitlist_entries.created_at`
    decides who is next, so `authenticated` has no INSERT or UPDATE on the table (0009) — joining
    goes through `join_waitlist()`. Otherwise an account could insert itself at the front, or mark
    itself as holding a seat nobody offered. Assertion 75.
18. **A freed seat is offered to one person at a time.** A cancellation triggers
    `offer_next_for_slot()`, which holds it for the longest-waiting match for 15 minutes; a lapsed
    hold passes on, and nobody is offered the same slot twice. Assertions 70 and 71.
19. **A queued message belongs to the sender, not to the browser.** `authenticated` has no INSERT,
    UPDATE or DELETE on `notifications` (0010), so an account cannot queue a message to anybody,
    mark its own as sent, or rewrite a queued payload so the link points elsewhere. It reads its
    own and nothing more. Assertion 83.
20. **Nobody is messaged who did not ask, and nobody twice.** Queueing honours `allow_whatsapp`,
    skips a profile with no phone number, refuses a slot already in the past, caps how often one
    person is pinged, and a unique index on `(offer_id, channel)` makes the three code paths that
    reach an offer unable to double-send. Assertions 78–81.
21. **A salon cannot put itself in the catalogue.** Verification is the one human check in the
    product, and it was skippable: INSERT being column-blind let any account create a salon with
    `is_verified` and `is_published` already true. 0015 revokes INSERT on both, so a new row starts
    false whatever the caller sends, and changing `cr_number` afterwards sends a verified salon
    back into the queue — verification is a statement about a particular number. Assertions 95
    and 96.
22. **A booking's hours and its chair are fixed once made.** Not writable by `authenticated`
    (0015): customers move a booking with `reschedule_booking()`, which re-checks opening hours
    and availability, and the salon reassigns with `reassign_appointment()`, which is bounded to
    its own team and never leaves an appointment without a chair. A raw UPDATE re-checked nothing
    and let a customer hold a stylist all day for free. Assertions 56 and 98.
23. **A row that names a salon and a stylist names a stylist of that salon.** Enforced by trigger
    on `time_off`, `staff_services` and `bookings`, because the answer lives in another table and
    a policy cannot see it. Without it one salon could block out another's staff, narrow their
    services to nobody, or occupy their chairs. Assertions 97, 99 and 100.
24. **A commercial registration number reaches its own salon's owner and nobody else.** SELECT on
    the column is revoked from every role, and `my_salon_cr()` answers for a salon you own.
    Assertion 106.
25. **One account cannot book out a salon's day.** Three at a salon on one day, twelve upcoming in
    total. Enforced by trigger on **INSERT and UPDATE** — 0015 counted only on INSERT, and
    `reschedule_booking()` moves a booking to any day it likes, so three on Monday plus three
    moved onto Monday was six. A cap counted at one end is not a cap. Nothing is paid, so without
    one a day could be held for free by somebody who never arrives; deposits are the real answer
    and need payments. Assertions 104 and 110.
26. **Deleting an account removes the person, not the salon's records.** `delete_my_account()`
    (0016) erases the profile, the sign-in identity itself, the queue position, queued messages,
    registered devices and the account's reviews — and leaves each past booking in place with
    nobody attached to it, the reference standing in for the name, which is what the calendar
    already shows for a customer who never gave one. The appointment is the salon's record of a
    day it worked and its figures are built from it; the person is not the salon's to keep.
    Anything upcoming is cancelled first, so the chair goes back on sale. Refused while the
    account owns a salon, because a salon holds other people's appointments. Assertions 107–109.
27. **A push endpoint is an address, not a proof.** `register_push_device()` moves a device to
    whoever registers it, which it must — one browser has one endpoint, so a shared phone follows
    whoever signed in last. Until 0017 the URL alone was enough, so anybody who learned one could
    take it: the owner's own seat offers would stop, and the taker's would arrive on somebody
    else's phone. Taking over another account's row now requires the subscription's keys, which
    only that browser holds. Assertion 111.
28. **What Saloni is owed is not the salon's to decide.** 0018 stores the rate per salon
    (`commission_bps`, basis points — money is never a float here) and snapshots it onto each
    booking beside `vat_rate`, for the same reason: what was agreed is history, and
    re-deriving at invoice time would re-price every past booking the day a deal changed.
    `salons.commission_bps` is in **no grant at all** — not select, not insert, not update —
    so an owner can neither read their rate nor set it to zero, and cannot learn a rival's.
    `commission_statement()` answers to Saloni's admin and to that salon's own owner, and
    counts `completed` bookings only: a cancellation and a no-show gave no service, and a
    future appointment has not happened. **A walk-in carries no commission**, deliberately —
    Saloni introduced nobody, and charging for it would make the salon stop recording
    walk-ins, which is how the calendar goes back to selling hours somebody is sitting in.
    Assertions 112–115.
29. **A salon outlives whoever ran it, and its owner can leave.** 0016 refuses to delete an
    account that owns a salon, correctly — a salon holds other people's appointments. Until
    0019 that refusal was a dead end, which reads to a store reviewer as account deletion
    being missing. `close_my_salon()` is the way out, and it is the 0016 shape one level up:
    the owner goes, the business stays. It clears the queue, cancels everything still to
    come so nobody arrives at a shut door, archives the services and team, takes the salon
    out of the catalogue and sets `owner_id` to null — which releases the account with **no
    change to `delete_my_account()` at all**, because it then finds no salon. Two check
    constraints hold the rest: a published salon has an owner, and a closed salon is not
    published. Assertions 116–118. **Handover is deliberately not built** — see §10.
    0020 adds the half 0019 could not have: closing severs every link, so afterwards the app
    could not tell "just closed one" from "never had one" and showed both the sample salon
    under "this account doesn't own one **yet**". `closed_by` records the *action* and grants
    nothing — `owner_id` stays null, the column is in no SELECT grant, and `my_closed_salon()`
    answers for the caller alone. It is cleared when that account is deleted, so guarantee 26
    still holds. Assertions 119–120.
30. **An internal function is not reachable from the browser.** Supabase grants EXECUTE on every
    new function to `anon` and `authenticated` by default, so `revoke ... from public` revokes
    nothing — see the audit note in §10. 0010 names the roles explicitly, and **assertion 84 fails
    if a function added later forgets to.**
31. **Saloni's own administration is guarded function by function, and a grant could not do
    it.** An administrator signs in as `authenticated`, exactly like a customer or a salon
    owner, and column privileges are granted to database *roles* — so there is no grant that
    says "authenticated may write `is_verified`, but only when their profile says admin".
    0004 revoked those columns from `authenticated` outright, which is what makes guarantee 6
    true, so 0021's back office writes no table at all: six `security definer` functions whose
    first line is `is_admin()`. That makes `profiles.role` load-bearing for the first time and
    raises the stakes on guarantee 7 rather than changing it. An administrator is made in the
    Supabase dashboard, by hand, once — there is deliberately no function that promotes one,
    because the first could not come from inside the app anyway and building it would only let
    a compromised admin account mint more. Assertions 121–127; 121 refuses a customer **and a
    salon owner**, because owning a salon is the closest anybody legitimately gets.
32. **A salon that is turned down is told why, and correcting it puts them back in the
    queue.** Denying used to mean doing nothing in the dashboard, so the owner learned nothing.
    `admin_reject_salon()` requires a reason — by constraint, not only by the screen — and
    `my_salon_review()` is how that salon's own owner reads it. The column is in no SELECT
    grant, for a reason worth keeping: a grant is bounded only by the row policy, and that
    policy lets anybody read a **published** salon, so a salon turned down, corrected and then
    published would have carried its old refusal to every visitor. Changing the commercial
    registration number clears the refusal by trigger, so the fix an owner is told to make is
    the fix that re-queues them. Assertions 124 and 125.
33. **A message says who sent it because the database says so, not the browser.**
    `conversations` and `messages` have no row policy and no grant to any browser role —
    not even SELECT. Everything goes through five `security definer` functions (0025) that
    work out the caller's side from who they are: the conversation's customer writes as
    `customer`, the salon's owner as `salon`, an administrator as `saloni` **and only in a
    support thread**. A side taken from the request would let a customer write "we'll refund
    you in full" as the salon. Administrators do not read conversations between a customer
    and a salon; the salon sees the customer's display name and nothing else, guarantee 9
    held for a new route to the same profile. A salon cannot start a conversation, only
    answer one, so a booking list never becomes a mailing list. Thirty messages per ten
    minutes and five new conversations a day per account. Assertions 131–136, each checked
    against twelve deliberately broken versions of 0025.
34. **A push device is an address at a push service, and nothing else** (0029). The worker
    POSTs to every endpoint an account registers, as the service role, so an unchecked
    endpoint made it a request-forger for anybody: `http://169.254.169.254/…` was
    accepted, a waitlist offer arranged with a second account, and the failure text
    came back through `notifications.error`. A **check constraint** on the table holds
    web endpoints to FCM, Mozilla, Apple and WNS — a constraint, so a future function
    cannot write past it — the worker re-checks before sending, and `error` is in no
    SELECT grant. Assertion 142.
35. **One account cannot stall everybody's notifications** (0029). Ten devices per
    account, newest kept; five seconds per device in the worker; and a claimed row is
    not due again for five minutes, so a worker killed mid-batch does not burn every
    other row's five attempts on consecutive ticks. Assertions 142 and 143.
36. **A completed visit stays completed** (0029). 0006 trusted the owner with the whole
    lifecycle because a review still needs the customer's account; 0018 made that
    insufficient, because `commission_statement()` counts `completed` and the owner
    could flip a reviewed visit to no-show at month end. Only the dashboard (no JWT)
    can change one now. The portal never offered it. Assertion 144.
37. **"Only you see this" is true** (0029). `time_off` was readable table-wide by anon, so
    every reason an owner typed was public. The columns are named without `reason`, and
    the owner's calendar reads through `salon_time_off()`. Assertion 145.
38. **A reviewer cannot be traced by id** (0030). `public_reviews()` promised "Nora A." and
    nothing else, while the `reviews` table handed every visitor `customer_id`, and
    `salons.owner_id` / `staff.profile_id` let the same ids be joined to "owns a rival
    salon". None of the three is in a SELECT grant now; the portal asks `my_salon_id()`
    which salon is the caller's. `booking_id` stays readable — the customer's booking
    list embeds `reviews (id)` through it, and it links nobody. Assertion 146.
39. **One salon per account, and a CR number belongs to one live salon** (0030). Both
    lived in the app alone. A trigger, not a unique index, because the seeded demo
    salons share an owner and the dashboard (no browser role) is not what is being
    limited. A closed salon frees its number. Assertion 147.
40. **A name is at most 60 characters** in the database, as in the app, and a sign-up's
    metadata name is cut rather than refused. Assertion 148.
41. **A fixed sign-in code cannot be guessed** (0031). The reviewers' code is six digits, so
    five wrong attempts in an hour — counted for everybody, because an attacker picks the
    address — close it for the hour. The count and both functions are reachable by
    `service_role` alone; assertion 149 checks each layer by name, because either alone
    still refuses the browser and so a test of the pair could not fail.
42. **A phone's device address is a Firebase token and nothing else** (0032). Native devices
    carry no keys, so the 0029 endpoint check could not apply to them; a token's own shape
    (20–500 of `A-Za-z0-9_:-`) is held by constraint instead, so no URL can be smuggled in
    under platform `android`. Assertion 150.
43. **The salon is told when a customer books, and told nothing it already knows** (0033).
    A push to the owner's devices with the customer's display name, what, when and with
    whom — guarantee 9 held, no e-mail or phone. Not for a walk-in the owner typed, not
    for an owner booking at their own salon. Its own switch,
    `notification_settings.owner_booking_alerts`, off by default. The owner registers a
    device from **More → New booking alerts**, because the customer side's permission
    prompts are moments an owner never reaches. Assertion 151; browser check 28.
44. **A visit completes itself when it is over, and only the database can do it** (0034).
    `complete_finished_bookings()` completes the caller's own finished visits (their
    bookings, their salon's), or everybody's with no JWT, for a pg_cron job; `salon_day()`
    runs it first, and the customer's booking list calls it before reading. It stamps
    `auto_completed_at`, which is in no browser grant, and the status rule lets a row
    reach `completed` that way only. **Guarantee 36 is narrowed, not dropped**: an owner may
    turn an *automatically* completed visit into a no-show within 48 hours of its end
    while it has no review, because nothing automatic can know who stayed away. A visit
    the owner completed by hand, a reviewed one, or an older one is still final.
    Assertion 152 (and 57, which catches a customer completing their own).

**Conventions:**
- Money is **integer halalas** (`15000` = 150.00 SAR). **Never floats.**
- VAT rate is stored **per booking** (`vat_rate`, default 0.150) so rate changes don't rewrite history.
- Bilingual content is paired `*_en` / `*_ar` columns.
- Services and staff are **archived, not deleted** (bookings reference them).
- IDs use `gen_random_uuid()`. `btree_gist` is the **only** required extension — `uuid-ossp` was
  deliberately removed because Supabase installs it where the column default may not resolve.

**The "any professional" gap is closed.** It ran from 0001 to 0008: with `staff_id` null the
exclusion constraint had nobody to compare against, so a salon could be oversold.
`available_slots()` (0003) capacity-checks at **offer** time, which narrowed the window without
shutting it; `create_booking()` (0008) assigns a chair at **write** time, which does.
`available_slots()` still subtracts unassigned bookings when counting capacity — that only applies
to rows made before 0008 now, and stays correct.

**Testing:** `./scripts/test-db.sh` is the whole command — **there is no Postgres to start by
hand any more.** It was a real trip-hazard: Postgres does not run by default here and a fresh
container has no cluster at all, so the script now calls `scripts/pg-start.sh`, which runs `initdb`
if `/var/tmp/saloni-pg` is missing and starts the server if it is down. Both are silent no-ops once
done, and `scripts/pg-stop.sh` reverses it. Setting `PGHOST`/`PGPORT`/`PGUSER` points the tests at
a Postgres of your own and leaves the starting to you. The server listens on a Unix socket only,
never on a network port.

It then creates a throwaway database, applies the migrations, runs all
152 assertions, drops it. Each of 53–152 was checked against a database with its own protection
removed, and each fails there — a security assertion that cannot fail is worse than none. `tests/00_local_shim.sql` recreates the `auth` schema, `auth.uid()` and the
`anon`/`authenticated` roles so policies are exercised exactly as in production. **That shim is
never applied to Supabase.** After changing anything in `migrations/`, re-run `scripts/build-setup-sql.sh`.

---

## 8. Environment and secrets

`.env` is **committed on purpose**:

```
VITE_SUPABASE_URL=https://nicdmspejrvruszlwhvm.supabase.co
VITE_SUPABASE_PUBLISHABLE_KEY=sb_publishable_…
VITE_AUTH_PHONE_OTP=false
```

Vite inlines these into the browser bundle at build time, so the key is public no matter where it
is stored. It is public **by design**; RLS is the actual security boundary. This also means the
GitHub Pages build needs no secrets configuration.

**The secret key (`sb_secret_…` / `service_role`) bypasses every policy. It must never be in this
repo, in the app, or in a chat.** Supabase renamed its keys: `sb_publishable_` = old `anon`,
`sb_secret_` = old `service_role`.

**`scripts/check-secrets.mjs` enforces that, because `npm run build` runs it twice.** Before
building it reads every file git tracks; after, every file in `dist/`. It refuses an
`sb_secret_` key, an old-style key whose JWT role is anything but `anon`, a private-key
block, and — in any `.env*` file — a variable *named* like a secret (`SECRET`, `PRIVATE`,
`SERVICE_ROLE`, `PASSWORD`) with a value, which is how the VAPID private key or the worker
secret would arrive. Comments are not read, so the warnings in `.env` itself pass.
`node scripts/test-check-secrets.mjs` proves each rule (13 checks), and was run with a rule
removed to confirm it fails.

**Taking `.env` out of git was considered and rejected**, after an outside review suggested
it: the deploy builds from the committed file, and a `VITE_` value ships to every browser
wherever it is stored, so ignoring the file would break the site and protect nothing. **What
the check cannot do is stop a secret reaching GitHub** — the deploy runs after the push. A
failure means the key is already public and must be replaced in Supabase, not just deleted.

---

## 9. What is real and what is simulated

| Area | State |
| --- | --- |
| Salons, services, staff, prices | **Live from Supabase** |
| Salon ratings | Live (view); empty ⇒ shows "New" |
| **Sign-in** | **Real.** Passcode to e-mail (SMS when enabled). Session survives reloads. |
| **Who you are** | **Real.** Profile screen shows the account, its role, and sign-out. |
| **Language preference** | **Real.** Stored on `profiles.locale`; follows the account, not the browser. |
| **Bookings** | **Real.** Created, moved and cancelled against the database, prices snapshotted. Survive a refresh. Signing in is required to book. |
| **Waitlist** | **Real.** Joining is stored, a cancellation offers the freed seat to whoever waited longest, and claiming makes a real booking. **Still not timely** — every offer now queues a WhatsApp message (0010), but nothing sends one, so an offer is still only seen when the app is next opened. |
| **Notifications** | **Real, and delivered.** Push, not WhatsApp. A freed seat has reached an Android phone through the push service. Two paths stay unexercised: retiring an endpoint the service reports as gone, and iOS. See §10. |
| **The claim link** | **Real.** `?claim=<token>` in the push claims that exact seat, checked for ownership so a forwarded link is worthless. |
| **Salon registration** | **Real.** A salon owner signs up in the app; the row is theirs, created unverified and unpublished. Default opening hours come with it. |
| **Business profile** | **Real.** The same screen becomes an editor afterwards, and shows whether the salon is awaiting review, verified, live — or **turned down, with the reason Saloni gave**, and a line saying that correcting the registration number re-queues it. Approval itself is not the owner's to make. |
| **Saloni's back office** | **Real.** A third way in on the opening screen, and a **Saloni admin** button on the customer Profile and the vendor More screen — all shown only to an account whose profile says `admin`: the register of every salon with the ones awaiting a decision first, and a screen per salon carrying the commercial registration number, the owner's address, the review trail and five actions — approve, publish, turn down, close, and set the commission rate. Every one of them is an `is_admin()`-guarded function, because an admin is `authenticated` like everybody else (guarantee 31). **No notification is sent to the owner by any of it.** |
| **Vendor opening hours + booking interval** | **Real.** An owner edits `working_hours` and `salons.slot_step_minutes`; the booking screen obeys them immediately. |
| **Blocking time out** | **Real.** From the calendar, an owner takes a period off sale — one stylist or the whole salon. `time_off` was already honoured by `available_slots()` and `create_booking()`, so a blocked hour vanishes from the customer's picker and cannot be booked even through the API. |
| **Vendor services and team** | **Real for an owner.** Add, edit, hide and remove, written to `services` and `staff`. Removing archives — bookings reference what they were made at. |
| **Vendor dashboard figures** | **Real.** Today's bookings, the value booked, occupancy and the rating, from `salon_stats()`. "Booked today" is **not revenue** — nothing is paid. |
| **Walk-ins and phone bookings** | **Real.** From the calendar, an owner writes a booking for somebody with no account: a name, an optional number only the salon sees, a specialist or "whoever is free", and services the price comes from. It holds a chair like any other appointment, so the customer's picker stops offering that time. **The customer-facing gate is unchanged** — nobody can book without signing in; this is the salon writing its own diary, and only its owner may. |
| **Vendor day calendar** | **Real, and the owner can act on it.** Appointments for any day in the coming week from `salon_day()`, cancellations included. Tapping one offers confirm, start, complete, no-show, cancel and reassign. |
| **Vendor reviews** | **Real.** From `salon_reviews()`, unpublished rows included and marked. **Replying is real too**, through `reply_to_review()`. |
| **Vendor waitlist** | **Real.** The owner's own queue, with re-offering and extending a hold. **No `SampleDataNotice` remains anywhere in the portal.** |
| **Closing a salon** | **Real.** Under Business details, a sheet that says what stops, what survives and that it releases the account, then asks the owner to type the word. It is what makes account deletion reachable for an owner. **Handing a salon to somebody else is still not built.** |
| **Deleting your account** | **Real, and required by both stores.** A row under sign-out on the Profile screen, then a sheet that says what goes and what stays and asks the person to type the word. It removes the account, the sign-in identity, the queue position, queued messages, devices and reviews; past bookings stay on the salon's calendar with the reference where the name was. Refused while the account owns a salon. |
| **Customer's name** | **Real.** Written to `profiles.full_name` from the profile screen or the prompt after booking. Optional — the salon sees the reference otherwise. |
| **Privacy policy, terms, cookies, deletion** | **Written, with the company filled in** — Oilgy Establishment, CR 7055444090, muh.business@gmail.com, data in Frankfurt (eu-central-1). Four tabs at `?legal`, `?legal=terms`, `?legal=cookies` and `?legal=delete` (the last is Google Play's deletion URL). Age 18+, no fees to customers, photo rights for salons. **No cookie banner, deliberately**: no cookies, analytics or ads exist, and the cookies tab says so. Consent is stated on the sign-in sheet and ticked (unticked by default) on salon registration. Its address is now the operator's **National Address** in Jeddah (SPL proof valid to May 2027), checked in both languages by `10-legal.mjs`. **Still not read by a lawyer.** |
| **Saloni's commission** | **Real, as a record.** A rate per salon and a snapshot per booking (0018); the vendor More hub opens a screen showing what is owed this month and last, from `commission_statement()`. **Nothing is collected** — this is what an invoice will say, not a payment. It replaced a "Payouts · SAR 18,240" row that was invented. |
| Payment | **Not taken through the app, and now said so.** Checkout reads "Confirm booking" and "You pay the salon at your visit… Saloni adds no fees"; the method chosen (cash, mada, card, Apple Pay, STC Pay) records an intention. It used to say "Confirm & pay" and list saved cards ("mada •••• 4921"), an STC Pay balance and Tabby/Tamara instalments, none of which existed. **No card details are ever requested or collected.** |
| **Messages** | **Real** (0025). A customer writes to a salon from its page, or to Saloni's team through the assistant; the owner answers from **More → Messages**, an administrator from **Support** in the back office. One thread per customer per salon, read back every few seconds while open — **there is no realtime channel**, so a reply takes up to six seconds to appear. Unread replies show on the assistant button, on Profile → Messages and in the portal. **Push alerts for messages are built and switched off** (`notification_settings.message_push`) until the worker is redeployed — see `supabase/README.md`. |
| **Saloni Assistant** | **A guide, not AI.** Answers from a written FAQ in both languages (`state/assistant.ts`), matching typed questions by keyword after the same Arabic folding search uses. It says "not sure" rather than guessing and offers a person; it never claims to have passed anything on, which the old script did. What is typed to it never leaves the phone. Built so a model can replace `answerFor()` later and nothing else. |
| **Photos** | **Real, both sides.** A salon owner uploads from the vendor Gallery: resized, orientation applied, and **EXIF stripped** so a phone photo's GPS coordinates never leave the device, into the `salon-photos` bucket and indexed in `salon_media`. The customer now sees them — the home screen's featured card, every salon card, the salon page's header strip, checkout, chat and the booking list. **A salon with no photographs keeps its placeholder tile**, which is a design rather than a gap. |
| **Saved salons and sharing** | **Real.** The ♡ on a salon page saves to the account (0027), so the list follows the customer to another phone; Profile → Saved salons lists them. It used to be forgotten on refresh and listed nowhere. Share hands over `?salon=<id>`, which opens that salon's page; it used to say "Link copied" and copy nothing. Assertion 138. |
| **Confirmations, reminders, salon decisions** | **Built, switched off** (0028, `notification_settings.notices_enabled`) until the worker is redeployed. A customer is told by push — and by e-mail once `'email'` is in `channels` — when a booking is confirmed, moved or cancelled by the salon, and reminded 24 and 2 hours before; a device registered later catches up its reminders. An owner is told when Saloni approves, publishes, turns down (with the reason) or closes their salon. Not told, deliberately: a walk-in, a customer about their own cancellation, an owner about closing their own salon. **E-mail needs a domain of their own** — Resend will not send as gmail.com — so it is unexercised. The confirmation screen offers "Remind me" only when `reminders_on()` says reminders are really being sent. Assertions 139–141. |
| **New booking → salon owner** | **Built, switched off** (0033, `notification_settings.owner_booking_alerts`) until the worker is redeployed. A customer's booking pushes "New booking at …" to the owner with the name, services, time and stylist. The owner turns it on for a phone from **More → New booking alerts**. Not for walk-ins or the owner's own bookings. Assertion 151. |
| **Visits completing themselves** | **Real** (0034). A visit still pending, confirmed or in progress at its end time becomes completed, so it can be reviewed and is counted. The owner can still record a no-show on one of those for 48 hours. Runs whenever the owner's day or a customer's list is read; a pg_cron job (`supabase/README.md`, 0034) makes it run with nobody looking. |
| **Keeping screens current** | **Polling, not realtime.** `hooks/useLiveRefresh.ts` re-reads the owner's day, waitlist, salon and reviews, and the customer's bookings, waitlist and the catalogue (ratings included), every 30–120 seconds while the app is in front, and at once when it comes back (tab shown, window focused, phone app resumed). A failed re-read keeps what is shown. Before this, nothing anybody else did appeared until a restart. |
| **Which side opens** | **Remembered.** A signed-in device opens on the side it last used (`saloni.mode` in localStorage); signing out forgets it. An owner with a salon lands on the dashboard, with **Salon settings** there and **Business profile** on More; registration is for an account with no salon, or one Saloni turned down, which lands on Business details where the reason is. |
| **Finding a salon** | **Real.** A search field at the top of Explore, matching the salon's **name** in both languages — and folding Arabic so `ورده` finds `وردة`. It filters the catalogue already in memory rather than querying, so it works on the sample data too. **Names only, deliberately**: district, tags and category were matched in the first version and deliberately removed, and service names are not searched at all. |
| **Writing a review** | **Real.** A past booking the salon marked completed offers "Write a review"; a visit not yet completed says why it cannot be reviewed yet. Final once posted. The salon page reads them through `public_reviews()` (0024) with a first name and initial. **A salon that never marks visits complete never gets reviewed** — that is the policy working, and the thing to watch. |
| **Cities and location** | **Real.** Explore chooses a city (27, both languages, remembered on the device); a salon lists every city it serves and may give a Google Maps link or its pinned position (0023). "Call" and "Directions" use the salon's own number and location and are hidden when it gave none. |
| **Framing a photograph** | **Real.** Drag, zoom and a Wide/Square/Original shape before upload; only the framed pixels are drawn on the canvas that strips EXIF. |
| **Open now** | **Real.** The salon page says "Open now · until 23:00" or "Closed now · opens tomorrow at 10:00" from the salon's own `working_hours`, in Riyadh time (`lib/hours.ts`). It said "Open now · until 11:00 PM" and "Private rooms" for every salon until an audit found it; hours that fail to load are not guessed at. Explore's list is headed "Salons", not "Near you" — the app does not know where anybody is. |
| **Prices shown with VAT** | **Every customer-facing price includes VAT** (`withVat()` in `data/services.ts`): the service list, struck prices, "from" on the cards, the running total and checkout, which lists VAT-inclusive lines and then the VAT they contain. Display only: salons still enter prices **before VAT** (the editor says so and shows the customer's figure) and `create_booking()` adds it as before. VAT is now computed to the halala on screen too; it used to be rounded to whole riyals (SAR 150 showed 173 and was booked at 172.50). |
| **Availability** | **Real.** Times come from `working_hours`, the chosen services' length and the bookings already made, via `available_slots()`. Taken times are shown greyed rather than hidden. Falls back to the sample grid with no backend. |

---

## 10. Pending issues and known gaps

**No `TODO(roadmap …)` markers are left in the code.** The last of them was the Gallery's
upload button, which now works.

The two waitlist markers are gone: 0009 made it real. What is still missing there is the
*notification*, not the mechanism — see below.

**Authentication gaps:**
- **Never tested from here, but it does work.** The development sandbox cannot reach
  `supabase.co`, so every run of the sign-in flow in this repo was against stubbed HTTP
  endpoints. What proves the real one is the owner's own use of the deployed site: writing
  a photograph into their salon's folder requires a session whose user owns that salon, and
  the policies would have refused it otherwise. So e-mail passcode sign-in is exercised;
  every claim about it here still comes from stubs plus that, not from a test.
- **Phone OTP has never sent anything** — no SMS provider has been configured.
- **`profiles.full_name` is written now**, but only ever by the account itself, and only a name —
  there is still no wider "edit your details" screen, and `profiles.phone` is never set.
- **An account can be deleted from inside the app** (0016), and since 0019 a salon owner can
  reach that too: closing the salon detaches them, and deletion then works unchanged. The
  refusal now points at a way out that exists rather than at support. **Handing a salon to a
  different owner is still not built**, and that is deliberate rather than pending: a transfer
  needs the other party's consent, and doing it by e-mail lookup would make the app an
  enumeration oracle and let anybody drop a business, with its obligations, on somebody who
  never agreed. That wants an invitation somebody accepts — a feature, not a column.
- **`role` is still not what gates anything.** Ownership does: the portal shows real data only for
  the salon whose `owner_id` matches the signed-in user, and the policies reject writes from anyone
  else (assertions 32 and 34). `profiles.role` remains decorative — a vendor with no salon row sees
  the sample portal, same as a customer.
- The profile screen's invented rows ("Saved salons 6", "3 cards") are **gone**. "Notifications ·
  On" remains and is still decorative — no notification is ever sent.

**Booking lifecycle.** Create, move and cancel all go through `data/bookings.ts`.
**Rescheduling is an UPDATE, not a new row** — the customer keeps their reference, the price
snapshot is untouched, and the salon sees one appointment that moved. It also skips checkout
entirely, because the appointment was already paid for (or not) once. Cancelling sets
`status = 'cancelled'` and keeps the row: it is history the salon needs, and the exclusion
constraint ignores cancelled rows, so the slot frees immediately.

**Booking gaps:**
- ~~The two inserts are not one transaction.~~ **Fixed in 0008**: `create_booking()` is one call
  and therefore one transaction, so the compensating delete is gone along with the orphan it could
  leave.
- **Times are real now.** `available_slots()` computes them from `working_hours`, the services'
  length and existing bookings, for new bookings and reschedules alike. The database is still the
  final authority: a slot can be taken between being offered and being confirmed, and the app still
  says "That time was just taken" — but it is now a genuine race, not the everyday case.
- ~~"Any professional" is outside the no-double-booking constraint at write time.~~ **Fixed in
  0008**: a chair is assigned before the insert, so the constraint applies. See §7.
- **Nothing is paid.** `payment_method` is recorded but `paid_at` stays null, because no money
  moves. Do not treat a booking as paid.

**Security posture, and the audit that produced 0006.** Three live holes were found by attacking a
throwaway database rather than by reading the policies, and all three shared one cause: 0002's
column-blind grant (§7). They are closed, and each has an assertion that fails if the protection is
removed. Worth knowing they existed, because the same mistake is easy to repeat:
- A customer could `update profiles set role = 'admin'` on their own row and then read every
  profile, every booking at every salon, and every unpublished salon.
- A salon could rewrite the reviews written about it — a 1.0 became a 5.0, still in the customer's
  name — and `salon_ratings` averaged the result.
- Either side of a booking could rewrite its price, or mark it paid.

**That audit is now fully closed.** The last item — `createBooking` stating the price from the
browser — went with 0008: `authenticated` has no INSERT on `bookings`, and `create_booking()`
prices from the salon's own rows.

**A second audit, and it found more than the first.** Thirteen findings, run as attacks against a
throwaway database rather than read off the policies. One critical, three high, five medium, five
low; twelve are closed in 0015 with assertions 95–106, each confirmed to fail against a database
missing its protection. The full report is the artifact linked from that session, and the shape is
in §7: a policy says whose row, never what is in it.

Worth keeping, because these are the ones that would have been found by somebody else:
- **Any account could publish a salon** — INSERT was column-blind, so `is_verified` and
  `is_published` could arrive true and the salon was in the catalogue with no registration checked.
  That is the whole verification step, skipped by one request.
- **A customer could hold a chair all day for free** by stretching their own booking's `ends_at`,
  and could move it onto a *different salon's* stylist, occupying a chair at a business they had
  never dealt with. Both from a grant that stopped being needed when 0008 landed.
- **One salon could sabotage another** two ways: `time_off` naming a rival's stylist (offered by
  `available_slots()`, then refused by `create_booking()` — invisible, and for as long as the row
  lasted), and `staff_services` linking its own stylist to a rival's service, after which nobody at
  that rival was qualified to do it.
- **Every visitor was handed every salon's CR number**, because the catalogue asked for `select *`.
- **A photograph row could point into another salon's folder**, so a salon could display a rival's
  pictures without ever touching their files. The storage rules were right; the row was not.
- **Nothing capped bookings per account**, and nothing is paid.

**A third pass, at what the second one skipped, found two more.** The 0015 audit went at the
tables and their policies; it did not go at the functions that move things around afterwards.
Both of these were demonstrated before being fixed, and both are closed in 0017 with assertions
110 and 111:

- **A cap on INSERT is not a cap.** 0015 stopped an account taking more than three of a salon's
  slots in one day — at the moment of booking. `reschedule_booking()` then moved a booking to any
  day, and nothing counted again: three on Monday, three booked elsewhere and moved onto Monday,
  six. A rule that reads as enforced and is not is worse than a gap somebody knows about, and this
  one was mine, written and shipped hours earlier.
- **A push endpoint was a proof of nothing.** `register_push_device()` upserts on the endpoint and
  hands it to the caller — deliberately, because a browser two people share has one endpoint and
  must follow whoever signed in last. It asked for nothing but the URL, so anybody who learned one
  could take it: the owner's own seat offers stop, and the taker's arrive on somebody else's
  phone. 0011's own comment names this as the risk it was closing. It did not close it. Taking
  over another account's row now needs the subscription's keys.

The lesson worth keeping: **a rule enforced in one place is a rule until somebody finds the other
place.** Both of these were rules the schema genuinely stated, walked around by a function that
was written before the rule existed. When adding a constraint, ask which existing functions could
move a row past it.

**A fourth pass, at what the third skipped (0029).** The earlier audits went at tables,
policies and the functions that move rows; this one went at the worker and at what the
policies let anybody read. Four, each demonstrated, each with an assertion confirmed to
fail against 0028: the worker would post to any address (SSRF), unbounded devices could
stall the outbox, an owner could zero their own commission, and the time-off reason was
public. The six lower-severity findings are closed too: 0030 hides reviewer, owner and
staff ids, caps registration at one salon per account and per CR number, and bounds
names; the worker secret is set (by the owner, in the dashboard); the Android manifest
allows no backup or device transfer; and the built site carries a Content-Security-Policy
(`vite.config.ts`, browser check 23). **0030 is the first migration that must follow its
app change rather than precede it** — see `supabase/README.md`. Found while testing 0030:
0029's device cap could drop the device being registered when two registrations shared a
transaction; 0030 corrects it.

What is deliberately *not* closed: rate limiting on sign-in (a Supabase setting, not a
schema change), deposits (needs payments), photo moderation (a product decision), and deleting an
account (a store requirement, done separately in 0016). The worker's open endpoint is closed **opt-in** —
`SALONI_WORKER_SECRET` plus a matching header on the cron job, because requiring it outright would
have stopped every notification the moment it deployed. Its response says `guarded: true` once set.

**A second finding, from 0010, of exactly the same shape.** Every migration since 0003 ends its
functions with `revoke all on function … from public`. That line has never revoked anything.
Supabase — and `tests/00_local_shim.sql`, which mirrors it — sets default privileges granting
EXECUTE on every new function to `anon`, `authenticated` and `service_role` *by name*, and revoking
from PUBLIC leaves named grants untouched. Checked rather than assumed: before 0010, all thirty
`security definer` functions were executable by an anonymous visitor. Most did not matter, because
the guard is inside the body — `salon_day()` checks `is_salon_owner()` and does not care who calls
it. Two did:
- `waitlist_matches()` has no guard, so any visitor could list the customer ids waiting at any salon.
- `offer_next_for_slot()` has no guard, so any account could force offers and spend other people's
  one turn at a slot.

**And the other half of that same lesson, found in 0022 by Supabase's own Security Advisor.**
It reported sixty warnings and zero errors, and most were shape rather than substance: every
function it called "callable without signing in" was called as an anonymous visitor and every
one refused — `is_salon_owner()` answers 42501 on the first line, and a trigger function cannot
be called at all (`0A000`). **Nothing leaked.** But twelve functions that need a session were
genuinely reachable by `anon`, and the reason completes the rule:

- `revoke all on function f from public` leaves Supabase's **named** grants to anon and
  authenticated — that is the 0010 finding.
- `revoke execute on function f from anon` leaves the **PUBLIC** grant, which anon inherits
  through. `proacl` still reads `{=X/postgres,…}` and that leading `=X` *is* public.
- **Neither works alone. Both are required, every time.** 0005 wrote only the first, which is
  why `salon_day()` was out of anon's reach and `salon_stats()` — its neighbour in the same
  migration — was not.

**Three functions must stay anon-executable and the advisor is wrong about them.** Row policies
are evaluated as the querying role, so `anon` needs EXECUTE on everything a policy calls.
`salons_select_published` calls `is_admin()`, and an unpublished salon — which production always
has — forces that branch. Revoking it answers `permission denied for function is_admin` and
**the customer catalogue goes blank for every signed-out visitor**. Proven, not assumed, and
assertion 128 exists so nobody tidies it away. `btree_gist` stays in `public` for a related
reason: the exclusion constraint behind guarantee 1 depends on it, and moving it means
rebuilding that constraint on a live database.

Assertion 84 was sharpened rather than added to: it now checks **which role** can reach a
function, not merely whether the name is on a list, so this class of mistake fails the suite.

**All sixty warnings, and what 0022 leaves.** 37 "signed-in users can execute" → 34, which
is this app's entire RPC surface and has to be callable by a signed-in user; 19 "anon can
execute" → 4, the three policy helpers plus `available_slots()`; 2 mutable search paths → 0;
`btree_gist` in `public` stays, deliberately; and `auth_leaked_password_protection` is a
dashboard toggle that is **a no-op for Saloni either way** — there is no password anywhere in
this app (§6), so there is nothing for HaveIBeenPwned to check. Worth enabling regardless,
because it costs nothing and becomes correct the day password sign-in is ever added. **The
advisor will still show ~40 warnings after all this, and that is the right number** — it flags
shape, and the shape of a guarded RPC is indistinguishable from the shape of an open one.

Both are closed, along with the sender functions 0010 adds — `claim_pending_notifications()` would
have been the worst of them, returning the phone number and name of everybody with a message
queued. **The durable fix is assertion 84**, which enumerates every `security definer` function
against an allow-list and fails if a new one is reachable. The same mistake cannot ship twice.

**The waitlist is real, and now half-notified.** The queue, the 15-minute holds, passing a lapsed
hold to the next person, opening the slot to everyone once they have all had a turn, and claiming —
all genuine, all in the database. 0010 added the missing half and stopped short of finishing it,
deliberately:

- **What is built.** Every offer queues a message in the `notifications` outbox — the customer's
  own language, the salon and services in both, a single-use claim link built from the
  `claim_token` 0009 has been generating all along, opt-outs honoured, a cap on how often one
  person is pinged, and quiet hours that stretch the hold rather than wake anybody. The app is
  installable, registers the browser as a device, and asks permission at the one moment it makes
  sense. The worker composes the words and pushes them. Assertions 77–86, 32 browser checks,
  17 on the message text.
- **The channel is push, not WhatsApp** (0011). Push is free, instant, needs nobody's approval and
  opens the app it came from. WhatsApp is switched off rather than deleted —
  `notification_settings.channels` decides, `docs/whatsapp-waitlist-template.md` is parked with
  what turning it back on would take, and assertion 86 keeps that path honest.
- **It has delivered.** A freed seat reached an Android phone through the push service.
  Recorded this time on a chain of evidence rather than a report, because an earlier claim
  here was wrong: a `push_subscriptions` row exists for that device, and the worker answers
  `200` instead of the `401` it had been answering once a minute. Both were false when the
  first claim was made, which is exactly why it was false.
- **Three faults stood between "built" and "delivered", none of them visible from the phone.**
  Worth keeping, because each looked like the others:
  1. The cron job the dashboard created posted **without a key**. The gateway answered 401
     before the function ran, every minute, while `pg_cron` reported success throughout —
     `pg_net` posts asynchronously and never sees the reply. A green scheduler said nothing
     about a dead feature. `net._http_response` is where the truth was.
  2. `pg_net`'s default **1000 ms timeout** discarded the reply unread even when it came.
  3. The browser held notification permission with **no subscription ever saved**, and
     nothing would ever create one: `syncExisting()` only re-saved a subscription that
     already existed, and joining only subscribed while permission was still `default`. One
     failed registration was therefore permanent. Six offers produced nothing and no error.
     Fixed at both ends, with a browser check that fails against the old code.
- **Messages are sent at high urgency**, and that is not a detail. web-push defaults to
  `normal`, which lets Android hold a message until the phone next leaves Doze — in practice
  until somebody unlocks it, which looks exactly like push "only working when the browser is
  open". A seat held for fifteen minutes cannot afford that. Found by the owner testing on
  his own phone, not by any test here.
- **iPhone needs installing first.** Safari only exposes push to a page added to the home screen,
  so an iPhone in an ordinary tab is told exactly that, in both languages. There is no way round
  it before the Capacitor wrap.
- **The claim link works** (0012). The push carries `?claim=<token>`; the app reads it on
  load, claims that seat through `claim_offer_by_token()`, and lands on Bookings. The
  token names the offer and authorises nothing by itself — ownership is still checked — so
  a forwarded link claims nothing. It is stripped from the address bar immediately, or
  tomorrow's refresh would re-claim a seat and report an error about something that
  worked. Assertions 87 and 88, 16 browser checks.
- **Nobody is queued for who has not installed it.** A push row is only written when the customer
  has a registered device, exactly as a WhatsApp row needed a phone number. So the outbox stays
  empty until people start adding Saloni to their home screens — which is a real adoption question,
  not a bug, and the reason the native wrap still matters.

Two older consequences still hold:
- **Nothing advances on a timer.** There is no job runner, so a lapsed hold is swept whenever
  somebody next reads the waitlist — both read functions sweep before they answer.
- **The salon can push it along.** "Notify" re-offers a lapsed slot to whoever is next, and
  "Give longer" extends a hold — but only when nobody is queued behind, since holding a seat for
  one person while others wait costs them their turn for nothing.

**Photographs are built end to end.** Migration 0013 makes the `salon-photos` bucket and
the rules for it; `lib/images.ts` prepares a file; `data/photos.ts` uploads it and records
it in `salon_media`; the vendor Gallery does all of that from a real button; and
`loadCatalog()` reads the rows back so the customer's side shows them. 32 browser checks on
the customer's half, confirmed to fail against the code before them.

- **It works on the live site**, confirmed by the owner rather than by a stub: a photograph
  uploaded from the vendor Gallery shows on the customer's side of the deployed app. The
  first attempt showed nothing, and the reason is worth keeping: the work was committed to
  a feature branch, and **the site is built from the default branch**. The code was right
  and the page had none of it. "Committed" is not "deployed" — see §12.

- **The placeholder tiles are still there, and still right.** Most salons have no
  photographs, so `components/Photo.tsx` paints the tile and lays the photograph over it:
  a slow image reveals the design rather than a white hole, and one that 404s — a stale
  row pointing at a deleted object — falls back to it rather than to a broken-image icon.
- **Staff and service pictures are still placeholders**, and nothing uploads them. Only
  the salon has a bucket folder; `salon_media` is per salon, not per stylist.

- **The path is the permission.** Every object is `<salon id>/<kind>/<file>`, and 0013's
  policies read the salon out of the first segment. `data/photos.ts` is the only place that
  builds a path, on purpose: construct one anywhere else and the policies stop applying
  while still appearing to be there. Assertion 89 is the guard — a rival salon can neither
  upload into your folder, move your photograph into theirs, nor delete it.
- **EXIF is removed by re-encoding, not by editing.** A canvas holds pixels and nothing
  else, so the output has no metadata rather than metadata that was tidied. Orientation is
  applied *before* that, because a portrait phone photograph is usually stored landscape
  with a tag saying "rotate me" — strip the tag without acting on it and every portrait
  photograph in the app lies on its side. `07-photos.mjs` proves the coordinates are gone
  by reading the bytes leaving the browser, not by trusting the function's name.
- **Photographs are described in both languages** (0026): the Gallery marks each one
  "+ Describe" until its owner writes what it shows in English and Arabic, and the
  customer's side reads the description in the app's language. Assertion 137.
- **Accessibility pass (WCAG 2.1 AA).** Five text colours failed 4.5:1 — the faintest grey
  was 2.4:1 — and were darkened in `theme.ts`; the keyboard focus outline is `!important`
  because five text fields switched it off inline. `20-checkout-and-access.mjs` checks both.
- **Nothing moderates an upload.** These appear on a public salon profile, and the only
  limits are size, dimensions and MIME type.

**Walk-ins close the biggest hole a real salon would have hit**, and it is worth being
precise about what did and did not change. A salon's day is mostly people at the counter
and on the phone. Until 0014 there was nowhere to put them: `create_booking()` takes no
customer parameter, so a booking could only belong to `auth.uid()`. The owner's choices
were to tell the app nothing — and have it sell an hour somebody was already sitting in —
or to block the time out, which stopped the slot being sold but recorded no customer, no
service and no value, leaving "Booked today", occupancy and the day list all wrong.

- **What did not change: the customer-facing gate.** `authenticated` still has no INSERT on
  `bookings`, `create_booking()` still books for the caller alone, and no visitor can create
  a booking under any name. `create_walkin_booking()` refuses anybody who is not the salon's
  own owner (assertion 93), and what it writes belongs to the salon: the person named on it
  has no account, never sees it, and cannot cancel it.
- **Three checks are deliberately relaxed, all because this records what happened rather
  than offering what has not.** A time in the past is allowed — the walk-in worth writing up
  is the one already in the chair. Opening hours are not checked; a salon that stayed late is
  describing its own day, and refusing the entry would not make the day shorter. Time off is
  not checked for a named stylist, because reality beats the salon's own earlier note.
- **What is not relaxed is the chair.** A staff member is assigned before the insert, so the
  exclusion constraint applies exactly as it does to a customer's booking. Assertion 91
  covers both halves: the customer's picker stops offering that person, and the salon cannot
  double-book them either.
- **A walk-in earns nobody a review**, because a review needs a completed booking of the
  reviewer's own and this belongs to no account. Correct rather than missing — there is
  nobody to attribute it to.
- **`reschedule_booking()` refuses walk-ins**, to the owner as well, because it checks the
  caller owns the booking. When 0014 landed, moving one was a plain UPDATE of its times — which
  0015 has since revoked, because the same grant let a customer stretch their own booking across a
  day. **So a walk-in's time cannot be changed at all today**: the owner cancels it and writes
  another. Worth fixing when somebody asks, as an owner-guarded move function beside
  `reassign_appointment()`.
- **What is still missing: nothing tells the person.** No push, no reminder, no confirmation
  — the salon has their number and that is the whole channel. Fine for somebody standing at
  the counter; thinner for a booking taken by phone a week ahead.

**The privacy policy and terms are written, and are a draft.** Both stores refuse a
submission without a policy at a public URL, and the Saudi PDPL wants one whether they ask
or not. `screens/customer/Legal.tsx` is that page: both documents, both languages, reachable
from the Profile screen signed in or out, and at `?legal` / `?legal=terms` — read in
`initialStateFor` before the first render, so a reviewer following a link lands on the policy
rather than watching the chooser flash past. Unlike `?claim` the parameter is **left in the
address bar**, because re-reading a policy is idempotent and a reviewer who reloads or
forwards the link should get the same page back. 45 browser checks, confirmed to fail against
the code before them.

- **It was drafted from the schema, not from a template**, which is the only reason it is
  worth anything. Every line of "what Saloni keeps" is a column that exists; every line of
  "what it never asks for" is one that deliberately does not — no card details (nothing is
  paid, `paid_at` is never set), no location, no analytics. It says a salon sees
  `nullif(full_name, '')` and nothing else, and it sets out 0016's split: the person goes,
  the salon's record of the day it worked stays with the reference where the name was.
  **If a migration starts collecting something new, that list is part of the change** — and
  so it was for 0021, which gave Saloni's own administrators sight of a commercial
  registration number and an owner's sign-in address. Nothing new is collected, but the
  policy said that number was "readable only by the account that owns the salon", which had
  stopped being true. It now names the administrator, and says a refusal's reason is stored
  and shown to that salon's owner alone. A policy that is merely out of date is a policy that
  is wrong.
- **Nobody who wrote it is a lawyer**, and the page says so above everything else rather
  than in a footnote. It also names the three blanks somebody has to fill: the company
  behind Saloni, a contact address for privacy questions, and the country the database is
  hosted in. None of them could be answered from this repository, and inventing any of the
  three would have been worse than leaving it visibly empty.
- **Latin names inside the Arabic text** — Supabase, GitHub Pages, Google Fonts — are marked
  `[[…]]` in the dictionary and wrapped in `.ltr-run` by a small renderer in `Legal.tsx`,
  because `Dictionary` values are plain strings and there is nowhere else to put the markup.
- **Google Fonts is gone.** The typefaces are bundled from `@fontsource/*` (SIL Open Font
  License) and imported in `main.tsx`, so opening the app contacts no third party but
  Supabase. The policy says so; do not add a CDN font back without changing it.

**Structural gaps:**
- **Owners are now told** (0028) when a salon is approved, published, turned down or
  closed — once notices are switched on; see the table in §9.
- **Verification is still a human decision, but no longer a dashboard one.** A registered salon
  stays invisible to customers until an administrator checks its commercial registration — that
  part is deliberate and is the only human check in the product. What changed in 0021 is where
  it happens: there is now an admin section in the app, so approving, turning down, publishing,
  unpublishing and closing are all done from a screen with a review trail behind them. **What is
  still missing is the notification**: an owner who is approved learns it by opening the app, and
  one who is turned down learns it the same way. That is the next obvious thing to build on top
  of the outbox 0010 already has.
- **Two things the back office does not have.** There is no record of who changed a salon's
  commission rate — `reviewed_by` covers the verification decision only — and no audit log
  beyond the latest state of each salon. Both are worth adding before more than two people share
  the job. And an administrator is still made by hand in the Supabase dashboard
  (`update profiles set role = 'admin'`), deliberately: see guarantee 31.
- **Messages: what is not built.** No realtime — threads are re-read every six seconds while
  open and inboxes every fifteen. No attachments or photographs in a message. No way to mark
  a support thread resolved: it is one thread per customer forever, like a messaging app. A
  push alert opens the app, not the conversation itself. Nothing moderates what is written,
  beyond the length and rate caps. And an administrator cannot see a customer–salon thread
  even when it is the subject of a complaint — deliberate, and stated in the privacy policy;
  the customer can quote it in their support thread.
- **One salon per owner.** `createSalon` refuses a second, because every portal screen assumes one
  and a second would silently never be shown. The schema permits more.
- **The vendor portal is now entirely per-owner.** Registration, hours, interval, services, team,
  the dashboard figures, the day calendar, reviews and the waitlist are all the owner's own, and
  **no `SampleDataNotice` remains** — a visitor who owns no salon still sees the bundled demo, with
  the whole-portal notice explaining why.
- **The calendar's "+ Add" is now "Block out time".** An owner takes a period off sale —
  one stylist or the whole salon, with a reason only they see — and it disappears from the
  customer's time picker immediately. The enforcement was already there: `time_off` has been
  honoured by `available_slots()` since 0003 and `create_booking()` since 0008, so this is a
  screen for a guarantee the database was already making. What it is *not* is a booking —
  that is the walk-in sheet beside it, added in 0014.
- **The dashboard's today list is read-only** and links to the calendar instead. One place to act
  on an appointment is clearer than two.
- **Occupancy is still capped at 100%**, though the cap should now be unreachable: every booking
  made since 0008 holds a chair, so a day cannot be oversold. Rows created before it can still
  exceed the hours, which is the case the cap now covers.
- **The dashboard is today only.** No week, no month, no trend beyond yesterday's count.
- Open signup: anyone visiting the public demo can create an account. Accepted for now — a
  signed-in visitor sees exactly what a guest sees.

---

## 11. Suggested next steps

1. **Photographs are finished** — both sides, see §10. What is worth doing next about them
   is small and can wait: an `alt_ar` beside `alt_text` with a way for an owner to write
   both, ordering the strip by dragging, and some answer to moderation before the app is
   public. None of it blocks anything.
2. ~~Confirm the live site.~~ **Done, by the owner, in their own browser** — a photograph
   uploaded through the vendor Gallery appears on the customer's side of
   https://de7mi0.github.io/Norisu/. That is the first end-to-end proof against real
   Supabase rather than a stub, and it settles four things at once: the bucket is public,
   the anonymous read policy on `salon_media` works, the storage URL the app builds is the
   right one, and an owner really can sign in and write through the policies.
3. **Payments** — deliberately deferred until closer to launch; see `ROADMAP.md` Part B, Phase 2.
   Nothing is paid today: `payment_method` is recorded but `paid_at` stays null. **Start the
   commercial registration and payment-gateway paperwork early** — it runs for weeks in the
   background and is the thing most likely to delay launch.
4. **Get the privacy policy and terms read by a lawyer**, and fill the three blanks the page
   names. It is written, in both languages, at a URL a store reviewer can open — see §10 —
   but it is a draft until somebody qualified says otherwise, and both stores will ask for
   the URL before anything else.
5. Compliance and the Capacitor wrap — `ROADMAP.md` Part B, Phases 4–5. **Native push is
   built and on**; what remains is seeing an offer arrive on a real Android phone.
6. **Tell an owner what happened to their salon.** The back office (0021) records every
   decision and the owner reads it — but only by opening the app. The outbox 0010 built for
   waitlist offers is the obvious channel: approved, turned down, published, closed. It is a
   row and a worker branch rather than a feature, and it is the difference between a review
   queue and a review queue somebody notices. **Do this before a second person starts using
   the back office**, because two people each assuming the other told the salon is the failure
   mode here.
7. **Turn on message alerts** once 0025 is applied: redeploy the worker, then flip
   `message_push` — two steps, in that order, in `supabase/README.md`. Until then a reply is
   only noticed when somebody opens the app.
8. **An AI assistant, when wanted.** The guided assistant answers from `state/assistant.ts`;
   swapping `answerFor()` for a call to a model (an Edge Function holding an Anthropic key,
   never the browser) changes nothing else — the handoff to a person stays as it is. It costs
   money per conversation and needs a decision about what the model may see; `norisu-ai` is
   the repository reserved for it.
9. **Make yourself and your partner administrators.** One `update` per person in the Supabase
   SQL Editor — `supabase/README.md` has it click by click. Nothing in the app can do this,
   deliberately: see guarantee 31.

---

## 12. Working conventions

- **Verify, don't assume.** DB changes are proven with `./scripts/test-db.sh` (152 assertions);
  UI changes with `scripts/browser-tests/` (912 checks, both languages), and the words a
  notification carries with `node --experimental-strip-types scripts/test-notification-text.mjs`
  (36 checks, both languages). Do not report something as
  working because the code looks right.
- **A security assertion that cannot fail is worse than none.** Every assertion from 53 onward was
  run against a database with its own protection removed, and each fails there. Do the same for
  any new one — it takes a minute and it is the difference between a test and a decoration.
- **They run by themselves now** (`.github/workflows/tests.yml`) on every pull request and
  before every deploy: `deploy.yml` waits for them, so a merge that fails a check does not
  reach the site. **Seen working on GitHub**: the first pull request ran all three jobs
  green and the deploy behind it went out only after them.
- **The two suites prove different halves.** The browser checks stub Supabase, so they can say
  nothing about whether a grant or policy would really allow something; the database assertions are
  the evidence for that. Neither substitutes for the other.
- **Say what you could not verify.** Every claim in this document that could not be tested is
  marked as such. Keep it that way.
- **Commit messages explain *why*,** and state known gaps honestly.
- **Every push to the default branch redeploys the live site** — check the Actions run goes green.
  Work on a feature branch; merging to `claude/saloni-prototype-dev-idl8tr` is what publishes.
- **A new Postgres function is public until you say otherwise, and saying otherwise means
  naming `anon` and `authenticated`.** `revoke ... from public` does nothing on Supabase (§10). If
  a function is internal or for the sender only, `revoke execute ... from anon, authenticated` and
  grant it back to whoever genuinely needs it. Assertion 84 enforces this, so forgetting fails the
  suite rather than shipping.
- **Code style:** no `dangerouslySetInnerHTML`, no `eval`; user input is length-capped and rendered
  as text; real `<button>` elements with focus styles; `lang`/`dir` kept in sync.
- **The user is not a developer.** Explain changes in plain language, and when something needs
  doing in an external dashboard, give click-by-click steps rather than assuming familiarity.

### Sandbox quirk worth knowing

The Claude Code environment's egress proxy **blocks `supabase.co` and `github.io`**, so an agent
working on this repo **cannot** query the live database or load the deployed site. Work around it
by running Postgres locally with the same schema (`./scripts/test-db.sh`, which starts and if
necessary creates that Postgres itself) and by testing the app's fallback path. Playwright is not a dependency — install it ad hoc (`npm install --no-save
playwright`, browser at `/opt/pw-browsers/chromium`, a stable link to whichever version is installed). For anything needing
a *working* backend, `page.route()` the Supabase endpoints (`**/auth/v1/otp*`, `**/auth/v1/verify*`,
`**/rest/v1/profiles*`) and answer them yourself. **Live behaviour has to be confirmed by the user
in their own browser.**
