import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { figures, rateOf, seenOf } from '../dist/figures.js';

for (const { name, fps, seen, new_fps, allowed_ms, lost, ...status } of JSON.parse(
  readFileSync(new URL('../../app/test/data/figures.json', import.meta.url), 'utf8'),
))
  test(`figures: ${name}`, () => {
    const now = figures(status);
    assert.deepEqual([now.fps, now.seen, now.lost], [fps, seen, lost]);
    assert(Math.abs(now.newFps - new_fps) < 1e-3 && Math.abs(now.allowedMs - allowed_ms) < 1e-3);
  });

test('rates as RIFE Kit writes them', () => {
  assert.deepEqual([23.976, 24.01, 29.5, 60].map(rateOf), ['23.98', '24', '29.5', '60']);
  assert.equal(seenOf({ fps: 60, seen: 58 }), '60');
  assert.equal(seenOf({ fps: 60, seen: 44.6 }), '45');
});
