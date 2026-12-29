import assert from 'node:assert/strict';
import { test } from 'node:test';
import { place } from '../webview/native/parts.js';

const made = (...all) => {
  const parts = [];
  for (const [start, end, name] of all) place(parts, { start, end, name });
  return parts.map(({ start, end, name }) => [start, end, name]);
};

test('a piece that says it ends a picture later than the next one begins stays', () =>
  assert.deepEqual(made([0, 0.2, 'key'], [0.167, 0.6, 'b'], [0.567, 0.7, 'c']), [
    [0, 0.167, 'key'],
    [0.167, 0.567, 'b'],
    [0.567, 0.7, 'c'],
  ]));

test('another quality takes the place of what begins within it', () =>
  assert.deepEqual(made([0, 1, 'a'], [1, 2, 'b'], [2, 3, 'c'], [3, 4, 'd'], [0.999, 3, 'new']), [
    [0, 0.999, 'a'],
    [0.999, 3, 'new'],
    [3, 4, 'd'],
  ]));

test('pieces that come later than what follows them get between', () =>
  assert.deepEqual(
    made([4, 5, 'c'], [0, 1, 'a'], [1, 2, 'b']).map(([, , name]) => name),
    ['a', 'b', 'c'],
  ));
