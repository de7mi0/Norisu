# Browser checks

912 checks that drive the built app in real Chromium, in **both languages**, against a
fake Supabase. They exist because `CLAUDE.md` §12 says UI changes are driven in a
browser before being called done — and because several real bugs in this project were
found here rather than by reading the code: an action bar that scrolled over the slot
grid, a sheet with two buttons that both said Close, and a booking reference that
scrambled inside Arabic text.

| File | Covers |
| --- | --- |
| `01-catalogue-and-portal.mjs` | Sign-in, the vendor dashboard and calendar, reviews, the name sheet, and the sample-data fallback |
| `02-appointments.mjs` | The owner acting on an appointment, reassigning, and replying to a review |
| `03-booking.mjs` | Booking through `create_booking()` — including that the browser sends no price |
| `04-waitlist.mjs` | Joining from a taken slot, the offer banner, claiming, and the salon's queue |
| `05-push.mjs` | Installability, the service worker, registering a device, and claiming a seat from a notification's link |
| `06-block-time.mjs` | The owner taking a period off sale, and putting it back |
| `07-photos.mjs` | Uploading a salon photograph, that its GPS coordinates do not go with it, and the customer's side showing it |
| `08-walkin.mjs` | The salon writing its own booking — that it sends no price, says why a refusal happened, and shows a walk-in as one |
| `09-delete-account.mjs` | Deleting an account: that a reviewer can find it, that it cannot happen by accident, and that a salon owner is told why not |
| `10-legal.mjs` | The privacy policy and terms: that `?legal` opens them cold with no account, and that they say the things it would be wrong to leave out |
| `11-commission.mjs` | What a salon owes Saloni: whole-month windows, and that a failed lookup never reads as "you owe nothing" |
| `12-close-salon.mjs` | Closing a salon: that an owner can find it, that it cannot happen by accident, and that the deletion refusal now points somewhere real |
| `13-closed-portal.mjs` | What the portal says to somebody who closed their salon and came back — written against a real report, not a review |
| `14-admin.mjs` | Saloni's own back office: that it is offered to nobody but an administrator, that a refusal cannot be sent without a reason, and that the owner reads that reason back |
| `16-testing-feedback.mjs` | The owner's own testing list: typing staying in the field typed, visible field names, "See all", choosing a city, category and city lists on registration, Google Maps links, the two causes of "every time taken", and writing a review |
| `17-assistant.mjs` | The Saloni Assistant and the people behind it: answers in both languages (Arabic typed with or without hamza), saying "not sure" rather than guessing, never claiming to have passed anything on, and handing over to a **real** conversation — the customer's question travels with them, unsent, and the browser never names the side it speaks for. Then the salon owner's and the administrator's inboxes |
| `18-vendor-account.mjs` | Signing in and out from the salon owner's side: which account the portal belongs to, signing out from More, and a way in from the registration form for an owner whose salon already exists |
| `19-no-invented-facts.mjs` | Screens that stated things nobody had checked: "Open now · until 11:00 PM" and "Private rooms" on every salon, "Near you" with no location, "5 photos", "4.9 ★" and "Verified" to every owner, and notifications "On" whatever the phone allowed. All 8 fail against the build before the fix |
| `20-checkout-and-access.mjs` | Checkout says "Confirm booking" and "pay at the salon" with no invented saved cards or instalments; an owner describes a photograph in both languages; a focused text field shows its outline |
| `21-saved-and-share.mjs` | The ♡ saves to the account and survives a reload, Profile lists the saved salons, and Share hands over a link that opens that salon |
| `22-back-to-start.mjs` | "Back to start" on the customer and salon sides opens the opening screen, not the other side |
| `23-security-policy.mjs` | The site's Content-Security-Policy: browsing both sides meets no violation, a Supabase photograph still loads, and an injected script, a foreign script, sending data elsewhere and code built from a string are each refused. 16 of 20 fail against the same build with the policy removed |
| `24-owner-finds-salon.mjs` | How the portal finds the owner's salon after 0030 hid `owner_id`: through `my_salon_id()`, still through the old filter before the migration is applied, and nothing invented for an account that owns none. The app before this change fails 8 of 14 |
| `25-review-sign-in.mjs` | The app-store reviewers' sign-in: the review address is sent no e-mail, its code goes to the `review-sign-in` function and the session it returns is kept, a wrong code and a locked hour read like any other, and every other address still signs in through Supabase. Needs a build whose review account is `review@example.test` (`VITE_REVIEW_EMAIL_SHA256`); `run-browser-tests.sh` makes one. The app before it fails 14 of 22 |
| `26-safe-area.mjs` | The phone app's status bar and navigation bar: with insets faked through DevTools (`Emulation.setSafeAreaInsetsOverride`) so `env(safe-area-inset-*)` takes real values, the top controls move down and the tab bar up by exactly the inset, the strip under the clock matches the screen, and with no insets nothing moves. The code before it fails 8 of 15 |
| `27-other-stylist.mjs` | A time the chosen stylist is busy but a colleague is free: shown as "other stylist" rather than as a waiting list, tapping it books "any professional", and the salon page's total includes VAT. The code before it showed the waiting list |
| `28-owner-alerts.mjs` | The salon owner's **New booking alerts** row on More: present for an owner, says whether this device allows notifications, and tapping it registers the device — or, when blocked, says how to allow them and registers nothing |
| `29-after-phone-test.mjs` | What the owner found on a phone: an owner with a salon lands on the dashboard and its **Salon settings** button, a signed-in device skips the chooser until signing out, a booking made meanwhile appears when the app comes back to the front, an auto-completed visit offers a no-show, prices include VAT (SAR 150 → 172.50), and the score follows the reviews. Every other check calls `forgetSideOnEveryPage()` (offline.mjs) so it still starts on the chooser |
| `15-search.mjs` | Finding a salon by name on Explore, the Arabic folding that decides whether the field feels like it works, and that a district or a tag is **not** matched |

