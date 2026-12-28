// What the owner found testing the app on a phone, December 2026.
//
//   BASE=http://localhost:4173/ node scripts/browser-tests/29-after-phone-test.mjs
//
//   1. A salon owner who signs in is taken to their salon, not to
//      registration, and the side of the app last used opens by itself — the
//      chooser only appears for somebody signed out.
//   3. What somebody else did reaches the screen without a restart.
//   4. Every price a customer sees includes VAT.
//   5. The review score beside the salon's name follows the reviews.
import { chromium } from 'playwright';
import { OFFLINE_ARGS } from './offline.mjs';

const BROWSER = process.env.CHROMIUM || '/opt/pw-browsers/chromium';
const BASE = process.env.BASE || 'http://localhost:4173/';
const REF = 'nicdmspejrvruszlwhvm';
const CUSTOMER = '11111111-1111-1111-1111-111111111111';
const OWNER = '33333333-3333-3333-3333-333333333333';
const SALON = 'aaaaaaaa-0000-0000-0000-000000000001';
const SERVICE = 'cccccccc-0000-0000-0000-000000000001';

function sess(id, email) {
  return {
    access_token: 'stub', refresh_token: 'stub', token_type: 'bearer',
    expires_in: 360000, expires_at: Math.floor(Date.now() / 1000) + 360000,
    user: { id, aud: 'authenticated', role: 'authenticated', email, phone: '',
            app_metadata: {}, user_metadata: {}, created_at: '2026-01-01T00:00:00Z' },
  };
}

// The backend's state, which a test changes between reads.
const db = { day: [], ratings: [], reviews: [], rpc: [] };

const ok = (route, body) => route.fulfill({ status: 200, contentType: 'application/json',
  headers: { 'access-control-allow-origin': '*' }, body: JSON.stringify(body) });

function appointment() {
  const start = new Date(); start.setHours(16, 30, 0, 0);
  const end = new Date(start.getTime() + 45 * 60000);
  return { booking_id: 'b1', reference: 'SL-NEW00001', starts_at: start.toISOString(),
    ends_at: end.toISOString(), status: 'confirmed', staff_name_en: 'Reem S.', staff_name_ar: 'ريم س.',
    customer_name: 'Huda A.', customer_phone: null, is_walk_in: false,
    services_en: ['Blow-dry'], services_ar: ['تصفيف'], total_halalas: 11500, auto_completed: false };
}

async function install(page, session, role, locale = 'en') {
  page.on('pageerror', (e) => console.log(`      [page error] ${e.message.slice(0, 160)}`));
  await page.route(`**/${REF}.supabase.co/**`, (route) => {
    const req = route.request(); const url = req.url(); const method = req.method();
    if (method === 'OPTIONS') return route.fulfill({ status: 204, headers: {
      'access-control-allow-origin': '*', 'access-control-allow-headers': '*',
      'access-control-allow-methods': '*' } });
    if (url.includes('/auth/v1/logout')) return route.fulfill({ status: 204,
      headers: { 'access-control-allow-origin': '*' } });
    if (session && url.includes('/auth/v1/user')) return ok(route, session.user);
    if (session && url.includes('/auth/v1/token')) return ok(route, session);
    const fn = url.match(/rpc\/([a-z_]+)/)?.[1];
    if (fn) db.rpc.push(fn);
    if (fn === 'my_salon_id') return ok(route, role === 'vendor' ? SALON : null);
    if (fn === 'salon_day') return ok(route, db.day);
    if (fn === 'salon_stats') return ok(route, [{ bookings_today: db.day.length, bookings_yesterday: 0,
      booked_halalas: 0, occupancy_percent: 0, is_open: true, rating: null, review_count: 0 }]);
    if (fn === 'public_reviews') return ok(route, db.reviews);
    if (fn) return ok(route, []);
    if (url.includes('/rest/v1/profiles')) return ok(route, { id: session?.user.id, role,
      full_name: 'Somebody', phone: null, locale });
    if (url.includes('/rest/v1/salons')) return ok(route, [{ id: SALON, slug: 'maison-noir',
      name_en: 'Maison Noir', name_ar: 'ميزون نوار', tags_en: 'Hair', tags_ar: 'شعر',
      category_en: 'Salon', category_ar: 'صالون', area_en: 'Al Olaya', area_ar: 'العليا',
      phone: null, city: 'Riyadh', is_published: true, is_verified: true,
      slot_step_minutes: 30, waitlist_enabled: true, latitude: null, longitude: null }]);
    if (url.includes('/rest/v1/services')) return ok(route, [{ id: SERVICE, salon_id: SALON,
      name_en: 'Signature Haircut', name_ar: 'قص شعر', duration_minutes: 45,
      price_halalas: 15000, discount_percent: 0, is_active: true, is_archived: false, sort_order: 0 }]);
    if (url.includes('/rest/v1/staff')) return ok(route, [{ id: 'st1', salon_id: SALON,
      name_en: 'Reem S.', name_ar: 'ريم س.', role_en: 'Stylist', role_ar: 'مصففة',
      initials: 'RS', is_active: true, is_archived: false, sort_order: 0 }]);
    if (url.includes('/rest/v1/salon_ratings')) return ok(route, db.ratings);
    if (url.includes('/rest/v1/working_hours')) return ok(route, [0, 1, 2, 3, 4, 5, 6].map((d) => ({
      staff_id: null, day_of_week: d, opens_at: '10:00:00', closes_at: '22:00:00' })));
    return ok(route, []);
  });
  if (session) {
    await page.addInitScript(([r, v]) => {
      if (!window.sessionStorage.getItem('stub-session-planted')) {
        window.localStorage.setItem(`sb-${r}-auth-token`, JSON.stringify(v));
        window.sessionStorage.setItem('stub-session-planted', '1');
      }
    }, [REF, session]);
  }
}

