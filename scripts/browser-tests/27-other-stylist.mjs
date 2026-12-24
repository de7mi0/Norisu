// A busy stylist is not a full salon (and the salon page's total includes VAT).
//
//   BASE=http://localhost:4173/ node scripts/browser-tests/27-other-stylist.mjs
//
// Reported by the owner: with two stylists and one of them booked at 16:30,
// choosing that one and then 16:30 led only to the waiting list — though the
// other stylist was free. The database was right (asked about one person, it
// answered about one person); the screen never asked whether anybody else was.
// Now a time the chosen stylist cannot take but somebody else can is offered
// as "other stylist", and taking it books "any professional", which
// create_booking() turns into whoever is free. A time nobody can take still
// goes to the waiting list.
import { chromium } from 'playwright';
import { OFFLINE_ARGS } from './offline.mjs';

// The stable path; the versioned one under it changes when the image updates.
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

// A fake backend that actually holds state, so a join shows up on the next read.
const db = { mine: [], queue: [], rpc: [], reject: null, waitlistEnabled: true };

const tomorrow = () => {
  const d = new Date(); d.setDate(d.getDate() + 1);
  return `${d.getFullYear()}-${`${d.getMonth() + 1}`.padStart(2, '0')}-${`${d.getDate()}`.padStart(2, '0')}`;
};

// Two stylists. Layla is booked at 16:30; at 17:00 both are booked.
function slots(staffId) {
  const out = []; const d = new Date(); d.setHours(0, 0, 0, 0); d.setDate(d.getDate() + 1);
  for (let m = 10 * 60; m + 45 <= 22 * 60; m += 30) {
    const at = new Date(d.getTime() + (m - 180) * 60000);
    const bothBusy = m === 17 * 60;
    const laylaBusy = m === 16 * 60 + 30 || bothBusy;
    const free = bothBusy ? false : staffId === 'st1' ? !laylaBusy : true;
    out.push({ slot_at: at.toISOString(), is_free: free, staff_free: free ? 1 : 0 });
  }
  return out;
}

const ok = (route, body) => route.fulfill({ status: 200, contentType: 'application/json',
  headers: { 'access-control-allow-origin': '*' }, body: JSON.stringify(body) });