`11-commission.mjs` has three checks worth more than the rest, and none of them is about
data arriving: that a failed query says so instead of showing a zero, that walk-ins are
stated as never charged, and that the screen says nothing is collected through the app.
Each is a thing a salon would otherwise assume the other way, and getting any of them
wrong costs somebody real money exactly once.

`10-legal.mjs` is the odd one out: most of these drive a feature, and it mostly checks
*words* — that the policy says no card details are collected, that a salon sees a display
name and nothing else, and what deleting an account does and does not remove. Those are
the three places a policy copied off a template would quietly contradict what migration
0016 and the 0005 functions actually do, and the page is worse than useless if it does.

`13-closed-portal.mjs` is the second file here written against a real report rather than a
review. The owner closed a salon, came back, and the portal showed a salon again — the
sample one, under "this account doesn't own one yet". 0019 had severed every link on
purpose, so the app genuinely could not tell that case from an account that never had one.
The checks are mostly about the sentence, because the sentence was the bug.

`14-admin.mjs` has two checks worth more than the rest, and neither is about data
arriving: that a customer **and a salon owner** are never offered the back office and
the register is not even queried for them, and that a refusal cannot be sent with
nothing written in it. The first is a courtesy rather than a boundary — every function
behind that screen checks `is_admin()` itself — but a door somebody cannot walk through
should not be drawn. The second is the whole reason denial moved out of the Supabase
dashboard: a refusal the owner cannot read is the old silence with more machinery
behind it.

One check in it was wrong before it was right, and the correction is worth keeping.
"…is not also told it is merely awaiting review" looked for the string `awaiting
review`, which the app never renders — the banner says "Waiting on us". It therefore
passed whatever the screen did. It was caught by running the file against the code
before the change and noticing it passed there too. §12: a check that cannot fail is
worse than none.

