// The salon owner turns on new-booking alerts (0033).
//
//   BASE=http://localhost:4173/ node scripts/browser-tests/28-owner-alerts.mjs
//
// The database queues a push to the owner whenever a customer books, but a
// push needs a registered device, and the customer side only asks for
// notification permission when joining a waitlist or after booking — moments
// an owner never reaches. So without the "New booking alerts" row on the More
// hub the alert had nowhere to go. These check the row is there for an owner,
// says what the device really allows, and that tapping it registers the device.
// Whether the database then queues the alert is assertion 151's business.
import { chromium } from 'playwright';
import { OFFLINE_ARGS, forgetSideOnEveryPage } from './offline.mjs';

const BROWSER = process.env.CHROMIUM || '/opt/pw-browsers/chromium';
const BASE = process.env.BASE || 'http://localhost:4173/';
const REF = 'nicdmspejrvruszlwhvm';
const USER = '33333333-3333-3333-3333-333333333333';
const SALON = 'aaaaaaaa-0000-0000-0000-000000000001';
const ENDPOINT = 'https://fcm.googleapis.com/fcm/send/owner-device';

const session = {
  access_token: 'stub', refresh_token: 'stub', token_type: 'bearer',
  expires_in: 360000, expires_at: Math.floor(Date.now() / 1000) + 360000,
  user: { id: USER, aud: 'authenticated', role: 'authenticated', email: 'owner@example.com',
          phone: '', app_metadata: {}, user_metadata: {}, created_at: '2026-01-01T00:00:00Z' },
};

const db = { rpc: [] };
const ok = (route, body) => route.fulfill({ status: 200, contentType: 'application/json',
  headers: { 'access-control-allow-origin': '*' }, body: JSON.stringify(body) });

async function install(page, { permission }) {
  page.on('pageerror', (e) => console.log(`      [page error] ${e.message.slice(0, 160)}`));
  await page.route(`**/${REF}.supabase.co/**`, (route) => {
    const req = route.request(); const url = req.url();
    if (req.method() === 'OPTIONS') return route.fulfill({ status: 204, headers: {
      'access-control-allow-origin': '*', 'access-control-allow-headers': '*',
      'access-control-allow-methods': '*' } });
    if (url.includes('/auth/v1/user')) return ok(route, session.user);
    if (url.includes('/auth/v1/token')) return ok(route, session);
    if (url.includes('rpc/register_push_device')) {
      db.rpc.push({ fn: 'register_push_device', body: JSON.parse(req.postData() || '{}') });
      return ok(route, null);
    }
    if (url.includes('rpc/my_salon_id')) return ok(route, SALON);
    if (url.includes('/rest/v1/profiles')) return ok(route, { id: USER, role: 'vendor',
      full_name: 'Salon Owner', phone: null, locale: 'en' });
    if (url.includes('/rest/v1/salons')) return ok(route, [{
      id: SALON, owner_id: USER, slug: 'maison-noir', name_en: 'Maison Noir',
      name_ar: 'ميزون نوار', is_verified: true, is_published: true,
      waitlist_enabled: true, slot_step_minutes: 30, city: 'Riyadh',
      area_en: 'Al Olaya', area_ar: 'العليا', tags_en: '', tags_ar: '',
      category_en: '', category_ar: '', phone: null, latitude: null, longitude: null }]);
    return ok(route, []);
  });
  await page.addInitScript(([r, v]) =>
    window.localStorage.setItem(`sb-${r}-auth-token`, JSON.stringify(v)), [REF, session]);
  // Real Chromium always supports push; the permission is forced so both the
  // "ask" and the "blocked" branch can be reached. Same stub as 05-push.
  await page.addInitScript(([perm, endpoint]) => {
    Object.defineProperty(window.Notification, 'permission', { configurable: true, get: () => perm });
    window.Notification.requestPermission = () => Promise.resolve(perm === 'default' ? 'granted' : perm);
    const sub = {
      endpoint,
      getKey: (name) => new TextEncoder().encode(name === 'p256dh' ? 'p256dh-bytes' : 'auth-bytes').buffer,
      unsubscribe: () => Promise.resolve(true),
    };
    const registration = { pushManager: {
      getSubscription: () => Promise.resolve(window.__subscribed ? sub : null),
      subscribe: () => { window.__subscribed = true; return Promise.resolve(sub); },
    } };
    Object.defineProperty(navigator, 'serviceWorker', { configurable: true, get: () => ({
      register: () => Promise.resolve(registration),
      getRegistration: () => Promise.resolve(registration),
      ready: Promise.resolve(registration),
      addEventListener() {},
    }) });
  }, [permission, ENDPOINT]);
}

