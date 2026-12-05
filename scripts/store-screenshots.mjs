// Store screenshots, both languages, at the sizes each store takes.
//
//   npm run build && npx vite preview --port 4173 &
//   BASE=http://localhost:4173/ node scripts/store-screenshots.mjs
//
// Writes docs/store-listing/screenshots/<store>/<lang>/NN-name.png:
//   apple   1290 × 2796  (430 × 932 at 3×, the 6.7"/6.9" iPhone slot)
//   google  1080 × 1920  (360 × 640 at 3×; Play refuses anything past 2:1)
//
// The app is the real build; only Supabase is answered here, with the four
// demo salons from supabase/seed.sql — the same sample content the project
// has always shown, served as if live so the "sample data" notice does not
// sit across the first screenshot. Ratings, reviews, a booking and an owner's
// day are invented to make the screens look used, the way every store
// screenshot is; none of it claims a real business.
//
// Re-run before submitting whenever a screen changes: a screenshot that no
// longer matches the app is a review rejection (App Store guideline 2.3.3).
import { chromium } from 'playwright';
import { mkdirSync } from 'node:fs';

const BROWSER = process.env.CHROMIUM || '/opt/pw-browsers/chromium';
const BASE = process.env.BASE || 'http://localhost:4173/';
const REF = 'nicdmspejrvruszlwhvm';
const OUT = new URL('../docs/store-listing/screenshots/', import.meta.url).pathname;

const SIZES = {
  apple: { width: 430, height: 932 },
  google: { width: 360, height: 640 },
};

const USER = '11111111-1111-1111-1111-111111111111';
const S = {
  maison: 'aaaaaaaa-0000-0000-0000-000000000001',
  barber: 'aaaaaaaa-0000-0000-0000-000000000002',
  rose: 'aaaaaaaa-0000-0000-0000-000000000003',
  kingdom: 'aaaaaaaa-0000-0000-0000-000000000004',
};

// ---- the seed, as rows ------------------------------------------------------

const salons = [
  { id: S.maison, slug: 'maison-noir', name_en: 'Maison Noir', name_ar: 'ميزون نوار',
    tags_en: 'Hair · Skin · Bridal', tags_ar: 'شعر · بشرة · عرائس',
    category_en: 'Ladies salon', category_ar: 'صالون سيدات',
    area_en: 'Al Olaya', area_ar: 'العليا', city: 'Riyadh', phone: '+966 11 200 4477' },
  { id: S.barber, slug: 'the-barber-atelier', name_en: 'The Barber Atelier', name_ar: 'ذا باربر',
    tags_en: 'Barber · Beard', tags_ar: 'حلاقة · لحية',
    category_en: 'Men salon', category_ar: 'صالون رجال',
    area_en: 'King Fahd Rd', area_ar: 'طريق الملك فهد', city: 'Riyadh', phone: null },
  { id: S.rose, slug: 'rose-oud', name_en: 'Rose & Oud', name_ar: 'وردة وعود',
    tags_en: 'Ladies · Skin · Nails', tags_ar: 'سيدات · بشرة · أظافر',
    category_en: 'Ladies salon', category_ar: 'صالون سيدات',
    area_en: 'Al Nakheel', area_ar: 'النخيل', city: 'Riyadh', phone: null },
  { id: S.kingdom, slug: 'kingdom-cuts', name_en: 'Kingdom Cuts', name_ar: 'كينغدم كتس',
    tags_en: 'Men · Barber · Beard', tags_ar: 'رجال · حلاقة · لحية',
    category_en: 'Men salon', category_ar: 'صالون رجال',
    area_en: 'Al Malaz', area_ar: 'الملز', city: 'Riyadh', phone: null },
].map((s) => ({ ...s, is_published: true, is_verified: true, slot_step_minutes: 30,
  waitlist_enabled: true }));

let n = 0;
const svc = (salon, en, ar, min, halalas, discount) => ({
  id: `cccccccc-0000-0000-0000-${String(++n).padStart(12, '0')}`, salon_id: salon,
  name_en: en, name_ar: ar, duration_minutes: min, price_halalas: halalas,
  discount_percent: discount, is_active: true, is_archived: false, sort_order: n,
});
const services = [
  svc(S.maison, 'Signature Haircut', 'قص شعر', 45, 15000, 20),
  svc(S.maison, 'Hair Color & Gloss', 'صبغة وتلوين', 90, 32000, 0),
  svc(S.maison, 'Luxury Facial', 'عناية فاخرة بالبشرة', 60, 26000, 15),
  svc(S.maison, 'Manicure & Nail Art', 'مانيكير', 50, 12000, 0),
  svc(S.maison, 'Bridal Makeup', 'مكياج عروس', 120, 60000, 0),
  svc(S.barber, 'Signature Haircut', 'قص شعر', 45, 8000, 15),
  svc(S.barber, 'Beard Trim', 'تهذيب لحية', 30, 5000, 0),
  svc(S.rose, 'Luxury Facial', 'عناية فاخرة بالبشرة', 60, 26000, 25),
  svc(S.rose, 'Manicure & Nail Art', 'مانيكير', 50, 12000, 0),
  svc(S.kingdom, 'Signature Haircut', 'قص شعر', 45, 8000, 0),
  svc(S.kingdom, 'Beard Trim', 'تهذيب لحية', 30, 5000, 0),
];

