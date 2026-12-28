// The privacy policy and terms of service.
//
//   BASE=http://localhost:4173/ node scripts/browser-tests/10-legal.mjs
//
// Both app stores refuse a submission without a privacy policy at a public
// URL, and the Saudi PDPL wants one whether they ask or not — so most of what
// these check is reachability by somebody who has never seen the app: a
// reviewer opening a link cold, with no account and nobody to ask.
//
// The rest check that the words say the things that would be *wrong* to leave
// out, in both languages: that no card details are collected, what a salon can
// see about a customer, and what deleting an account does and does not remove.
// Those three are where a policy drafted from a template would quietly differ
// from what migration 0016 and the 0005 functions actually do.
import { chromium } from 'playwright';
import { OFFLINE_ARGS, forgetSideOnEveryPage } from './offline.mjs';

// The stable path; the versioned one under it changes when the image updates.
const BROWSER = process.env.CHROMIUM || '/opt/pw-browsers/chromium';
const BASE = process.env.BASE || 'http://localhost:4173/';
const REF = 'nicdmspejrvruszlwhvm';

const ok = (route, body) => route.fulfill({ status: 200, contentType: 'application/json',
  headers: { 'access-control-allow-origin': '*' }, body: JSON.stringify(body) });

// Signed out on purpose: this is the state a store reviewer arrives in.
async function install(page) {
  page.on('pageerror', (e) => console.log(`      [page error] ${e.message.slice(0, 160)}`));
  await page.route(`**/${REF}.supabase.co/**`, (route) => {
    if (route.request().method() === 'OPTIONS') return route.fulfill({ status: 204, headers: {
      'access-control-allow-origin': '*', 'access-control-allow-headers': '*',
      'access-control-allow-methods': '*' } });
    return ok(route, []);
  });
}

const results = [];
const check = (n, v, d = '') => { results.push(v); console.log(`${v ? 'PASS' : 'FAIL'}  ${n}${v || !d ? '' : ` — ${d}`}`); };

const browser = await chromium.launch({ executablePath: BROWSER, args: OFFLINE_ARGS });

forgetSideOnEveryPage(browser);

// ---------------------------------------------------------------------------
// The URL a reviewer is given. No account, no chooser, no tapping through.
// ---------------------------------------------------------------------------
for (const [suffix, wanted] of [['?legal', 'privacy'], ['?legal=privacy', 'privacy'],
                                ['?legal=terms', 'terms']]) {
  const page = await browser.newPage({ viewport: { width: 500, height: 900 } });
  await install(page);
  await page.goto(`${BASE}${suffix}`, { waitUntil: 'networkidle' });
  await page.waitForTimeout(600);
  const body = await page.locator('body').innerText();

  check(`${suffix} opens the page without signing in`,
        body.includes('Privacy & terms'), body.slice(0, 200).replace(/\n/g, ' '));

  // The chooser is the app's front door; a policy link must not stop there.
  check(`${suffix} does not land on the chooser`,
        !body.includes("I'm a customer"), body.slice(0, 160).replace(/\n/g, ' '));

  const onTerms = /Which law applies/.test(body);
  check(`${suffix} opens on the ${wanted} half`,
        wanted === 'terms' ? onTerms : !onTerms && /What Saloni keeps/.test(body),
        body.slice(0, 200).replace(/\n/g, ' '));

  // A reviewer who reloads or forwards the link must get the same page back,
  // which is why — unlike ?claim — this parameter is left in the address bar
  // rather than stripped on arrival. Reloading for real, because asserting the
  // URL alone would pass against code that never read the parameter at all.
  await page.reload({ waitUntil: 'networkidle' });
  await page.waitForTimeout(600);
  const after = await page.locator('body').innerText();
  check(`${suffix} survives a reload`,
        after.includes('Privacy & terms') && /Which law applies/.test(after) === (wanted === 'terms'),
        `${page.url()} — ${after.slice(0, 120).replace(/\n/g, ' ')}`);
  await page.close();
}

// An address typed slightly wrong still reaches the policy rather than the
// chooser: whoever followed it wanted the policy.
{
  const page = await browser.newPage({ viewport: { width: 500, height: 900 } });
  await install(page);
  await page.goto(`${BASE}?legal=nonsense`, { waitUntil: 'networkidle' });
  await page.waitForTimeout(600);
  const body = await page.locator('body').innerText();
  check('an unrecognised ?legal value still shows the privacy policy',
        /What Saloni keeps/.test(body), body.slice(0, 160).replace(/\n/g, ' '));
  await page.close();
}

