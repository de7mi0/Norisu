// Prints the fingerprint the app recognises the review account by.
//
//   node scripts/review-email-fingerprint.mjs review@your-domain
//
// Put the output in .env as VITE_REVIEW_EMAIL_SHA256. Everything in .env is
// public — committed and inlined into the site — so the address itself never
// goes there: this is SHA-256 of the address, trimmed and lower-cased, exactly
// as src/lib/auth.ts computes it from what is typed.
import { createHash } from 'node:crypto';

const email = (process.argv[2] ?? '').trim().toLowerCase();
if (!email.includes('@')) {
  console.error('Usage: node scripts/review-email-fingerprint.mjs <review e-mail address>');
  process.exit(1);
}
console.log(createHash('sha256').update(email).digest('hex'));