let m = 0;
const person = (salon, en, ar, roleEn, roleAr, initials) => ({
  id: `dddddddd-0000-0000-0000-${String(++m).padStart(12, '0')}`, salon_id: salon,
  name_en: en, name_ar: ar, role_en: roleEn, role_ar: roleAr, initials,
  is_active: true, is_archived: false, sort_order: m,
});
const staff = [
  person(S.maison, 'Layla A.', 'ليلى ع.', 'Senior Stylist', 'مصفّفة أولى', 'LA'),
  person(S.maison, 'Sara M.', 'سارة م.', 'Color & Skin Specialist', 'أخصائية صبغ وبشرة', 'SM'),
  person(S.maison, 'Huda R.', 'هدى ر.', 'Makeup Artist', 'خبيرة مكياج', 'HR'),
  person(S.barber, 'Omar K.', 'عمر ك.', 'Master Barber', 'حلّاق محترف', 'OK'),
  person(S.rose, 'Sara M.', 'سارة م.', 'Color & Skin Specialist', 'أخصائية صبغ وبشرة', 'SM'),
  person(S.kingdom, 'Faisal T.', 'فيصل ت.', 'Barber', 'حلّاق', 'FT'),
];

// 10:00–23:00, Friday from 14:00 — as seeded.
const hours = Object.values(S).flatMap((id) =>
  [0, 1, 2, 3, 4, 5, 6].map((d) => ({ salon_id: id, staff_id: null, day_of_week: d,
    opens_at: d === 5 ? '14:00:00' : '10:00:00', closes_at: '23:00:00' })));

const ratings = [
  { salon_id: S.maison, rating: 4.9, review_count: 128 },
  { salon_id: S.barber, rating: 4.8, review_count: 96 },
  { salon_id: S.rose, rating: 4.7, review_count: 64 },
  { salon_id: S.kingdom, rating: 4.6, review_count: 41 },
];

const reviews = [
  { review_id: 'r1', rating: '5.0', body: 'Layla listened to exactly what I wanted. Best cut I have had in years.',
    reply: 'Thank you, Nora — see you next month!', replied_at: new Date().toISOString(),
    created_at: new Date(Date.now() - 3 * 864e5).toISOString(), author: 'Nora A.',
    services_en: 'Signature Haircut', services_ar: 'قص شعر' },
  { review_id: 'r2', rating: '5.0', body: 'On time, spotless, and the facial was wonderful.',
    reply: '', replied_at: null, created_at: new Date(Date.now() - 9 * 864e5).toISOString(),
    author: 'Reem S.', services_en: 'Luxury Facial', services_ar: 'عناية فاخرة بالبشرة' },
];

// ---- times ------------------------------------------------------------------

/** A Riyadh wall-clock time, `days` from today, as an ISO instant. */
function riyadh(days, h, mi = 0) {
  const d = new Date();
  d.setUTCHours(0, 0, 0, 0);
  d.setUTCDate(d.getUTCDate() + days);
  return new Date(d.getTime() + ((h - 3) * 60 + mi) * 60000).toISOString();
}

function slots(day) {
  const out = [];
  for (let t = 10 * 60; t + 45 <= 23 * 60; t += 30) {
    // A realistic day: a few times already taken.
    const taken = [11 * 60, 13 * 60 + 30, 17 * 60, 19 * 60].includes(t);
    out.push({ slot_at: riyadh(day, Math.floor(t / 60), t % 60), is_free: !taken,
      staff_free: taken ? 0 : 2 });
  }
  return out;
}

const booking = {
  id: 'bk-0001', reference: 'SL-7Q4M2K9P', salon_id: S.maison, staff_id: staff[0].id,
  staff_requested: true, starts_at: riyadh(2, 18, 30), ends_at: riyadh(2, 19, 15),
  status: 'confirmed', total_halalas: 13800,
  booking_items: [{ name_en: 'Signature Haircut', name_ar: 'قص شعر', duration_minutes: 45,
    unit_price_halalas: 15000, discount_percent: 20, quantity: 1 }],
  salons: { name_en: 'Maison Noir', name_ar: 'ميزون نوار' },
  staff: { name_en: 'Layla A.', name_ar: 'ليلى ع.' }, reviews: [],
};