// ---------------------------------------------------------------------------
// Both languages, from the Profile screen — the other way a reviewer finds it.
// ---------------------------------------------------------------------------
for (const arabic of [false, true]) {
  const L = arabic ? 'AR' : 'EN';
  const page = await browser.newPage({ viewport: { width: 500, height: 900 } });
  await install(page);
  await page.goto(BASE, { waitUntil: 'networkidle' });
  if (arabic) { await page.getByRole('button', { name: 'العربية' }).click(); await page.waitForTimeout(300); }
  await page.getByRole('button', { name: /I'm a customer|أنا عميل/i }).first().click();
  await page.waitForTimeout(900);
  await page.getByRole('button', { name: /Profile|حسابي/i }).last().click();
  await page.waitForTimeout(700);

  let body = await page.locator('body').innerText();
  const linkName = arabic ? 'الخصوصية والشروط' : 'Privacy & terms';

  // Signed out, because that is how a reviewer arrives.
  check(`${L}: a signed-out visitor is offered the policy from their profile`,
        body.includes(linkName), body.slice(0, 240).replace(/\n/g, ' '));

  await page.getByRole('button', { name: linkName, exact: true }).click();
  await page.waitForTimeout(600);
  body = await page.locator('body').innerText();

  // Who runs Saloni and how to reach them, before anything else. This used to
  // be a "Draft — not approved yet" banner naming three blanks; the blanks are
  // filled now, and an unfilled one would be the thing to catch.
  check(`${L}: it names the company behind Saloni and its registration`,
        body.includes('Oilgy Establishment') && body.includes('7055444090'),
        body.slice(0, 400).replace(/\n/g, ' '));
  check(`${L}: and a real contact address, with no blanks left`,
        body.includes('muh.business@gmail.com')
        && !/must be before Saloni is submitted|Still to be supplied|ما زال مطلوباً|يجب تحديده قبل/.test(body),
        body.slice(0, 600).replace(/\n/g, ' '));
  // The National Address (SPL proof issued 1/12/2026, valid to 30/5/2027): a
  // city and a postal address, which both stores and the PDPL expect and which
  // the policy lacked until the owner supplied it.
  check(`${L}: and the operator's National Address, city and postal code`,
        (arabic ? /جدة/.test(body) && /عبدالباقي اليمني/.test(body)
                : /Jeddah/.test(body) && /Abdulbaqi Al Yemeni Street/.test(body))
        && body.includes('22431') && body.includes('JJZA5575'),
        body.slice(0, 600).replace(/\n/g, ' '));
  // Salon registration reads the phone's location when the owner asks it to
  // ("Use my current location"). The policy said the app never asks where you
  // are, which the store forms — and the app — contradicted.
  check(`${L}: it admits the one place the phone's location is read`,
        arabic ? /استخدم موقعي الحالي/.test(body) : /Use my current location/.test(body),
        body.slice(0, 300).replace(/\n/g, ' '));
  check(`${L}: it says where the data is held`,
        arabic ? /فرانكفورت/.test(body) : /Frankfurt, Germany/.test(body),
        body.slice(0, 600).replace(/\n/g, ' '));
  check(`${L}: and that no font service or third party is contacted`,
        !/Google Fonts/.test(body), body.slice(0, 600).replace(/\n/g, ' '));
  check(`${L}: it sets the age at 18`,
        arabic ? /18 عاماً أو أكثر/.test(body) : /18 or over/.test(body),
        body.slice(0, 600).replace(/\n/g, ' '));

  // No card details anywhere in the app, which is the single most consequential
  // claim on the page: payment is simulated and paid_at is never set.
  check(`${L}: it says no card details are ever collected`,
        arabic ? /لا بيانات بطاقات، أبداً/.test(body) : /No card details, ever/.test(body),
        body.slice(0, 400).replace(/\n/g, ' '));

  // The 0005 functions return nullif(full_name, '') and nothing else about the
  // person — no e-mail, no phone. The page has to say exactly that.
  check(`${L}: it says a salon sees the display name and nothing else`,
        arabic ? /اسمك المعروض، ولا شيء آخر عنك/.test(body)
               : /Your display name, and nothing else about you/.test(body),
        body.slice(0, 400).replace(/\n/g, ' '));
  check(`${L}: and that a customer's e-mail and number never reach one`,
        arabic ? /لا يصلان الصالون أبداً/.test(body)
               : /never reach a salon/.test(body),
        body.slice(0, 400).replace(/\n/g, ' '));

  // Migration 0016: the person goes, the salon's record of the day stays.
  check(`${L}: it says what deleting an account removes`,
        arabic ? /يُحذف نهائياً/.test(body) : /Removed for good/.test(body),
        body.slice(0, 400).replace(/\n/g, ' '));
  check(`${L}: and what it deliberately leaves behind`,
        arabic ? /يبقى، بدونك/.test(body) && /رقم مرجع الحجز مكان اسمك/.test(body)
               : /Kept, without you/.test(body) && /booking reference where your name was/.test(body),
        body.slice(0, 400).replace(/\n/g, ' '));
  check(`${L}: and that an owner of a salon is refused`,
        arabic ? /يُرفض/.test(body) : /Refused: while your account owns a salon/.test(body),
        body.slice(0, 400).replace(/\n/g, ' '));

  // PDPL is the reason this page exists at all in Saudi Arabia.
  check(`${L}: it names the Saudi data protection law`,
        arabic ? /نظام حماية البيانات الشخصية/.test(body)
               : /Personal Data Protection Law/.test(body),
        body.slice(0, 400).replace(/\n/g, ' '));

  // The terms are the other half a store asks for, on the same page.
  await page.getByRole('tab', { name: arabic ? 'الشروط' : 'Terms' }).click();
  await page.waitForTimeout(400);
  body = await page.locator('body').innerText();
  check(`${L}: the terms are reachable from the same page`,
        arabic ? /ما هو صالوني/.test(body) : /What Saloni is/.test(body),
        body.slice(0, 300).replace(/\n/g, ' '));
  check(`${L}: the terms say nothing is paid through the app`,
        arabic ? /لا يُدفع شيء عبر صالوني/.test(body) : /Nothing is paid through Saloni/.test(body),
        body.slice(0, 400).replace(/\n/g, ' '));
  check(`${L}: the terms say Saloni charges the customer no fee`,
        arabic ? /لا رسوم حجز ولا رسوم خدمة ولا رسوم إلغاء/.test(body)
               : /no booking fee, no service fee and no cancellation fee/.test(body),
        body.slice(0, 400).replace(/\n/g, ' '));
  check(`${L}: and that salons may upload only photographs they have a right to`,
        arabic ? /تملك ترخيصاً باستخدامها/.test(body) : /have a licence to use/.test(body));

  // No cookie banner, because there are no cookies — the tab says so.
  await page.getByRole('tab', { name: arabic ? 'ملفات تعريف الارتباط' : 'Cookies' }).click();
  await page.waitForTimeout(400);
  body = await page.locator('body').innerText();
  check(`${L}: a cookies tab says there are no cookies and no tracking`,
        arabic ? /لا يضع صالوني أي ملفات تعريف ارتباط/.test(body) : /Saloni sets no cookies/.test(body),
        body.slice(0, 400).replace(/\n/g, ' '));
  check(`${L}: and lists what is kept on the device`,
        arabic ? /تسجيل دخولك/.test(body) && /المدينة التي اخترتها/.test(body)
               : /Your sign-in/.test(body) && /The city you chose/.test(body));
  await page.getByRole('tab', { name: arabic ? 'الشروط' : 'Terms' }).click();
  await page.waitForTimeout(300);
  body = await page.locator('body').innerText();
  check(`${L}: and that Saudi law governs them`,
        arabic ? /المملكة العربية السعودية/.test(body) : /Kingdom of Saudi Arabia/.test(body),
        body.slice(0, 400).replace(/\n/g, ' '));

  // Back goes to the profile it was opened from, not to the home screen.
  await page.getByRole('button', { name: arabic ? 'رجوع' : 'Back' }).click();
  await page.waitForTimeout(500);
  body = await page.locator('body').innerText();
  check(`${L}: back returns to the profile`,
        body.includes(arabic ? 'تسجيل الدخول' : 'Sign in') && body.includes(linkName),
        body.slice(0, 200).replace(/\n/g, ' '));

  await page.close();
}

// ---------------------------------------------------------------------------
// A reviewer given the English URL must be able to reach the Arabic text, and
// the Latin names inside an Arabic sentence must not reorder around their
// punctuation — the bidi fault CLAUDE.md §4 warns about.
// ---------------------------------------------------------------------------
{
  const page = await browser.newPage({ viewport: { width: 500, height: 900 } });
  await install(page);
  await page.goto(`${BASE}?legal=privacy`, { waitUntil: 'networkidle' });
  await page.waitForTimeout(600);

  await page.getByRole('button', { name: /^ع$/ }).click();
  await page.waitForTimeout(500);
  const body = await page.locator('body').innerText();
  check('the page can be switched to Arabic without leaving it',
        /الخصوصية والشروط/.test(body) && /ما الذي يحتفظ به صالوني/.test(body),
        body.slice(0, 240).replace(/\n/g, ' '));

  check('the phone frame is right-to-left in Arabic',
        (await page.locator('[dir="rtl"]').count()) > 0);

  // Supabase, GitHub Pages and Google Fonts sit inside Arabic sentences.
  const isolated = await page.locator('.ltr-run', { hasText: 'GitHub Pages' }).count();
  check('Latin names inside the Arabic text are isolated as left-to-right runs',
        isolated > 0, `${isolated} .ltr-run`);

  // The marker is a rendering instruction, never something a reader should see.
  check('and the markers themselves are not rendered',
        !body.includes('[[') && !body.includes(']]'),
        body.slice(0, 200).replace(/\n/g, ' '));
  await page.close();
}

// ---------------------------------------------------------------------------
// The account-deletion page Google Play asks for: a URL that works with no app
// and no account, and that says how to delete without the app too.
// ---------------------------------------------------------------------------
{
  const page = await browser.newPage({ viewport: { width: 500, height: 900 } });
  await install(page);
  await page.goto(`${BASE}?legal=delete`, { waitUntil: 'networkidle' });
  await page.waitForTimeout(600);
  const body = await page.locator('body').innerText();
  check('?legal=delete opens the deletion page cold',
        /Deleting your Saloni account/.test(body), body.slice(0, 300).replace(/\n/g, ' '));
  check('it says how to delete inside the app and without it',
        /Delete my account/.test(body) && body.includes('muh.business@gmail.com') && /30 days/.test(body),
        body.slice(0, 600).replace(/\n/g, ' '));
  await page.close();
}

// ---------------------------------------------------------------------------
// Consent is asked for where an account or a salon comes into existence.
// ---------------------------------------------------------------------------
for (const arabic of [false, true]) {
  const L = arabic ? 'AR' : 'EN';
  const page = await browser.newPage({ viewport: { width: 500, height: 900 } });
  await install(page);
  await page.goto(BASE, { waitUntil: 'networkidle' });
  if (arabic) { await page.getByRole('button', { name: 'العربية' }).click(); await page.waitForTimeout(300); }
  await page.getByRole('button', { name: /I'm a customer|أنا عميل/i }).first().click();
  await page.waitForTimeout(700);
  await page.getByRole('button', { name: /Profile|حسابي/i }).last().click();
  await page.waitForTimeout(500);
  await page.getByRole('button', { name: arabic ? /^تسجيل الدخول$/ : /^Sign in$/ }).first().click();
  await page.waitForTimeout(500);
  let body = await page.locator('body').innerText();
  check(`${L}: signing in states the age and the agreement before an account exists`,
        arabic ? /عمرك 18 عاماً أو أكثر وتوافق على/.test(body) : /confirm you are 18 or over and agree to the/.test(body),
        body.slice(0, 500).replace(/\n/g, ' '));
  await page.getByRole('button', { name: arabic ? /^سياسة الخصوصية$/ : /^Privacy Policy$/ }).click();
  await page.waitForTimeout(500);
  body = await page.locator('body').innerText();
  check(`${L}: and its link opens the policy`,
        arabic ? /ما الذي يحتفظ به صالوني/.test(body) : /What Saloni keeps/.test(body),
        body.slice(0, 300).replace(/\n/g, ' '));

  // Registering a salon: an unticked agreement, and no registering without it.
  await page.goto(BASE, { waitUntil: 'networkidle' });
  if (arabic) { await page.getByRole('button', { name: 'العربية' }).click(); await page.waitForTimeout(300); }
  await page.getByRole('button', { name: /I own a salon|أملك صالون/i }).first().click();
  await page.waitForTimeout(800);
  const box = page.getByRole('checkbox');
  check(`${L}: salon registration asks for an agreement, unticked`,
        (await box.count()) === 1 && !(await box.isChecked()));
  await page.close();
}

await browser.close();
const failed = results.filter((r) => !r).length;
console.log(`\n${results.length - failed}/${results.length} checks passed`);
process.exit(failed ? 1 : 0);
