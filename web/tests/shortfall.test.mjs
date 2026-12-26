import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { shortfall, ShortfallWatch } from '../dist/shortfall.js';

// The same table as for RIFE Kit
for (const { name, says, ...playing } of JSON.parse(readFileSync(new URL('../../app/test/data/shortfall.json', import.meta.url), 'utf8')))
  test(name, () => assert.equal(shortfall(playing) ?? null, says));

test('three bad seconds in a row, not right after a change, and every reason once', () => {
  const watch = new ShortfallWatch();
  const play = (missed) => missed.map((share) => watch.second(share));
  assert.deepEqual(play([1, 1, 1, 0.2, 0.2, 0, 0.2, 0.2, 0.2]), [...Array(8).fill(false), true]);
  assert.deepEqual([watch.says('late'), watch.says('late'), watch.says('level')], [true, false, true]);
  watch.disturbed();
  assert.ok(play([1, 1, 1, 1, 1]).every((now) => !now));
});