const day = [
  ['SL-K3P2A9', 10, 0, 45, 'Huda A.', 'Signature Haircut', 'قص شعر', 0, 'completed', 12000],
  ['SL-M8R4T2', 11, 30, 90, 'Nora S.', 'Hair Color & Gloss', 'صبغة وتلوين', 1, 'in_progress', 32000],
  ['SL-Q2W7E5', 14, 0, 60, 'Reem K.', 'Luxury Facial', 'عناية فاخرة بالبشرة', 1, 'confirmed', 22100],
  ['SL-Z9X3C1', 16, 30, 120, 'Lama F.', 'Bridal Makeup', 'مكياج عروس', 2, 'confirmed', 60000],
  ['SL-B5N6M7', 19, 0, 50, 'Dana H.', 'Manicure & Nail Art', 'مانيكير', 0, 'pending', 12000],
].map(([ref, h, mi, dur, who, en, ar, s, status, total], i) => ({
  booking_id: `b${i}`, reference: ref, starts_at: riyadh(0, h, mi),
  ends_at: new Date(new Date(riyadh(0, h, mi)).getTime() + dur * 60000).toISOString(),
  status, staff_id: staff[s].id, staff_name_en: staff[s].name_en, staff_name_ar: staff[s].name_ar,
  customer_name: who, guest_phone: null, services_en: [en], services_ar: [ar], total_halalas: total,
}));

// ---- the fake backend -------------------------------------------------------

const session = (email) => ({
  access_token: 'stub', refresh_token: 'stub', token_type: 'bearer',
  expires_in: 360000, expires_at: Math.floor(Date.now() / 1000) + 360000,
  user: { id: USER, aud: 'authenticated', role: 'authenticated', email, phone: '',
    app_metadata: {}, user_metadata: {}, created_at: '2026-01-01T00:00:00Z' },
});

const json = (route, body) => route.fulfill({ status: 200, contentType: 'application/json',
  headers: { 'access-control-allow-origin': '*' }, body: JSON.stringify(body) });

async function install(page, { owner, lang }) {
  const me = session(owner ? 'owner@example.com' : 'nora@example.com');
  await page.route(`**/${REF}.supabase.co/**`, (route) => {
    const req = route.request(); const url = decodeURIComponent(req.url());
    if (req.method() === 'OPTIONS') return route.fulfill({ status: 204, headers: {
      'access-control-allow-origin': '*', 'access-control-allow-headers': '*',
      'access-control-allow-methods': '*' } });
    if (url.includes('/auth/v1/user')) return json(route, me.user);
    if (url.includes('/auth/v1/token')) return json(route, me);

    if (url.includes('rpc/my_salon_id')) return json(route, owner ? S.maison : null);
    if (url.includes('rpc/my_salon_cr')) return json(route, '1010123456');
    if (url.includes('rpc/my_closed_salon') || url.includes('rpc/my_salon_review')) return json(route, []);
    if (url.includes('rpc/available_slots')) return json(route, slots(1));
    if (url.includes('rpc/public_reviews')) return json(route, reviews);
    if (url.includes('rpc/salon_day')) return json(route, day);
    if (url.includes('rpc/salon_stats')) return json(route, [{ bookings_today: 5,
      bookings_yesterday: 4, booked_halalas: 158100, occupancy_percent: 72, is_open: true,
      rating: '4.9', review_count: 128 }]);
    if (url.includes('rpc/salon_reviews')) return json(route, reviews.map((r) => ({ ...r, is_published: true })));
    if (url.includes('rpc/')) return json(route, []);

    if (url.includes('/rest/v1/profiles')) return json(route, { id: USER,
      role: owner ? 'vendor' : 'customer', full_name: owner ? 'Maison Noir' : 'Nora',
      phone: null, locale: lang, allow_push: true, allow_whatsapp: false });
    if (url.includes('/rest/v1/salons')) {
      // The owner's own salon first: its column list mentions `cities` too.
      if (url.includes(`id=eq.${S.maison}`) || url.includes('owner_id=eq.')) return json(route,
        [{ ...salons[0], cities: ['Riyadh'], maps_url: null, latitude: null, longitude: null }]);
      if (url.includes('cities')) return json(route, salons.map((s) => ({ id: s.id,
        cities: [s.city], maps_url: null, latitude: null, longitude: null })));
      return json(route, salons);
    }
    if (url.includes('/rest/v1/services')) {
      const mine = url.match(/salon_id=eq\.([0-9a-f-]+)/)?.[1];
      return json(route, mine ? services.filter((s) => s.salon_id === mine) : services);
    }
    if (url.includes('/rest/v1/staff')) {
      const mine = url.match(/salon_id=eq\.([0-9a-f-]+)/)?.[1];
      return json(route, mine ? staff.filter((s) => s.salon_id === mine) : staff);
    }
    if (url.includes('/rest/v1/working_hours')) {
      const mine = url.match(/salon_id=eq\.([0-9a-f-]+)/)?.[1];
      return json(route, mine ? hours.filter((h) => h.salon_id === mine) : hours);
    }
    if (url.includes('/rest/v1/salon_ratings')) return json(route, ratings);
    if (url.includes('/rest/v1/bookings')) return json(route, owner ? [] : [booking]);
    return json(route, []);
  });
  await page.addInitScript(([r, v]) =>
    window.localStorage.setItem(`sb-${r}-auth-token`, JSON.stringify(v)), [REF, me]);
}

