// Fails if any field in docs/store-listing/listing-text.md is over its store's limit.
//
//   node scripts/check-store-text.mjs
//
// Each field is marked in the file with <!-- field: NAME max=N --> followed by
// a fenced block; the block's text is what gets pasted, and what is counted.
// Characters are counted as the stores count them: Unicode code points, so an
// Arabic letter is one, as is an emoji or a dash.
import { readFileSync } from 'node:fs';

const file = new URL('../docs/store-listing/listing-text.md', import.meta.url);
const text = readFileSync(file, 'utf8');
const re = /<!-- field: (\S+) max=(\d+) -->[\s\S]*?```\n([\s\S]*?)\n```/g;

let failed = 0;
let seen = 0;
for (const [, name, max, body] of text.matchAll(re)) {
  seen += 1;
  const length = [...body].length;
  const over = length > Number(max);
  // Apple keywords: commas separate, and a space after one is wasted characters.
  const spaced = name.startsWith('apple.keywords') && /, /.test(body);
  if (over || spaced) failed += 1;
  console.log(`${over || spaced ? 'FAIL' : 'PASS'}  ${name.padEnd(22)} ${String(length).padStart(4)} / ${max}${spaced ? '  (space after a comma)' : ''}`);
}
if (seen === 0) { console.log('FAIL  no fields found'); process.exit(1); }
console.log(`\n${seen - failed}/${seen} fields within their limits`);
process.exit(failed ? 1 : 0);