async function install(page, session) {
  await page.route(`**/${REF}.supabase.co/**`, (route) => {
    const req = route.request(); const url = req.url(); const method = req.method();
    if (method === 'OPTIONS') return route.fulfill({ status: 204, headers: {
      'access-control-allow-origin': '*', 'access-control-allow-headers': '*',
      'access-control-allow-methods': '*' } });
    if (url.includes('/auth/v1/user')) return ok(route, session.user);
    if (url.includes('/auth/v1/token')) return ok(route, session);

    const body = req.postData() ? JSON.parse(req.postData()) : {};

    if (url.includes('rpc/join_waitlist')) {
      db.rpc.push({ fn: 'join_waitlist', body });
      if (db.reject) { const e = db.reject; db.reject = null;
        return route.fulfill({ status: 400, contentType: 'application/json',
          headers: { 'access-control-allow-origin': '*' }, body: JSON.stringify(e) }); }
      db.mine = [{
        entry_id: 'e1', salon_id: SALON, salon_name_en: 'Maison Noir', salon_name_ar: 'ميزون نوار',
        requested_date: body.p_requested_date, earliest_time: body.p_earliest_time,
        latest_time: body.p_latest_time, status: 'waiting',
        offer_id: null, offer_starts_at: null, offer_expires_at: null, claimable: false,
        service_names_en: ['Signature Haircut'], service_names_ar: ['قص شعر'],
      }];
      db.queue = [{
        entry_id: 'e1', customer_name: 'Huda A.', requested_date: body.p_requested_date,
        earliest_time: body.p_earliest_time, latest_time: body.p_latest_time, status: 'waiting',
        waiting_since: new Date().toISOString(), offer_id: null, offer_starts_at: null,
        offer_expires_at: null, can_extend: false,
        service_names_en: ['Signature Haircut'], service_names_ar: ['قص شعر'],
      }];
      return ok(route, [{ entry_id: 'e1' }]);
    }
    if (url.includes('rpc/leave_waitlist')) {
      db.rpc.push({ fn: 'leave_waitlist', body }); db.mine = []; db.queue = [];
      return ok(route, null);
    }
    if (url.includes('rpc/claim_waitlist_offer')) {
      db.rpc.push({ fn: 'claim_waitlist_offer', body });
      db.mine = []; db.queue = [];
      return ok(route, [{ booking_id: 'bk9', reference: 'SL-WAIT1234' }]);
    }
    if (url.includes('rpc/extend_waitlist_offer')) {
      db.rpc.push({ fn: 'extend_waitlist_offer', body }); return ok(route, new Date().toISOString());
    }
    if (url.includes('rpc/reoffer_waitlist_slot')) {
      db.rpc.push({ fn: 'reoffer_waitlist_slot', body }); return ok(route, 'e1');
    }
    if (url.includes('rpc/my_waitlist')) return ok(route, db.mine);
    if (url.includes('rpc/salon_waitlist')) return ok(route, db.queue);
    if (url.includes('rpc/available_slots')) { db.rpc.push({ fn: 'available_slots', body }); return ok(route, slots(body.p_staff_id)); }
    if (url.includes('rpc/salon_day')) return ok(route, []);
    if (url.includes('rpc/salon_stats')) return ok(route, [{ bookings_today: 0,
      bookings_yesterday: 0, booked_halalas: 0, occupancy_percent: 0, is_open: true,
      rating: null, review_count: 0 }]);
    if (url.includes('rpc/salon_reviews')) return ok(route, []);
    if (url.includes('rpc/create_booking')) { db.rpc.push({ fn: 'create_booking', body }); return ok(route, [{ booking_id: 'b1',
      reference: 'SL-AAA11111', staff_id: 'st1', total_halalas: 13800 }]); }

    if (url.includes('/rest/v1/profiles')) return ok(route, { id: session.user.id,
      role: 'customer', full_name: 'Huda A.', phone: null, locale: 'en' });
    if (url.includes('/rest/v1/salons')) {
      if (method === 'PATCH') { db.waitlistEnabled = body.waitlist_enabled; return ok(route, []); }
      return ok(route, [{ id: SALON, slug: 'maison-noir', name_en: 'Maison Noir',
        name_ar: 'ميزون نوار', tags_en: 'Hair', tags_ar: 'شعر', category_en: 'Salon',
        category_ar: 'صالون', area_en: 'Al Olaya', area_ar: 'العليا', phone: null, city: 'Riyadh',
        cr_number: '1010', is_published: true, is_verified: true, owner_id: OWNER,
        slot_step_minutes: 30, waitlist_enabled: db.waitlistEnabled }]);
    }
    if (url.includes('/rest/v1/services')) return ok(route, [{ id: SERVICE, salon_id: SALON,
      name_en: 'Signature Haircut', name_ar: 'قص شعر', duration_minutes: 45,
      price_halalas: 15000, discount_percent: 20, is_active: true, is_archived: false, sort_order: 0 }]);
    if (url.includes('/rest/v1/staff')) return ok(route, [{ id: 'st1', salon_id: SALON,
      name_en: 'Layla A.', name_ar: 'ليلى ع.', role_en: 'Stylist', role_ar: 'مصففة',
      initials: 'LA', is_active: true, is_archived: false, sort_order: 0 }, { id: 'st2', salon_id: SALON,
      name_en: 'Reem S.', name_ar: 'ريم س.', role_en: 'Stylist', role_ar: 'مصففة',
      initials: 'RS', is_active: true, is_archived: false, sort_order: 1 }]);
    if (url.includes('/rest/v1/salon_ratings')) return ok(route, []);
    if (url.includes('/rest/v1/working_hours')) return ok(route, [{ staff_id: null,
      day_of_week: 0, opens_at: '10:00:00', closes_at: '22:00:00' }]);
    if (url.includes('/rest/v1/bookings')) return ok(route, []);
    return ok(route, []);
  });
  await page.addInitScript(([r, v]) =>
    window.localStorage.setItem(`sb-${r}-auth-token`, JSON.stringify(v)), [REF, session]);
}

const results = [];
const check = (n, v, d = '') => { results.push(v); console.log(`${v ? 'PASS' : 'FAIL'}  ${n}${v || !d ? '' : ` — ${d}`}`); };
const browser = await chromium.launch({ executablePath: BROWSER, args: OFFLINE_ARGS });