const results = [];
const check = (n, v, d = '') => { results.push(v); console.log(`${v ? 'PASS' : 'FAIL'}  ${n}${v || !d ? '' : ` — ${d}`}`); };
const browser = await chromium.launch({ executablePath: BROWSER, args: OFFLINE_ARGS });
const body = (page) => page.locator('body').innerText();
const chooserShown = async (page) => /I'm a customer|أنا عميل/.test(await body(page));

async function waitForText(page, pattern, timeout = 8000) {
  try {
    await page.waitForFunction((src) => new RegExp(src).test(document.body.innerText),
      pattern.source, { timeout, polling: 100 });
    return true;
  } catch { return false; }
}

for (const arabic of [false, true]) {
  const L = arabic ? 'AR' : 'EN';

  // --- 1. The owner goes to their salon, and the side is remembered --------
  db.day = []; db.rpc = [];
  let ctx = await browser.newContext({ viewport: { width: 500, height: 900 } });
  let page = await ctx.newPage();
  await install(page, sess(OWNER, 'owner@example.com'), 'vendor', arabic ? 'ar' : 'en');
  await page.goto(BASE, { waitUntil: 'networkidle' });
  if (arabic) { await page.getByRole('button', { name: 'العربية' }).click(); await page.waitForTimeout(300); }
  await page.getByRole('button', { name: /I own a salon|أملك صالون/i }).first().click();
  await page.waitForTimeout(1500);
  let text = await body(page);
  check(`${L}: an owner with a salon lands on their dashboard, not registration`,
        text.includes(arabic ? 'إعدادات الصالون' : 'Salon settings')
        && !text.includes(arabic ? 'سجّل صالونك' : 'Register your salon'), text.slice(0, 200).replace(/\n/g, ' '));

  // 3. A customer books meanwhile: the dashboard shows it without a restart.
  db.day = [appointment()];
  await page.waitForTimeout(2200);
  await page.evaluate(() => window.dispatchEvent(new Event('focus')));
  check(`${L}: a booking made meanwhile appears when the app comes back to the front`,
        await waitForText(page, /Huda A\./));

  // 2. A visit the app completed by itself still lets the owner record a no-show.
  const ended = appointment();
  ended.starts_at = new Date(Date.now() - 2 * 3600e3).toISOString();
  ended.ends_at = new Date(Date.now() - 3600e3).toISOString();
  Object.assign(ended, { status: 'completed', auto_completed: true });
  db.day = [ended];
  await page.getByRole('button', { name: /Calendar ›|التقويم/ }).first().click();
  await page.waitForTimeout(2200);
  // The day changed since it was read: the app catches up on coming back.
  await page.evaluate(() => window.dispatchEvent(new Event('focus')));
  await waitForText(page, arabic ? /مكتمل/ : /Completed/);
  await page.getByRole('button').filter({ hasText: 'Huda A.' }).first().click();
  await page.waitForTimeout(600);
  const sheet = (await page.locator('[role="dialog"] button').allInnerTexts()).map((x) => x.trim());
  text = await body(page);
  check(`${L}: an automatically completed visit says so and offers a no-show`,
        text.includes(arabic ? 'اكتمل تلقائياً' : 'Completed automatically')
        && sheet.includes(arabic ? 'تسجيل عدم حضور' : 'Mark no-show'), sheet.join(' | '));
  await page.keyboard.press('Escape');
  await page.getByRole('button', { name: /^Close$|^إغلاق$/ }).first().click().catch(() => {});
  await page.waitForTimeout(300);
  await page.getByRole('button', { name: /^Dashboard$|^اللوحة$/ }).last().click();
  await page.waitForTimeout(600);

  await page.getByRole('button', { name: arabic ? /إعدادات الصالون/ : /Salon settings/ }).click();
  await page.waitForTimeout(800);
  text = await body(page);
  check(`${L}: "Salon settings" opens the salon's details to edit`,
        text.includes(arabic ? 'ملف العمل' : 'Business details'), text.slice(0, 200).replace(/\n/g, ' '));

  await page.reload({ waitUntil: 'networkidle' });
  await page.waitForTimeout(1500);
  text = await body(page);
  check(`${L}: opening the app again goes straight to the salon, no chooser`,
        !(await chooserShown(page)) && text.includes(arabic ? 'إعدادات الصالون' : 'Salon settings'),
        text.slice(0, 200).replace(/\n/g, ' '));
  await ctx.close();

  // --- A customer: remembered while signed in, forgotten on sign-out --------
  db.ratings = []; db.reviews = [];
  ctx = await browser.newContext({ viewport: { width: 500, height: 900 } });
  page = await ctx.newPage();
  await install(page, sess(CUSTOMER, 'huda@example.com'), 'customer', arabic ? 'ar' : 'en');
  await page.goto(BASE, { waitUntil: 'networkidle' });
  if (arabic) { await page.getByRole('button', { name: 'العربية' }).click(); await page.waitForTimeout(300); }
  await page.getByRole('button', { name: /I'm a customer|أنا عميل/i }).first().click();
  await page.waitForTimeout(1200);
  await page.reload({ waitUntil: 'networkidle' });
  await page.waitForTimeout(1500);
  check(`${L}: a signed-in customer reopening the app skips the chooser`, !(await chooserShown(page)));

  // --- 4. Prices include VAT -------------------------------------------------
  await page.getByText('Maison Noir').first().click();
  await page.waitForTimeout(800);
  text = await body(page);
  check(`${L}: a SAR 150 service is shown at 172.50, VAT included`,
        text.includes(arabic ? '172.50 ر.س' : 'SAR 172.50') && !/SAR 150\b|150 ر\.س/.test(text),
        text.slice(0, 400).replace(/\n/g, ' '));

  // --- 5. The score follows the reviews ---------------------------------------
  check(`${L}: with no reviews yet the salon is "New"`, text.includes(arabic ? 'جديد' : 'New'));
  db.reviews = [
    { id: 'r1', rating: 5, body: 'Lovely', reply: '', replied_at: null, created_at: new Date().toISOString(),
      author: 'Nora A.', services_en: 'Blow-dry', services_ar: 'تصفيف' },
    { id: 'r2', rating: 4, body: 'Good', reply: '', replied_at: null, created_at: new Date().toISOString(),
      author: 'Sara M.', services_en: 'Blow-dry', services_ar: 'تصفيف' },
  ];
  await page.getByRole('button', { name: /reviews|تقييم/ }).first().click();
  await page.waitForTimeout(1200);
  await page.getByRole('button', { name: /^(Back|رجوع)$/ }).first().click();
  await page.waitForTimeout(800);
  text = await body(page);
  check(`${L}: back on the salon page, the score is the reviews' average`, text.includes('★ 4.5'),
        text.slice(0, 300).replace(/\n/g, ' '));

  // Checkout lists prices with VAT in, adding up to the total.
  await page.locator('.scr button').filter({ hasText: /Signature Haircut|قص شعر/ }).first().click();
  await page.waitForTimeout(300);
  text = await body(page);
  check(`${L}: the running total is the same 172.50`, (text.split(/selected|مختارة/).pop() ?? '').includes('172.50'));

  // Signing out forgets the side: the next opening asks again.
  await page.evaluate((r) => {
    window.localStorage.removeItem(`sb-${r}-auth-token`);
  }, REF);
  await page.reload({ waitUntil: 'networkidle' });
  await page.waitForTimeout(1500);
  await page.reload({ waitUntil: 'networkidle' });
  await page.waitForTimeout(1200);
  check(`${L}: signed out, the chooser is back`, await chooserShown(page));
  await ctx.close();
}

await browser.close();
const failed = results.filter((r) => !r).length;
console.log(`\n${results.length - failed}/${results.length} checks passed`);
process.exit(failed ? 1 : 0);