async function sawText(page, pattern, timeout = 9000) {
  try {
    await page.waitForFunction((src) => new RegExp(src).test(document.body.innerText),
      pattern.source, { timeout, polling: 100 });
    return true;
  } catch { return false; }
}

const results = [];
const check = (n, v, d = '') => { results.push(v); console.log(`${v ? 'PASS' : 'FAIL'}  ${n}${v || !d ? '' : ` — ${d}`}`); };

const browser = await chromium.launch({ executablePath: BROWSER, args: OFFLINE_ARGS });

forgetSideOnEveryPage(browser);

async function toMore(page, arabic) {
  await page.goto(BASE, { waitUntil: 'networkidle' });
  if (arabic) { await page.getByRole('button', { name: 'العربية' }).click(); await page.waitForTimeout(300); }
  await page.getByRole('button', { name: /I own a salon|أملك صالون/i }).first().click();
  await page.waitForTimeout(900);
  // An owner with a salon now lands on the dashboard; only one still
  // registering is on Business details, whose back arrow leads there.
  { const back = page.getByRole('button', { name: /^(Back|رجوع)$/ }).first();
    if (await back.isVisible().catch(() => false)) await back.click(); }
  await page.waitForTimeout(1200);
  await page.getByRole('button', { name: /^More$|^المزيد$/ }).last().click();
  await page.waitForTimeout(800);
}

for (const arabic of [false, true]) {
  const L = arabic ? 'AR' : 'EN';
  const label = arabic ? /تنبيهات الحجوزات الجديدة/ : /New booking alerts/;

  // Not yet allowed: the row says Off, and tapping it registers this device.
  db.rpc = [];
  let page = await browser.newPage({ viewport: { width: 500, height: 900 } });
  await install(page, { permission: 'default' });
  await toMore(page, arabic);
  const row = page.getByRole('button', { name: label });
  check(`${L}: an owner's More hub has a new-booking alerts row`, await row.count() === 1);
  const before = (await row.first().innerText().catch(() => '')).replace(/\n/g, ' ');
  check(`${L}: it says alerts are off on this device`, (arabic ? /متوقفة/ : /Off/).test(before), before);
  if (await row.count()) await row.first().click();
  check(`${L}: tapping it says this device will be told`,
        await sawText(page, arabic ? /سيصلك على هذا الجهاز تنبيه/ : /This device will be told about new bookings/));
  const reg = db.rpc.find((r) => r.fn === 'register_push_device');
  check(`${L}: and registers this device for push`, reg?.body?.p_endpoint === ENDPOINT, JSON.stringify(db.rpc));
  await page.close();

  // Blocked in the phone's settings: it says so, and registers nothing.
  db.rpc = [];
  page = await browser.newPage({ viewport: { width: 500, height: 900 } });
  await install(page, { permission: 'denied' });
  await toMore(page, arabic);
  const blocked = page.getByRole('button', { name: label });
  const shown = (await blocked.first().innerText().catch(() => '')).replace(/\n/g, ' ');
  check(`${L}: blocked notifications read as blocked, not off`,
        (arabic ? /محظور|الإعدادات/ : /Blocked/).test(shown), shown);
  if (await blocked.count()) await blocked.first().click();
  check(`${L}: tapping it then says how to allow them`,
        await sawText(page, arabic ? /فعّلها من إعدادات الهاتف/ : /Allow them in the phone/));
  check(`${L}: and registers nothing`, !db.rpc.some((r) => r.fn === 'register_push_device'));
  await page.close();
}

await browser.close();
const failed = results.filter((r) => !r).length;
console.log(`\n${results.length - failed}/${results.length} checks passed`);
process.exit(failed ? 1 : 0);
