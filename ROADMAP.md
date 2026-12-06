# Saloni — roadmap

Where the product goes from here. Today Saloni is a **front-end prototype**: it looks and
behaves like the real thing. The catalogue, sign-in, bookings, availability and the salon owner's
own dashboard, calendar, walk-ins, reviews, waitlist, notifications, photographs and messages
between customers, salons and Saloni are real and survive a refresh; payment is still simulated,
and the Saloni Assistant is a written guide rather than an AI model.

Two decisions are settled and shape everything below:

- **Distribution:** native apps on the **App Store and Google Play**.
- **Waitlist alerts:** **push notifications + WhatsApp**.

> The Saudi regulatory points in this document (ZATCA e-invoicing, PDPL, commercial
> registration) are flagged as things to build for and to **confirm with an accountant and
> a lawyer**. They are not legal advice.

---

## Part A — Backlog

Three gaps recorded for implementation. Each names the file where the work lands.

### 1. Editing services

**Now:** `src/screens/vendor/Services.tsx` lets an owner add a service and switch it
between Live and Hidden. There is no way to **edit** or **remove** one — a typo in a price
means the service is stuck wrong. The Staff screen has the same hole in a worse form:
`src/screens/vendor/Staff.tsx` renders an "Edit" label that isn't even a button.

**To build:**
- Reuse the existing `SheetModal` / `SheetField` (`src/components/SheetModal.tsx`) in an
  edit mode, prefilled from the record — not a second form.
- Editable fields: name, Arabic name, price, duration, discount.
- Delete should **archive**, not hard-delete, so historical bookings keep their reference.
- Add `updateService` / `deleteService` actions alongside the existing `saveService` in
  `src/state/appReducer.ts`.
- Same treatment for staff members, wiring up that dead "Edit" control.

**Design decision to get right:** **snapshot the price onto the booking when it is made.**
If a salon raises a haircut from 150 to 180, every past booking and receipt must still say
150. Read prices from the booking record, never by looking the service up again later.

### 2. Photo upload

**Built, both sides.** Migration 0013 creates the `salon-photos` bucket and the policies
that let an owner write only inside their own salon's folder — the path is the permission,
and assertion 89 proves a rival cannot upload into, move out of, or delete from it.
`src/lib/images.ts` applies orientation, resizes to 1600px and re-encodes through a canvas,
which is what removes the EXIF; `src/data/photos.ts` uploads and records it in
`salon_media`; the vendor Gallery does all of it from a button that used to have no
handler at all.

**And the customer sees them.** `loadCatalog()` reads `salon_media` alongside the salons,
so a salon arrives with its cover and its strip attached: the featured card, the salon
cards, the salon page's header, checkout, chat and the booking list all prefer a real
photograph. A salon with none keeps its placeholder tile, which is a design and not a gap —
that path is checked as carefully as the other, because it is the one most salons are on.

**Confirmed live.** A photograph uploaded through the vendor Gallery appears on the
customer's side of the deployed site — checked by the owner in their own browser, which is
the only place it can be checked, since the development sandbox cannot reach Supabase
storage at all.

**Still open beyond that:**

- `salon_media.alt_text` is one string in a bilingual app, and no screen lets an owner
  write it. Until one does, the salon's name is the alt text on the photograph it leads
  with and the rest are marked decorative.
- Nothing reorders the strip; it runs cover first, then `sort_order`, which no screen sets.
- Nothing moderates an upload, and these appear on a public profile. Size, dimensions and
  MIME type are the only limits.
- Photographs for individual services and stylists, which have their own placeholder tiles.

### 3. Notifying a customer when a seat opens

**Now:** steps 1–5 below are built (migration 0009), and step 8 with them. Migration 0010
added the queueing half of step 6 and all of step 7: every offer writes a row to the
`notifications` outbox, in the customer's language, with a claim link, honouring opt-outs
and a rate cap, and holding rather than waking during quiet hours.

**The channel is push, from Saloni itself** (migration 0011). It is free, instant, needs
nobody's approval, and the notification opens the app it came from. Web Push to begin
with — an installed page can be notified while closed — with native FCM/APNs registering
in the same table through the same function once the Capacitor wrap exists, so only the
worker's last hop changes. WhatsApp is switched off rather than deleted;
`docs/whatsapp-waitlist-template.md` is parked with what turning it back on would take.

