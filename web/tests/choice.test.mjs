import assert from 'node:assert/strict';
import { test } from 'node:test';
import { measured, wanted } from '../dist/choice.js';

const size = (lines, smooth, balanced, quality) => ({
  lines,
  items: [],
  presets: [120, 60].map((fps) => ({ fps, smooth, balanced: fps === 60 ? balanced : smooth, quality })),
});
const early = { at: '2026-12-26T10:00:00.000', sizes: [size(1080, '360-4', '360-4', '480-4')] };
const late = { at: '2026-12-26T12:00:00.000', sizes: [size(1080, '360-4', '480-4', '720-4'), size(2160, '480-4', '720-4', '1080-4')] };

test('a preset is what the last test on this device found for the size, and can get faster', () => {
  const kept = { level: 'quality', speed: { 'gpu a': late, 'gpu b': early, 'gpu c': null } };
  assert.equal(wanted(kept, 720), 'max-720-4');
  assert.equal(wanted(kept, 1080), 'max-720-4');
  assert.equal(wanted(kept, 1440), 'max-1080-4');
  assert.equal(wanted(kept, 4320), 'max-1080-4');
  assert.equal(wanted({ ...kept, level: 'smooth' }, 1080), 'max-360-4');
});

test('the presets are those that the times of the test lead to now', () => {
  const items = [{ level: '360-4', gpu_p99_ms: 2.5 }];
  const kept = { level: 'balanced', speed: { a: { at: '1', sizes: [{ ...size(1080, '360-4', '360-4', '480-4'), items }] } } };
  const by = (given) => (assert.deepEqual(given, items), [{ fps: 60, smooth: '360-4', balanced: '720-4', quality: '720-5' }]);
  assert.equal(wanted(kept, 1080, by), 'max-720-4');
  assert.equal(wanted({ ...kept, level: 'full-5' }, 1080, by), 'full-5');
});

test('a whole picture timed at 1080 lines has the name of the playing frame', () => {
  const items = [{ level: '1080-5', gpu_p99_ms: 2.5 }];
  const kept = { speed: { a: { at: '1', sizes: [{ lines: 1080, items }] } } };
  const by = ([item]) => [{ fps: 60, balanced: item.level }];
  assert.equal(wanted(kept, 800, by), 'max-800-5');
  assert.equal(wanted(kept, 1080, by), 'max-1080-5');
});

test('nothing chosen is the balanced one, as in RIFE Kit', () => {
  assert.equal(wanted({ speed: { a: late } }, 1080), 'max-480-4');
  assert.equal(wanted({}, 1080), 'balanced');
});

test('without a test the engine says what a preset is', () => assert.equal(wanted({ level: 'quality', speed: { a: null } }, 1080), 'quality'));

test('a level by hand stays', () => assert.equal(wanted({ level: 'full-5', speed: { a: late } }, 1080), 'full-5'));

test('a device counts as measured once there is a test', () => {
  assert.equal(measured({ speed: { a: null, b: late } }), true);
  assert.equal(measured({ speed: { a: null } }), false);
  assert.equal(measured({}), false);
});