// ---- the walk ---------------------------------------------------------------

const browser = await chromium.launch({ executablePath: BROWSER });
const made = [];

async function shot(page, store, lang, name) {
  const dir = `${OUT}${store}/${lang}`;
  mkdirSync(dir, { recursive: true });
  // Let fonts, photos and the screen's own transitions settle.
  await page.waitForTimeout(700);
  const file = `${dir}/${name}.png`;
  await page.screenshot({ path: file });
  made.push(file);
}

async function start(store, lang, owner) {
  const context = await browser.newContext({ viewport: SIZES[store], deviceScaleFactor: 3,
    isMobile: true, hasTouch: true, locale: lang === 'ar' ? 'ar-SA' : 'en-GB',
    timezoneId: 'Asia/Riyadh' });
  const page = await context.newPage();
  await install(page, { owner, lang });
  await page.goto(BASE, { waitUntil: 'networkidle' });
  if (lang === 'ar') {
    await page.getByRole('button', { name: 'العربية' }).click();
    await page.waitForTimeout(300);
  }
  return { context, page };
}

const click = async (locator, wait = 600) => { await locator.click(); await locator.page().waitForTimeout(wait); };

for (const store of Object.keys(SIZES)) {
  for (const lang of ['en', 'ar']) {
    const ar = lang === 'ar';

    // The customer's side.
    {
      const { context, page } = await start(store, lang, false);
      await click(page.getByRole('button', { name: /I'm a customer|أنا عميل/i }).first(), 1200);
      await shot(page, store, lang, '01-explore');

      await click(page.getByText(ar ? 'ميزون نوار' : 'Maison Noir').first(), 900);
      await shot(page, store, lang, '02-salon');

      const pick = (re) => page.locator('.scr button').filter({ hasText: re }).first();
      await click(pick(ar ? /قص شعر/ : /Signature Haircut/), 250);
      await click(pick(ar ? /عناية فاخرة/ : /Luxury Facial/), 250);
      await click(page.getByRole('button', { name: /^Continue|^متابعة/i }).last(), 800);
      await click(pick(ar ? /ليلى/ : /Layla/), 250);
      await click(page.getByRole('button', { name: /Pick a time|اختر الوقت/i }), 1400);
      await click(page.getByRole('button', { name: '18:30' }), 400);
      await shot(page, store, lang, '03-time');

      await click(page.getByRole('button', { name: /Continue to review|المتابعة للمراجعة/i }), 900);
      await shot(page, store, lang, '04-confirm');
      await context.close();
    }

    // Their bookings, from a fresh visit: the review screen has no tab bar.
    {
      const { context, page } = await start(store, lang, false);
      await click(page.getByRole('button', { name: /I'm a customer|أنا عميل/i }).first(), 1200);
      await click(page.getByRole('button', { name: ar ? /حجوزات/ : /^Bookings$/ }).last(), 1200);
      await shot(page, store, lang, '05-bookings');
      await context.close();
    }

    // The salon owner's side.
    {
      const { context, page } = await start(store, lang, true);
      await click(page.getByRole('button', { name: /I own a salon|أملك صالون/i }).first(), 1500);
      const back = page.getByRole('button', { name: /^Back$|^رجوع$/ });
      if (await back.count()) await click(back.first(), 900);
      await shot(page, store, lang, '06-dashboard');
      await click(page.getByRole('button', { name: /Calendar|التقويم/i }).last(), 1200);
      await shot(page, store, lang, '07-calendar');
      await context.close();
    }
  }
}

await browser.close();
console.log(`Wrote ${made.length} screenshots under docs/store-listing/screenshots/`);
