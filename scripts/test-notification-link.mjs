// Where a tapped notification takes the phone app — src/lib/notificationLink.ts.
//
//   node --experimental-strip-types scripts/test-notification-link.mjs
//
// The worker sends the website's link; inside the app that host is not the app,
// and following it would leave for the browser. Only ?claim= and ?salon= are
// carried over, onto the app's own address.
import { inAppTarget } from '../src/lib/notificationLink.ts';

const results = [];
const check = (name, ok, detail = '') => {
  results.push(ok);
  console.log(`${ok ? 'PASS' : 'FAIL'}  ${name}${ok || !detail ? '' : ` — ${detail}`}`);
};

const android = 'https://localhost/';
const ios = 'capacitor://localhost/';
const claim = 'https://de7mi0.github.io/Norisu/?claim=3f2a9c1e-0000-4000-8000-000000000001';

check('a seat offer opens the claim inside the Android app',
      inAppTarget(claim, android) === 'https://localhost/?claim=3f2a9c1e-0000-4000-8000-000000000001',
      String(inAppTarget(claim, android)));
check('and inside the iPhone app', inAppTarget(claim, ios)?.startsWith('capacitor://localhost/?claim='),
      String(inAppTarget(claim, ios)));
check('a shared salon opens that salon',
      inAppTarget('https://de7mi0.github.io/Norisu/?salon=abc', android) === 'https://localhost/?salon=abc');
check('a relative link works too', inAppTarget('./?claim=x1', android) === 'https://localhost/?claim=x1');
check('the app is never sent to the website', !String(inAppTarget(claim, android)).includes('github.io'));
check('a link to another site opens nothing', inAppTarget('https://attacker.example/phish', android) === null);
check('nor does one dressed as a salon link with other parameters only',
      inAppTarget('https://de7mi0.github.io/Norisu/?next=https://attacker.example', android) === null);
check('extra parameters are dropped, not carried',
      inAppTarget('https://x.example/?claim=a&next=https://attacker.example', android) === 'https://localhost/?claim=a');
check('a plain "open the app" link changes nothing', inAppTarget('./', android) === null);
check('garbage is refused, not thrown', inAppTarget('http://[::bad', android) === null);
check('a page path inside the app is kept',
      inAppTarget(claim, 'https://localhost/index.html') === 'https://localhost/index.html?claim=3f2a9c1e-0000-4000-8000-000000000001');

const failed = results.filter((r) => !r).length;
console.log(`\n${results.length - failed}/${results.length} checks passed`);
process.exit(failed ? 1 : 0);
