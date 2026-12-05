# Store listing — everything to paste into App Store Connect and Play Console

| File | What it is |
|---|---|
| [`listing-text.md`](listing-text.md) | Name, subtitle, short and full descriptions, promotional text and keywords, English and Arabic, for both stores. Every field is counted against its limit by `node scripts/check-store-text.mjs`. |
| [`privacy-answers.md`](privacy-answers.md) | Apple *App Privacy* and Google *Data safety* answers, the content-rating questionnaires, export compliance, and the reviewer sign-in notes. |
| `screenshots/apple/{en,ar}/` | 7 screens each, **1290 × 2796** — App Store Connect's 6.7"/6.9" iPhone slot. Apple scales them for smaller iPhones. |
| `screenshots/google/{en,ar}/` | The same 7 screens, **1080 × 1920** — Play's phone screenshots. |

The seven screens, in the order to upload them: Explore · a salon's page ·
choosing a time · review & confirm · my bookings · the owner's dashboard ·
the owner's calendar. Upload the `en` set to the English listing and the
`ar` set to the Arabic one.

## Regenerating the screenshots

They are taken from the real app by `scripts/store-screenshots.mjs`, with
Supabase answered by the four demo salons from `supabase/seed.sql`:

```bash
npm run build
npx vite preview --port 4173 &
BASE=http://localhost:4173/ node scripts/store-screenshots.mjs
```

**Re-run before submitting** if any of those screens has changed. A screenshot
that does not match the app is a rejection under App Store guideline 2.3.3.

## Worth knowing before you submit

- **The salons have no photographs**, so the pictures are the app's own
  patterned placeholder tiles. They are honest — it is exactly what a salon
  without photos looks like — but listings convert better with real ones.
  Once a real salon has uploaded photos (with its permission), point the
  script at a salon with photographs, or ask the developer to.
- **Everything is a sample salon.** Maison Noir, The Barber Atelier, Rose & Oud
  and Kingdom Cuts are the project's demo content, not real businesses. That
  is normal for store screenshots; just do not describe them as real salons.
- **No notification is promised anywhere.** Native push is not built yet; the
  lines to add back once it is are at the bottom of `listing-text.md`.
- **Links point at github.io** until you buy a domain. Change them in both
  consoles (and in `listing-text.md`) on the day you switch.