for (const arabic of [false, true]) {
  const L = arabic ? 'AR' : 'EN';
  db.rpc = []; db.mine = []; db.queue = [];
  const page = await browser.newPage({ viewport: { width: 500, height: 900 } });
  await install(page, sess(CUSTOMER, 'huda@example.com'));
  await page.goto(BASE, { waitUntil: 'networkidle' });
  if (arabic) { await page.getByRole('button', { name: 'العربية' }).click(); await page.waitForTimeout(300); }
  await page.getByRole('button', { name: /I'm a customer|أنا عميل/i }).first().click();
  await page.waitForTimeout(900);
  await page.getByText('Maison Noir').first().click();
  await page.waitForTimeout(600);
  await page.locator('.scr button').filter({ hasText: /Signature Haircut|قص شعر/ }).first().click();
  await page.waitForTimeout(250);
  // While here: the running total includes VAT (150 − 20% = 120, + 15% = 138),
  // so checkout does not end on a bigger number than the salon page showed.
  const bar = await page.locator('body').innerText();
  check(`${L}: the salon page's total includes VAT`,
        /138/.test(bar.split(/selected|مختارة/).pop()) && bar.includes(arabic ? 'شامل الضريبة' : 'incl. VAT'),
        bar.slice(-200).replace(/\n/g, ' '));
  await page.getByRole('button', { name: /Continue|متابعة/i }).last().click();
  await page.waitForTimeout(600);
  // A particular stylist this time, not "any professional".
  await page.locator('.scr button').filter({ hasText: /Layla A\.|ليلى ع\./ }).first().click();
  await page.waitForTimeout(250);
  await page.getByRole('button', { name: /Pick a time|اختر الوقت/i }).click();
  await page.waitForTimeout(1000);
  await page.locator('.hscroll button').nth(1).click();
  await page.waitForTimeout(1500);

  const asked = db.rpc.filter((c) => c.fn === 'available_slots');
  check(`${L}: it asks about the chosen stylist AND about anybody`,
        asked.some((c) => c.body.p_staff_id === 'st1') && asked.some((c) => c.body.p_staff_id === null),
        JSON.stringify(asked.map((c) => c.body.p_staff_id)));

  const busy = page.getByRole('button').filter({ hasText: '16:30' }).first();
  const label = await busy.innerText();
  check(`${L}: 16:30 says another stylist is free, not "wait"`,
        label.includes(arabic ? 'مختص آخر' : 'other stylist') && !label.includes(arabic ? 'انتظار' : 'wait'), label);
  const full = await page.getByRole('button').filter({ hasText: '17:00' }).first().innerText();
  check(`${L}: 17:00, when nobody is free, still offers the waiting list`,
        full.includes(arabic ? 'انتظار' : 'wait'), full);
  let text = await page.locator('body').innerText();
  check(`${L}: the day is not called fully booked`, !text.includes(arabic ? 'محجوز بالكامل' : 'Fully booked'));

  db.rpc = [];
  await busy.click();
  await page.waitForTimeout(1500);
  text = await page.locator('body').innerText();
  check(`${L}: tapping it does not open the waiting list`,
        !text.includes(arabic ? 'الانضمام لقائمة الانتظار' : 'Join the waitlist'));
  check(`${L}: it says the booking is with whoever is free`,
        text.includes(arabic ? 'المختص المتاح' : 'whichever stylist is free'), text.slice(0, 300).replace(/\n/g, ' '));
  const cont = page.getByRole('button', { name: /Continue to review|المتابعة للمراجعة/ });
  check(`${L}: 16:30 stays chosen once the list reloads for anybody`, await cont.isEnabled());

  await cont.click();
  await page.waitForTimeout(800);
  await page.getByRole('button', { name: /Confirm booking|تأكيد الحجز/ }).last().click();
  await page.waitForTimeout(1500);
  const made = db.rpc.find((c) => c.fn === 'create_booking');
  check(`${L}: the booking goes in as "any professional" at 16:30`,
        made && made.body.p_staff_id === null && new Date(made.body.p_starts_at).getUTCHours() === 13
        && new Date(made.body.p_starts_at).getUTCMinutes() === 30, JSON.stringify(made?.body));
  await page.close();
}

await browser.close();
const failed = results.filter((r) => !r).length;
console.log(`\n${results.length - failed}/${results.length} passed`);
process.exit(failed ? 1 : 0);
