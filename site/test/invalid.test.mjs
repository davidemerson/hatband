import { test } from 'node:test';
import assert from 'node:assert/strict';
import { CardError, cardFromMap, hb1DecodeURL } from '../src/hb1.js';
import { invalidFile, taggedValue, throwsCode, vector } from './helpers.mjs';

/* spec/vectors/invalid.json, read by Packages/HatbandCore too.
 *
 * The positive vectors were always shared; the negative ones were two
 * hand-written lists that had already drifted — fifteen cases in Swift against
 * twenty-four here. Divergence between the two implementations is the one
 * failure this project cannot see from inside either of them, and it is not
 * hypothetical: the app and this page disagreed about punycode hosts for two
 * versions while both suites passed. */
test('every invalid vector is refused with the named error', () => {
  assert.equal(invalidFile.format, 'HB1');
  assert.ok(invalidFile.cases.length >= 29, 'the catalogue shrank');

  const base = hb1DecodeURL(vector(invalidFile.base).url);
  const seen = new Set();
  for (const entry of invalidFile.cases) {
    assert.ok(!seen.has(entry.name), `two cases named ${entry.name}`);
    seen.add(entry.name);

    const map = new Map(base);
    for (const [key, value] of Object.entries(entry.set ?? {})) {
      map.set(Number(key), taggedValue(value));
    }
    for (const key of entry.remove ?? []) map.delete(key);

    const extra = {};
    if (entry.key !== undefined) extra.key = entry.key;
    if (entry.expected !== undefined) extra.expected = entry.expected;
    if (entry.actual !== undefined) extra.actual = entry.actual;
    throwsCode(() => cardFromMap(map), CardError, entry.error, extra);
  }
});
