// Nothing is drawn under the phone's status bar or navigation bar.
//
//   BASE=http://localhost:4173/ node scripts/browser-tests/26-safe-area.mjs
//
// Inside the Android app the WebView is edge-to-edge: the clock and the
// gesture line sit over the page, and `env(safe-area-inset-*)` says how much.
// The first version of the fix padded `.viewport` — which moved nothing,
// because every screen is `position: absolute; inset: 0` and that fills the
// padding box, padding included. Found here, before the first run on a phone,
// by doing what this file does: Chromium can report insets of its own
// (DevTools' Emulation.setSafeAreaInsetsOverride), so `env()` takes real
// values and the layout is measured rather than assumed.
//
// Also checks the strips under those bars are the colour of the screen
// between them — dark on the opening chooser, light everywhere else — and
// that with no insets (every browser) nothing moves at all.
import { chromium } from 'playwright';
import { OFFLINE_ARGS, forgetSideOnEveryPage } from './offline.mjs';

const BROWSER = process.env.CHROMIUM || '/opt/pw-browsers/chromium';
const BASE = process.env.BASE || 'http://localhost:4173/';
const REF = 'nicdmspejrvruszlwhvm';
const W = 390;
const H = 844;
const TOP = 40; // a tall status bar with a camera cutout
const BOTTOM = 30; // three-button navigation is ~48dp; gesture line ~24

const results = [];
const check = (n, v, d = '') => { results.push(v); console.log(`${v ? 'PASS' : 'FAIL'}  ${n}${v || !d ? '' : ` — ${d}`}`); };
const browser = await chromium.launch({ executablePath: BROWSER, args: OFFLINE_ARGS });
forgetSideOnEveryPage(browser);

async function open(insets) {
  const page = await browser.newPage({ viewport: { width: W, height: H } });
  if (insets) {
    const cdp = await page.context().newCDPSession(page);
    await cdp.send('Emulation.setSafeAreaInsetsOverride', { insets: { top: TOP, bottom: BOTTOM, left: 0, right: 0 } });
  }
  await page.route(`**/${REF}.supabase.co/**`, (route) => route.request().method() === 'OPTIONS'
    ? route.fulfill({ status: 204, headers: { 'access-control-allow-origin': '*', 'access-control-allow-headers': '*', 'access-control-allow-methods': '*' } })
    : route.fulfill({ status: 200, contentType: 'application/json', headers: { 'access-control-allow-origin': '*' }, body: '[]' }));
  await page.goto(BASE, { waitUntil: 'networkidle' });
  return page;
}

const box = async (locator) => (await locator.first().boundingBox()) ?? { x: 0, y: -1, width: 0, height: 0 };
// The colour actually painted in the strip under the status bar.
async function stripIsDark(page) {
  const shot = await page.screenshot({ clip: { x: W / 2, y: 4, width: 1, height: 1 } });
  // A 1×1 PNG: decode the single pixel through the browser rather than a library.
  return page.evaluate(async (b64) => {
    const img = new Image();
    img.src = `data:image/png;base64,${b64}`;
    await img.decode();
    const c = new OffscreenCanvas(1, 1).getContext('2d');
    c.drawImage(img, 0, 0);
    const [r, g, b] = c.getImageData(0, 0, 1, 1).data;
    return (r + g + b) / 3 < 80;
  }, shot.toString('base64'));
}

// Where the things nearest the edges are, on each screen, with or without insets.
async function measure(arabic, insets) {
  const at = {};
  const page = await open(insets);
  if (arabic) { await page.getByRole('button', { name: 'العربية' }).click(); await page.waitForTimeout(300); }
  const customer = page.getByRole('button', { name: /I'm a customer|أنا عميل/i }).first();
  at.chooserTop = (await box(customer)).y;
  at.chooserDark = await stripIsDark(page);

  await customer.click();
  await page.waitForTimeout(800);
  at.langTop = (await box(page.getByRole('button', { name: /^(EN|ع)$/ }))).y;
  const tab = await box(page.getByRole('button', { name: arabic ? /^حسابي$/ : /^Profile$/ }));
  at.tabBottom = tab.y + tab.height;
  at.homeDark = await stripIsDark(page);

  await page.locator('.scr button').filter({ hasText: /Maison|Lounge|Studio|ميزون|صالون/ }).first().click();
  await page.waitForTimeout(800);
  at.salonBackTop = (await box(page.getByRole('button', { name: /^(Back|رجوع)$/ }))).y;
  await page.close();

  const vendor = await open(insets);
  if (arabic) { await vendor.getByRole('button', { name: 'العربية' }).click(); await vendor.waitForTimeout(300); }
  await vendor.getByRole('button', { name: /I own a salon|أملك صالون/i }).first().click();
  await vendor.waitForTimeout(800);
  at.vendorBackTop = (await box(vendor.getByRole('button', { name: /^(Back|رجوع)$/ }))).y;
  await vendor.close();
  return at;
}

// Moved by the inset, give or take sub-pixel rounding.
const movedBy = (before, after, by) => Math.abs(after - before - by) < 1;

for (const arabic of [false, true]) {
  const L = arabic ? 'AR' : 'EN';
  const plain = await measure(arabic, false);
  const phone = await measure(arabic, true);

  check(`${L}: chooser — clear of the status bar`, phone.chooserTop >= TOP);
  check(`${L}: chooser — the strip under the status bar is dark, like the screen`, phone.chooserDark);
  check(`${L}: home — the language switch moves down by the status bar's height`,
        movedBy(plain.langTop, phone.langTop, TOP), `${plain.langTop} → ${phone.langTop}`);
  check(`${L}: home — the tab bar moves up by the navigation bar's height`,
        movedBy(plain.tabBottom, phone.tabBottom, -BOTTOM), `${plain.tabBottom} → ${phone.tabBottom}`);
  check(`${L}: home — the strip under the status bar is light, like the screen`, !phone.homeDark);
  check(`${L}: salon page — the back button moves down by the status bar's height`,
        movedBy(plain.salonBackTop, phone.salonBackTop, TOP), `${plain.salonBackTop} → ${phone.salonBackTop}`);
  check(`${L}: salon side — the back button moves down by the status bar's height`,
        movedBy(plain.vendorBackTop, phone.vendorBackTop, TOP), `${plain.vendorBackTop} → ${phone.vendorBackTop}`);
}

// Every browser: no insets, so nothing moves and the frame is untouched.
const plain = await open(false);
const safe = await plain.evaluate(() => {
  const s = (document.querySelector('.safe') ?? document.querySelector('.viewport')).getBoundingClientRect();
  const v = document.querySelector('.viewport').getBoundingClientRect();
  return [s.top - v.top, v.bottom - s.bottom, s.width - v.width];
});
check('no insets — the safe box is the whole screen, as before', safe.every((n) => n === 0), safe.join(', '));
await plain.close();

await browser.close();
const failed = results.filter((r) => !r).length;
console.log(`\n${results.length - failed}/${results.length} passed`);
process.exit(failed ? 1 : 0);