**It is switched on.** VAPID keys are set, the worker is deployed, and pg_cron calls it
every minute. Step 5 — the one-tap deep link — is built too (migration 0012): the push
carries `?claim=<token>`, the app reads it on load and claims that seat, and ownership is
still checked so a forwarded link is worthless.

**It works.** A freed seat has reached an Android phone through the push service. Getting
there took three separate faults, none of which was visible from the phone and each of
which looked exactly like the others: a cron job posting with no key (401 every minute,
while pg_cron reported success, because pg_net never waits for the reply), pg_net's
one-second default timeout discarding the answer, and a browser holding notification
permission with no subscription ever saved and nothing that would ever create one.

Two paths are still unexercised: retiring an endpoint the push service reports as gone,
and iOS, which needs the page added to a home screen first.

One lesson from that first real test, worth keeping: messages go out at **high urgency**.
The default is `normal`, which lets Android hold a message until the phone leaves Doze,
and a seat held for fifteen minutes cannot wait for somebody to unlock their screen.

**How it should actually work:**

1. **Store the waitlist.** Each entry: customer, salon, service, date, time preference,
   and `created_at`.
2. **Trigger** when a booking is cancelled or rescheduled — or when the owner taps Notify.
3. **Match** entries for that salon and date against the freed slot's service and the
   customer's stated time preference, ordered by `created_at` so it is genuinely
   first-come-first-served.
4. **Offer it to one person at a time, with a hold.** Send the offer with a unique claim
   token and reserve the slot for ~10–15 minutes. If it expires unclaimed, pass it to the
   next person automatically.

   This is the decision worth thinking about. Broadcasting to everyone at once fills the
   seat fastest, but most recipients open the app to find it already taken — which teaches
   people to ignore the notifications. A sequential hold is slower and much better.

5. **Deep-link** the notification straight into the booking flow at that exact slot, so
   claiming it is one tap.
6. **Deliver on both channels:** push (FCM + APNs — reliable now the app is native) and a
   WhatsApp Business API template message, in Arabic and English.
7. **Be considerate:** respect quiet hours, allow opt-out, never send for a slot that has
   already passed, and cap how often one person is pinged.
8. **Record** `notified_at`, `claimed_at`, `expired_at` — you'll need them to tune the hold
   window and to see whether the feature actually works.

---

## Part B — From prototype to published app

Ordered by dependency. Phase 2 has the longest lead time and should start on day one, in
parallel with the engineering.

### Phase 0 — Foundations
Nothing else can be real until data persists.
- Backend and database.
- Data model: users, salons, staff, services, working hours, bookings, waitlist, reviews, media.
- ~~**Phone-OTP authentication**~~ — **built**, as passcode sign-in with the roles and
  row-level security already in place. It runs on e-mail codes today; the SMS channel that is
  the Saudi norm is written and waits only on an SMS provider being paid for
  (`VITE_AUTH_PHONE_OTP`). See `CLAUDE.md` §6.

Recommended: **Supabase** (Postgres, auth, storage, realtime and row-level security in one
product) rather than assembling four services. The swap-in points already exist in this
codebase: the modules under `src/data/` and the actions in `src/state/appReducer.ts`.

### Phase 1 — Real business logic
- ~~Bookings that persist~~ — **built**, and since migration 0008 they are made by
  `create_booking()` rather than by the browser. One call is one transaction, the price comes from
  the salon's own `services` rows, and a chair is assigned before the insert. `authenticated` has
  no INSERT privilege on `bookings` at all now, so there is no path that skips any of it.
  Still to do here: a cancellation policy (how late is too late to cancel free of charge).