`15-search.mjs` is the one file here that is the *whole* evidence rather than half of it.
Searching filters the catalogue already in memory, so there is no grant or policy behind
it for the database assertions to prove — if these checks are wrong, nothing else catches
it. Most of them are Arabic, because that is where a search box quietly fails: `ورده` must
find `وردة`, `مِيزُون` must find `ميزون`, and `نوأر` must find `نوار`. Each pair looks
identical to somebody reading the screen and differs by a byte, so a raw `includes()`
returns nothing and the field looks broken rather than empty.

Two of its checks were wrong first time and both are worth recording. One asserted the Arabic
headline read `احجزي الجمال،`, which the app has never said — the string is `احجز الجمال`. It
failed loudly rather than passing vacuously, which is the good version of being wrong.

The other is the reason the placeholder is now asserted verbatim. The field shipped saying
"Search by name, area or service" while services were never searchable, and nothing here
caught it: every check drove the field and read the results, and none of them read the label
the field shows. A promise in the interface is as testable as behaviour, and was not tested.

`05-push.mjs` carries the other regression check written against a fault
found in production rather than in review: a browser holding notification permission with
no subscription ever saved, which left six waitlist offers producing nothing and no error
anywhere. It was confirmed to fail against the code that had the bug before being trusted.

## Running them

**The simple way:** `./scripts/run-browser-tests.sh` builds the app twice (once
with the test review account set, for check 25), serves both, runs every file and
exits non-zero if any failed. `./scripts/run-browser-tests.sh 2 4` runs the
second quarter only — GitHub runs the four quarters at once on every pull
request and before every deploy (`.github/workflows/tests.yml`). The steps
below are what it does, for running one file by hand.

Playwright is **not** a dependency — it is installed ad hoc, because CI does not run
these and adding it would put a browser download in every `npm install`:

```bash
npm install --no-save playwright
npm run build
npx vite preview --port 4173 &
BASE=http://localhost:4173/ node scripts/browser-tests/01-catalogue-and-portal.mjs
```

`05-push.mjs` is the exception: everything it covers is switched off without a VAPID
key, so it needs a build made with one. Any base64url string will do — nothing is
actually sent.

```bash
VITE_VAPID_PUBLIC_KEY=BEl62iUYgUivxIkv69yViEuiBIa-Ib9-SkvMeAtA3LFgDzkrxZJjSgSnfckjBJuBkr3qBUYIHBQFLXYp5Nksh8U npm run build
BASE=http://localhost:4173/ node scripts/browser-tests/05-push.mjs
```

Chromium always supports push, so the two cases that matter most on a customer's phone
— a refused permission, and an iPhone in an ordinary tab rather than on the home screen
— are reached by stubbing `Notification.permission` and `PushManager`. What is **not**
stubbed is the service worker registration and the manifest: those are the real thing,
because they are what makes the app installable at all.

Each file exits non-zero on the first failure and prints one line per check.

## How they fake Supabase

The sandbox these were written in cannot reach `supabase.co`, so every script
`page.route()`s the Supabase endpoints and answers them itself, and seeds a stub session
into `localStorage` so the app believes somebody is signed in.

**That is also their limit, and it matters.** A stub answers whatever it is told to, so
these prove the app *sends the right thing and renders the answer correctly* — they can
say nothing about whether a grant or a policy would really allow it. The database
assertions in `supabase/tests/` are the evidence for that half, and there are 136 of them.

`07-photos.mjs` is the exception to that limit, and worth knowing about: it builds a real
JPEG carrying a fake EXIF GPS tag, feeds it through the actual file picker, and reads the
bytes leaving the browser. Nothing is stubbed between the file and the wire, so it is a
genuine proof that the coordinates are gone rather than a check that we called something
named `stripExif`.

## Supabase is always unreachable here

Every check launches Chromium with `OFFLINE_ARGS` from `offline.mjs`, which makes
`*.supabase.co` unresolvable. A check either stubs Supabase with `page.route()`
(answered before any DNS lookup, so unaffected) or gets the bundled sample data.
Without it, a check that relied on "no backend" passed in the sandbox — whose
proxy blocks supabase.co — and failed on GitHub, where the live project answered
with real salons. New checks must import it too.
