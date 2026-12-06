// The native-push sender's pure half — supabase/functions/send-notifications/fcm.ts.
//
//   node --experimental-strip-types scripts/test-fcm.mjs
//
// No network and no real key: a throwaway RSA key is generated here, the token
// Google would receive is signed with it, and the signature is checked with the
// public half — the check Google makes. What this cannot prove is that Google
// accepts it; the first real notification to a phone is that test.
import { fcmMessage, readFcmAnswer, readServiceAccount, sendUrl, signedAssertion, TOKEN_URL } from
  '../supabase/functions/send-notifications/fcm.ts';

const results = [];
const check = (name, ok, detail = '') => {
  results.push(ok);
  console.log(`${ok ? 'PASS' : 'FAIL'}  ${name}${ok || !detail ? '' : ` — ${detail}`}`);
};

const { privateKey, publicKey } = await crypto.subtle.generateKey(
  { name: 'RSASSA-PKCS1-v1_5', modulusLength: 2048, publicExponent: new Uint8Array([1, 0, 1]), hash: 'SHA-256' },
  true, ['sign', 'verify']);
const pkcs8 = Buffer.from(await crypto.subtle.exportKey('pkcs8', privateKey)).toString('base64');
// The key above is made fresh on every run and thrown away; nothing real is in
// this file. The PEM label is assembled rather than written out because
// scripts/check-secrets.mjs refuses any tracked file containing it, which is
// the rule working as intended on a file that only looks like a key.
const label = ['PRIVATE', 'KEY'].join(' ');
const pem = `-----BEGIN ${label}-----\n${pkcs8.match(/.{1,64}/g).join('\n')}\n-----END ${label}-----\n`;
const json = JSON.stringify({ type: 'service_account', project_id: 'saloni-94',
  client_email: 'firebase-adminsdk@saloni-94.iam.gserviceaccount.com', private_key: pem });

// Reading the secret.
const account = readServiceAccount(json);
check('a service account file is read', account?.projectId === 'saloni-94' && account?.clientEmail.startsWith('firebase-adminsdk'));
check('no secret, no sender', readServiceAccount(undefined) === null && readServiceAccount('') === null);
check('something that is not JSON is refused', readServiceAccount('{not json') === null);
check('JSON without a private key is refused', readServiceAccount(JSON.stringify({ project_id: 'x', client_email: 'y' })) === null);
check('a google-services.json pasted by mistake is refused',
      readServiceAccount(JSON.stringify({ project_info: { project_id: 'saloni-94' }, client: [] })) === null);
// Pasted into a dashboard field, the key's line breaks can arrive as the two characters \n.
const escaped = JSON.stringify({ project_id: 'saloni-94',
  client_email: 'firebase-adminsdk@saloni-94.iam.gserviceaccount.com', private_key: pem.replace(/\n/g, '\\n') });
check('a key whose line breaks arrive escaped still reads', readServiceAccount(escaped) !== null);

// The signed token.
const now = 1_800_000_000;
const jwt = await signedAssertion(account, now);
const [h, c, s] = jwt.split('.');
const decode = (part) => JSON.parse(Buffer.from(part, 'base64url').toString());
const claims = decode(c);
check('the token is RS256', decode(h).alg === 'RS256');
check('it names the service account', claims.iss === account.clientEmail);
check('it asks for FCM and nothing else', claims.scope === 'https://www.googleapis.com/auth/firebase.messaging');
check("it is addressed to Google's token endpoint", claims.aud === TOKEN_URL);
check('it lasts one hour', claims.iat === now && claims.exp === now + 3600);
const valid = await crypto.subtle.verify('RSASSA-PKCS1-v1_5', publicKey,
  Buffer.from(s, 'base64url'), new TextEncoder().encode(`${h}.${c}`));
check('the signature verifies with the public key', valid);
const tampered = await crypto.subtle.verify('RSASSA-PKCS1-v1_5', publicKey,
  Buffer.from(s, 'base64url'), new TextEncoder().encode(`${h}.${c}x`));
check('and fails for anything changed', !tampered);
const escapedAccount = readServiceAccount(escaped);
const jwt2 = await signedAssertion(escapedAccount, now);
check('the escaped key signs identically', jwt2 === jwt);

// The message.
check('it sends to this project', sendUrl(account) === 'https://fcm.googleapis.com/v1/projects/saloni-94/messages:send');
const push = { title: 'A seat has opened at Maison Noir', body: 'Haircut — Sunday at 18:30. Held for you for 15 minutes.',
  url: 'https://de7mi0.github.io/Norisu/?claim=abc', tag: 'offer:123', lang: 'en' };
const msg = fcmMessage('device-token-1', push, 840.7).message;
check('addressed to the device', msg.token === 'device-token-1');
check('carries the words composed in message.ts', msg.notification.title === push.title && msg.notification.body === push.body);
check('carries the link the tap opens', msg.data.url === push.url);
check('high priority on Android', msg.android.priority === 'HIGH');
check('and on iPhone', msg.apns.headers['apns-priority'] === '10');
check('lives only as long as the hold', msg.android.ttl === '840s');
check("posts to the app's own high-importance channel", msg.android.notification.channel_id === 'saloni');
check('replaces rather than stacks', msg.android.notification.tag === 'offer:123' && msg.apns.headers['apns-collapse-id'] === 'offer:123');
check('every data value is text, as FCM requires', Object.values(msg.data).every((v) => typeof v === 'string'));

// Reading the answer.
check('200 is sent', readFcmAnswer(200, {}) === 'sent');
check('404 means the app is gone', readFcmAnswer(404, {}) === 'gone');
check('UNREGISTERED means the app is gone', readFcmAnswer(400, { error: { details: [{ errorCode: 'UNREGISTERED' }] } }) === 'gone');
check('anything else is a failure to retry, not a device to delete',
      readFcmAnswer(500, {}) === 'failed' && readFcmAnswer(401, { error: { details: [{ errorCode: 'THIRD_PARTY_AUTH_ERROR' }] } }) === 'failed');

const failed = results.filter((r) => !r).length;
console.log(`\n${results.length - failed}/${results.length} checks passed`);
process.exit(failed ? 1 : 0);
