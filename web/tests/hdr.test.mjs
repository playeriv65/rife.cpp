// Which matrix a browser has made RGB with, from pictures whose codes are known
import assert from 'node:assert/strict';
import test from 'node:test';
import { matrixOf, PATCHES } from '../dist/hdr.js';

const rgb = (kr, kb, change = (c) => c) =>
  PATCHES.map(([Y, U, V]) => {
    const [y, u, v] = [(Y - 64) / 876, (U - 512) / 896, (V - 512) / 896];
    const [r, b] = [y + 2 * (1 - kr) * v, y + 2 * (1 - kb) * u];
    return [r, (y - kr * r - kb * b) / (1 - kr - kb), b].map(change);
  });

for (const matrix of [
  [0.2627, 0.0593],
  [0.2126, 0.0722],
  [0.299, 0.114],
])
  test(`RGB of ${matrix}, also with 8 bits`, () => {
    assert.deepEqual(matrixOf(rgb(...matrix)), matrix);
    assert.deepEqual(matrixOf(rgb(...matrix, (c) => Math.round(c * 255) / 255)), matrix);
  });

test('mapped to SDR, or in limited range: none', () => {
  assert.equal(matrixOf(rgb(0.2627, 0.0593, (c) => Math.min(1, c * 1.3))), undefined);
  assert.equal(matrixOf(rgb(0.2627, 0.0593, (c) => (16 + 219 * c) / 255)), undefined);
});