- ~~A genuine availability engine~~ — **built.** `available_slots()` (migration 0003) computes
  offered times from `working_hours`, the chosen services' length and the bookings already made,
  per staff member or across the salon's capacity for "any professional". It is `security
  definer` because row-level security rightly hides other customers' bookings from the browser.
  The salon's own `slot_step_minutes` sets the spacing. Still to do here: **buffer//turnaround
  time between appointments**, per-staff schedules beyond the `working_hours.staff_id` rows the
  function already honours, and owner-facing screens to edit any of it.
- ~~Double-booking must be prevented by a database constraint~~ — **built, and now covering "any
  professional" too.** The GiST exclusion constraint always handled named staff; it needs a
  `staff_id` to compare, which unassigned bookings never had. `create_booking()` (0008) assigns
  one before inserting — least-loaded staff member first, so the work spreads — and refuses when
  there is no chair left. Measured: four "any professional" requests against a two-chair salon
  used to write four bookings, and now write two.
- Booking lifecycle: ~~confirm, cancel, reschedule~~ built **from the customer's side**; the salon
  cannot yet move a booking through its own statuses from the portal. **No-show** and a
  **cancellation policy** (notice period, fees) still to do.
- ~~Somewhere to put the customer's name~~ — **built.** `profiles.full_name` had existed since the
  first migration with nothing ever writing to it, so every account was blank and the vendor
  calendar had only booking references to show. The profile screen's "Personal details" row and a
  one-off prompt after a booking both write it. It stays **optional**: the salon sees the reference
  otherwise, which is the honest fallback rather than a degraded one. Still to do: a fuller "your
  details" screen — `profiles.phone` is never set by the app.
- ~~Salon self-registration~~ — **built.** The onboarding screen was a mockup: fixed placeholder
  text and a button that only navigated, so no salon could ever exist and the entire vendor side
  was unreachable. It now creates the salon owned by the signed-in user, unverified and
  unpublished, with a default week of opening hours so the booking screen works from minute one.
  Approval is still a human step, and deliberately so — but since 0021 it happens in the app
  rather than the Supabase dashboard (see below). Still to do is telling an owner they went
  live, which wants the outbox 0010 already has.
- ~~Per-owner vendor data~~ — **built, apart from the waitlist.** `src/data/owner.ts` resolves the
  salon the signed-in user owns; the opening-hours and booking-interval editor writes
  `working_hours` and `salons.slot_step_minutes`; the services and team lists are the owner's own;
  and migration 0005's `salon_day()`, `salon_stats()` and `salon_reviews()` now supply the
  dashboard figures, the day calendar and the reviews list. The **waitlist** is the last sample
  section and still says so on screen — it cannot become real until the customer side writes
  `waitlist_entries`, which nothing does yet.

  `bookings_select` did already let an owner read their salon's bookings, so the appointments
  needed no new privilege — but `profiles_select_own` hides every profile but the viewer's own, so
  the browser could fetch the bookings and still not know whose they were. That is what 0005 is
  for, and it is deliberately narrow: the customer's display name and nothing else. No e-mail, no
  phone number.

  Two figures are stated carefully rather than flattered. "Booked today" is what customers agreed
  to, **not takings** — `paid_at` is still always null. Occupancy is null on a day the salon is
  closed, and capped at 100% because unassigned bookings can oversell a day (see the
  double-booking item above).

  ~~The calendar is read-only~~ — **built.** Tapping an appointment offers confirm, start,
  complete, no-show, cancel and reassign, and only the moves that are legal from where it stands.
  What is legal is decided in the database by 0006's status trigger rather than duplicated in the
  browser. Replying to a review is built too, through `reply_to_review()` (0007) — it had to be a
  function, because 0006 left `reviews` with no UPDATE privilege at all.

  Still to do here: the "+ Add" pill, which needs a customer account for a walk-in to belong to,
  and the dashboard, which covers today only — no week, no month, no trend beyond yesterday.
- ~~The waitlist~~ — **built (migration 0009), and it is the last simulated section gone.** Joining
  is stored; a cancellation offers the freed seat to whoever waited longest and holds it for 15
  minutes; a lapsed hold passes down the queue; once everybody has had a turn the slot opens to all
  of them; claiming books it through the same priced path as any other appointment. The salon can
  re-offer a lapsed slot, and extend a hold when nobody is queued behind.

  **What is missing is step 6 of backlog item 3 below — the delivery.** Everything else in that
  item is now real. Without push or WhatsApp a customer only finds out by opening the app, so most
  15-minute holds lapse unseen, and nothing advances on a timer: lapsed holds are swept whenever
  somebody reads the waitlist. The design does not change when notifications arrive; people just
  find out in time.
- ~~Vendor CRUD for services and team (backlog item 1)~~ — **built.** An owner adds, edits, hides
  and removes their own services and staff. Removing archives rather than deletes, because
  bookings reference the row and a past booking must keep meaning what it meant. What was still
  unbuilt then — photo upload — is built now, on both sides.
- ~~Business profile editing~~ — **built,** and it turned up a hole worth recording: `salons_update_own`
  plus 0002's blanket column grant let an owner set `is_verified` and `is_published` on their own
  salon, walking into the customer catalogue with nobody having checked their CR. Migration 0004
  revokes those two columns from `authenticated`; approval stays a human act in the dashboard.

### Phase 2 — Payments (start the paperwork now)
- A **legal entity with a commercial registration (CR) and a business bank account** is a
  prerequisite — no gateway will onboard you without one. This queue is measured in weeks.
- Gateway for **mada**, Apple Pay and cards: Moyasar, Tap, HyperPay, PayTabs or
  Checkout.com. **Tabby and Tamara require their own separate merchant onboarding.**
- Payouts to salons, the commission model, and refunds.

**The revenue model is decided: a percentage of each booking, not a subscription.**
(Owner's decision, September 2026.) That choice is not only commercial — it decides how
much regulation Saloni takes on, because there are two structurally different ways to
collect a percentage and they are not equally heavy:

- **A — the salon is the merchant; Saloni invoices the commission afterwards.** The
  customer pays the salon, and Saloni bills each salon for its share of what completed.
  Saloni never holds anybody else's money, so it is selling software to businesses and
  nothing more. The booking rows are already the evidence: `booking_items` snapshots what
  was charged and `status = 'completed'` says it happened, so the amount owed is a query,
  not a claim. The costs are collection (invoices have to be chased) and that **deposits
  stay impossible**, because nothing is held — the per-account booking cap in 0015/0017 is
  the interim answer to no-shows and stays the interim answer.
- **B — money flows through Saloni and is split.** The customer pays Saloni, which keeps
  its percentage and pays the rest out. Holding other people's money is the regulated part
  in Saudi Arabia; the practical route is a gateway whose own licence covers it, splitting
  and settling to each salon as a sub-merchant, rather than Saloni becoming licensed. Every
  salon then needs its own CR, bank account and KYC **before it can take one booking**,
  which is a hard funnel for a marketplace that has no salons yet. It is also the only way
  deposits ever work.

**Built so far (0018, and the vendor Earnings screen):** the rate per salon, the snapshot
per booking, and `commission_statement()` — everything that is identical under A and B.
The salon sees what it owes this month and last from the same rows the invoice will be
built from, so the first bill is never the first time it sees the figure. What is *not*
built is either model's second half: no invoice is generated or sent under A, and no money
moves under B. Nothing is collected, and `paid_at` is still never set.

**A first, B when the volume justifies it,** is the recommendation — but confirm the
current SAMA position and what each gateway actually supports before committing, because
this is the one decision that is expensive to reverse. Ask each gateway directly whether
it supports split settlement to sub-merchants in KSA; support varies and changes.

**Whichever lands, the privacy policy and terms change with it.** They currently say, in
both languages and truthfully, that nothing is paid through Saloni, that no card details
are ever collected, and that the customer pays the salon directly. Under A the first and
third become false; under B all three need rewriting and a payment processor joins the
list of third parties. That is not a tidy-up afterwards — it is part of the payments
change, by the rule in CLAUDE.md §10.

Two things worth knowing early:
- **Apple does not require In-App Purchase for real-world services.** Salon appointments
  are a physical service, so you can take payment through mada/Apple Pay directly and keep
  the 30% that digital goods would cost you.
- **VAT invoicing falls under ZATCA e-invoicing.** That's a build item with real
  requirements, not a PDF you generate at the end. Confirm the current scope with an
  accountant.

### Phase 3 — Notifications
Backlog item 3, built but never fired. Web Push carries it: offers queue, devices
register, the worker composes and sends. What remains is a VAPID key pair, the worker
deployed and scheduled, and the first real send watched. FCM and APNs are a Phase 5
addition rather than a rewrite — a native device registers in `push_subscriptions`
through the same function, and only the worker's last hop differs. A WhatsApp provider
(Unifonic, Twilio, 360dialog) is now optional rather than the plan.

### Phase 3.5 — The security audit, and what it left open (now nothing)
- ~~Column-level write privileges~~ — **built (migration 0006).** Row policies gate rows; only
  grants can gate columns, and 0002's blanket grant meant every "edit your own X" policy allowed
  editing *every field* of X. An audit found three live holes: a customer could promote themselves
  to `admin` and read the whole database, a salon could rewrite reviews about itself, and either
  side of a booking could rewrite its price or mark it paid. All closed, each with an assertion
  that fails when its protection is removed.
- ~~The browser states the booking price at creation time~~ — **closed by 0008.** INSERT on
  `bookings` and `booking_items` is revoked from `authenticated` entirely, and `create_booking()`
  prices from the salon's own rows. The payments work no longer inherits a hole.
- Still to do: rate limiting on booking creation, and a decision on open signup — anyone can create
  an account today, which is fine for a demo and worth revisiting before launch.

### Phase 4 — Compliance and trust
- **PDPL** (Saudi Personal Data Protection Law, SDAIA): privacy policy, consent, retention
  periods, deletion rights, and a decision on data residency.
- Terms of service and a vendor agreement.
- **Verify vendors** — check the CR — before a salon can take real bookings.
- Moderation for photos and reviews.
- ~~Closing a salon~~ — **built (0019).** An owner closes it from Business details: the queue is
  cleared, everything still to come is cancelled, services and team are archived, it leaves the
  catalogue and its `owner_id` goes null. That releases the account, so `delete_my_account()`
  works for a former owner with no change to it at all. The salon and its records stay, because
  the appointments are other people's and so are the reviews.
- **Handing a salon to a different owner is still not built**, and deliberately. A transfer needs
  the other party's consent: looking an account up by e-mail would make the app an enumeration
  oracle, and transferring without acceptance would let anybody drop a business and its
  obligations on somebody who never agreed. It wants an invitation somebody accepts — a feature,
  not a column. Closing is the half that unblocks the store requirement, so it shipped first.
- Deposits, which are the real answer to somebody booking a salon's whole day and not arriving.
  Migration 0015 caps bookings per account in the meantime.

### Phase 5 — Ship the apps
- ~~Wrap this same React codebase with **Capacitor**~~ — **Android done, iOS not.** No rewrite:
  the existing screens ship as-is. `android/` is generated and committed, the hardware back
  button is handled, safe areas are in, and `docs/android-app.md` is the click-by-click for
  installing Android Studio and running it on a real phone. **None of it has run on a handset** —
  no Android SDK and no device here — so the first real run is the test. **iOS needs a Mac**:
  Xcode does not exist for Windows or Linux, and `npx cap add ios` is the whole of the work
  once there is one.
- **Native push is built and switched on** (December 2026); not yet seen on a phone. The app registers a Firebase Cloud Messaging token
  through the same `register_push_device()` (0032 holds its shape) and the worker sends through
  FCM, which passes iPhone messages on to Apple — one sender for both phones. To turn it on:
  the service-account secret, the worker redeploy and the flag, in `supabase/README.md`. Then
  the first test on a real Android phone. iPhone still needs the APNs key uploaded to Firebase
  and the iOS app added there, which waits on a Mac or a cloud build.
- **Publishing costs you instant deploys.** The web files are bundled inside the app, so a
  change reaches people after a release and a review rather than in forty seconds. Worth
  delaying the first submission until the app stops changing daily.
- **Apple Developer Program** — an organisation account needs a **D-U-N-S number**, which
  takes time to obtain — and **Google Play Console**.
- Bilingual store listings and screenshots, Apple privacy labels, Google data-safety form.
- TestFlight and Play internal testing before review.
- Error monitoring (Sentry) and analytics **before** launch, not after.

### Phase 6 — Operations
Custom domain, a staging environment separate from production, automated tests in CI,
database backups, and someone reachable when a salon's Saturday morning breaks.

---

## What is left before the App Store and Google Play

~~Stand up the backend.~~ **Done** — auth, the data model, bookings, availability, the
waitlist, push, photographs, walk-ins, account deletion and the vendor portal are all real
and all against Supabase. What follows is what stands between that and a published app.

### Blocks a release outright

1. **Payments.** Nothing is built. `payment_method` records a choice and `paid_at` is never
   set. This was optional while the plan was a subscription; it is not optional now that the
   revenue model is a percentage of each booking (Phase 2 above). Decide model A or B first,
   because the gateway onboarding differs.
2. **The Capacitor wrap.** Not started — no `capacitor.config.*`, no `android/`, no `ios/`.
   The screens ship as-is, but the wrap itself, native push (APNs and FCM), deep links and
   two signed builds are real work.
3. **Store accounts.** Apple Developer Program — an organisation account needs a **D-U-N-S
   number**, which is itself a queue — and Google Play Console. Start both alongside the CR.
4. **Handing a salon over, or closing one.** Today `delete_my_account()` refuses any account
   that owns a salon (`SL007`). Both stores require account deletion from inside the app, so
   **a reviewer who registers a salon and then tries to delete the account hits a refusal.**
   This is the likeliest avoidable rejection on the list.
5. **Your own SMTP.** Supabase's built-in mail is capped at 30 messages an hour for the whole
   project, and every sign-in sends one. That is 30 sign-ins an hour, project-wide.

6a. **The commercial registration's activities do not cover the app.** Every activity on
    CR 7055444090 (مؤسسة أويلجي) is automotive — repair, washing, parts, tyres, oils. Payment
    gateways check the activity against what is sold, and the stores may too. Add an activity
    covering an online platform / app (Ministry of Commerce e-services; the exact ISIC code is
    for the accountant or the ministry, not guessed here) before approaching a gateway. Also on
    the CR: the phone reads `0100000000`, and the website field is empty. The legal form is a
    sole establishment (مؤسسة فردية), which Apple may only accept as an individual enrollment.

### Needed for review, not for the code to work

6. ~~**A demo account for Apple.**~~ **Built** — the `review-sign-in` Edge Function lets one
   account sign in with a fixed code, because a reviewer cannot read the e-mail a passcode
   goes to. `supabase/README.md` "Signing in app-store reviewers" has the setup, the demo
   salon to give it, and the text for the review notes. **Confirmed working against real
   Supabase by the owner.**
7. **Privacy labels and the data-safety form.** Apple's and Google's questionnaires must match
   what is actually collected. The privacy page written for `?legal` is the source material —
   it was drafted from the schema, so the answers are already enumerated.
8. **Minimum functionality (Apple 4.2).** A wrapped web app gets scrutiny. Native push, deep
   links, and the camera path for salon photographs are what make the case that this is an app
   rather than a bookmark. Worth doing deliberately rather than hoping.
9. ~~**Bilingual store listings and screenshots**~~ **Drafted** in `docs/store-listing/`:
   text for both stores in both languages (lengths checked by a script), the privacy-form
   answers worked out from the schema, and 28 screenshots from the real app. Making them
   found five things wrong with the app itself, all fixed: a fake "9:41" clock on Explore,
   two English designer captions ("SALON INTERIOR", "SALON GALLERY") shown in Arabic too,
   a placeholder dot for the Services tab icon, a service line whose Arabic order scrambled,
   and a privacy policy that said the app never reads location when salon registration does.

### Will bite shortly after launch

10. **Error monitoring and analytics** (Sentry or equivalent) — before launch, not after.
    Nothing today reports a crash on somebody's phone.
11. **Phone sign-in.** `VITE_AUTH_PHONE_OTP` is still false and no SMS provider is configured.
    A six-digit code to a mobile is the Saudi norm; e-mail is the unusual choice here.
12. ~~**The tests do not run in CI.**~~ **They do** — `.github/workflows/tests.yml` runs
    lint, the build, the Node suites, every database assertion on Postgres 16 and every
    browser check, on each pull request and before each deploy. A failing merge no longer
    reaches the site.
13. **No staging.** Production is GitHub Pages built from the default branch, so every merge
    is a deploy. There is one database and it is the live one.
14. **Moderation.** Nothing reviews an uploaded photograph or a review before it is public.
15. ~~**Verification is a dashboard chore.**~~ **Built (0021).** Saloni's own back office is
    in the app: the register of every salon awaiting-first, the commercial registration number
    to check, and approve / publish / turn down / close / set the commission rate, each an
    `is_admin()`-guarded function because an administrator signs in as `authenticated` like
    everybody else. A refusal now carries a reason the owner reads, and correcting their
    registration number re-queues them by trigger. **What is still missing is the
    notification** — an owner learns they were approved or turned down by opening the app.
    Also missing: any record of who changed a salon's commission rate, and an audit log beyond
    each salon's latest state. Administrators are still made by hand in the dashboard, on
    purpose.

### Polish, and honest to defer

`salon_media.alt_ar` beside `alt_text`; reordering the gallery by dragging; moving a walk-in
(today it must be cancelled and rewritten); the dashboard showing more than today; a custom
domain; database backups checked rather than assumed.
