# Privacy and review answers — Saloni (صالوني)

Answers for Apple's **App Privacy** and Google's **Data safety** forms, the
content-rating questionnaires, and the reviewer sign-in. Worked out from what
the database actually stores (`supabase/migrations/`) and what the privacy
policy at `?legal` already says — the two must agree, and a mismatch between
the form and the app is grounds for removal.

**When to revisit:** any time the app starts collecting something new. Adding
crash reporting (Sentry or similar) adds *Diagnostics* to both forms; payments
add *Financial info*; native push adds a device token (still not "tracking").

---

## What the app keeps, and why

| Data | Whose | Required? | Why it exists |
|---|---|---|---|
| E-mail address | every account | Yes — it is how you sign in | Sign-in codes; the account itself |
| Name | customer, optional | No | Shown to the salon on a booking instead of the reference |
| Phone number | only if phone sign-in is switched on; and a number a salon types for its own walk-in | No | Sign-in by SMS; the salon calling its walk-in |
| Account ID | every account | Yes | Links bookings, reviews and messages to the account |
| Bookings (services, prices, times) | customer | Yes, to book | The appointment itself; the salon's record |
| Reviews | customer, optional | No | Shown on the salon's page as "Nora A." |
| Messages | customer ↔ salon, customer ↔ Saloni | No | Conversations the user starts |
| Photographs | salon owners | No | The salon's gallery; GPS is removed before upload |
| Precise location | salon owners who tap "Use my current location" | No | The salon's position on a map |
| Saved salons, waitlist places, language | customer | No | The features themselves |
| Push device address | browsers that allowed notifications | No | Delivering a freed-seat notification |

**Not collected:** card or bank details, the customer's location, contacts,
browsing or search history (search runs on the phone), analytics, crash logs,
advertising IDs. **No tracking, no ads, no data sold or shared for marketing.**

---

## Apple — App Store Connect → App Privacy

**Do you or your third-party partners collect data from this app?** Yes.

**Data Used to Track You:** none. (Answer "No" to tracking for every type.)

**Data Linked to You** — for each type below: *Linked to the user's identity:*
Yes · *Used for tracking:* No · Purpose as listed.

| Apple category | Data type | Purpose |
|---|---|---|
| Contact Info | Email Address | App Functionality |
| Contact Info | Name | App Functionality |
| Contact Info | Phone Number | App Functionality |
| Location | Precise Location | App Functionality *(salon owners only, when they choose)* |
| User Content | Photos or Videos | App Functionality |
| User Content | Customer Support | App Functionality |
| User Content | Other User Content *(reviews, messages)* | App Functionality |
| Identifiers | User ID | App Functionality |
| Purchases | Purchase History *(bookings and their prices)* | App Functionality |

Leave every other category unticked.

**Privacy Policy URL:** https://de7mi0.github.io/Norisu/?legal

**Export compliance (encryption):** the app uses only standard HTTPS through
the operating system → answer that it uses encryption **exempt** from export
documentation. (Recorded in the iOS project as
`ITSAppUsesNonExemptEncryption = NO` when that project is created.)

---

## Google — Play Console → App content → Data safety

**Does your app collect or share any of the required user data types?** Yes.
**Is all of the user data collected by your app encrypted in transit?** Yes.
**Do you provide a way for users to request that their data is deleted?** Yes —
in the app (Profile → Delete my account) and at
https://de7mi0.github.io/Norisu/?legal=delete

**Shared with third parties:** No for every type. Supabase (database), the
e-mail sender and Google's push service process data *for* Saloni, which Google
counts as service providers, not sharing; and a booking reaching the salon the
customer chose is a transfer the user asked for.

**Collected** — for each: *Ephemeral:* No · *Required* or *Optional* as shown ·
Purposes as shown.

| Google category → type | Required? | Purposes |
|---|---|---|
| Personal info → Email address | Required | App functionality, Account management |
| Personal info → Name | Optional | App functionality |
| Personal info → Phone number | Optional | App functionality, Account management |
| Personal info → User IDs | Required | App functionality, Account management |
| Location → Precise location | Optional | App functionality |
| Financial info → Purchase history | Optional *(only once you book)* | App functionality |
| Messages → Other in-app messages | Optional | App functionality |
| Photos and videos → Photos | Optional | App functionality |
| App activity → Other user-generated content *(reviews)* | Optional | App functionality |

Everything else: not collected.

---

## Content rating

### Google (IARC questionnaire)
- Category: **Utility, Productivity, Communication or Other**
- Violence, fear, sexual content, profanity, drugs, alcohol, tobacco, gambling,
  crude humour: **No** to all.
- **Do users interact or exchange content?** **Yes** — messages between
  customers and salons, and public reviews.
- **Does the app share the user's current location with other users?** **No.**
  (A salon's position is the business's address, not a user's location.)
- **Digital purchases:** **No.**

**Target audience:** **18 and over** only — the terms of use require 18+.
**Contains ads:** No. **App access:** see "Reviewer sign-in" below.

### Apple (age rating questionnaire)
Answer **None** to every content descriptor, and **Yes** to user-generated
content / messaging. The terms require users to be 18+, so choose the 18+
rating if Apple offers it as an option, so the two agree.

---

## Reviewer sign-in

Both stores need a way in. Give them the review account set up in
`supabase/README.md` ("Signing in app-store reviewers").

- **Apple:** App Store Connect → the version → *App Review Information* →
  *Sign-in required* → user name = the review address, password = the
  six-digit code, and paste the notes below.
- **Google:** Play Console → *App content* → *App access* → *All or some
  functionality is restricted* → add instructions with the same details.

Notes to paste (fill in the two blanks):

> Saloni signs in with a one-time code. For review, use:
> Profile → Sign in → e-mail `<review address>` → Send code → enter `<code>`.
> No e-mail is sent to this account; the code above always works for it.
> To see the salon owner's side, choose "I own a salon" on the first screen
> while signed in. *Saloni Demo Salon (test)* is a test salon you may book.
> Payment is not taken in the app: customers pay the salon at their visit.
