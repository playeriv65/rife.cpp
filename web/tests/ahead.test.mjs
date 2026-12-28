// A run that is begun early is cut into parts, between which the GPU draws (src/rife.ts)
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { parts } from '../dist/rife.js';

const launch = (...groups) => ({ launch: 1, groups });

test('a run is cut into parts of about the same work, in order', () => {
  const steps = [...Array(6).fill(launch(10, 2, 1)), ...Array(3).fill(launch(10, 4, 1))];
  const made = parts(steps, 3);
  assert.deepEqual(made.flat(), steps);
  assert.deepEqual(
    made.map((part) => part.reduce((sum, { groups }) => sum + groups[0] * groups[1] * groups[2], 0)),
    [80, 80, 80],
  );
});

test('a run of fewer launches has fewer parts, and none has none', () => {
  assert.equal(parts([launch(1, 1, 1)], 3).length, 1);
  assert.deepEqual(parts([], 3), []);
});
