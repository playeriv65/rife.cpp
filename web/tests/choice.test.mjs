import assert from 'node:assert/strict';
import { test } from 'node:test';
import { half, measured, wanted } from '../dist/choice.js';

const size = (lines, smooth, balanced, quality) => ({
  lines,
  items: [],
  presets: [120, 60].map((fps) => ({ fps, smooth, balanced: fps === 60 ? balanced : smooth, quality })),
});
const early = { at: '2026-12-26T10:00:00.000', sizes: [size(1080, '360/3', '360/3', '480/3')] };
const late = { at: '2026-12-26T12:00:00.000', sizes: [size(1080, '360/3', '480/3', '720/3'), size(2160, '480/3', '720/3', '1080/3')] };

test('a preset is what the last test on this device found for the size, and can get faster', () => {
  const kept = { level: 'quality', speed: { 'gpu a': late, 'gpu b': early, 'gpu c': null } };
  assert.equal(wanted(kept, 720), 'max-720/3');
  assert.equal(wanted(kept, 1080), 'max-720/3');
  assert.equal(wanted(kept, 1440), 'max-1080/3');
  assert.equal(wanted(kept, 4320), 'max-1080/3');
  assert.equal(wanted({ ...kept, level: 'smooth' }, 1080), 'max-360/3');
});

test('the presets are those that the times of the test lead to now', () => {
  const items = [{ level: '360/3', gpu_p99_ms: 2.5 }];
  const kept = { level: 'balanced', speed: { a: { at: '1', sizes: [{ ...size(1080, '360/3', '360/3', '480/3'), items }] } } };
  const by = (given) => (assert.deepEqual(given, items), [{ fps: 60, smooth: '360/3', balanced: '720/3', quality: '720/4' }]);
  assert.equal(wanted(kept, 1080, by), 'max-720/3');
  assert.equal(wanted({ ...kept, level: 'all/4' }, 1080, by), 'all/4');
});

test('nothing chosen is the balanced one, as in RIFE Kit', () => {
  assert.equal(wanted({ speed: { a: late } }, 1080), 'max-480/3');
  assert.equal(wanted({}, 1080), 'balanced');
});

test('without a test the engine says what a preset is', () => assert.equal(wanted({ level: 'quality', speed: { a: null } }, 1080), 'quality'));

test('a level by hand stays', () => assert.equal(wanted({ level: 'all/4', speed: { a: late } }, 1080), 'all/4'));

test('the form of the kernels that was the faster one in the last test is used, the one with 16 bits before any', () => {
  const slow = { ...late, forms: { fp16: 10.3, fp32: 5.1 } };
  assert.equal(half({ speed: { a: { ...early, forms: { fp16: 2, fp32: 3 } }, b: slow, c: null } }), false);
  assert.equal(half({ speed: { a: { ...slow, forms: { fp16: 0.9, fp32: 1 } } } }), true);
  assert.equal(half({ speed: { a: late } }), true);
  assert.equal(half({}), true);
});

test('a device counts as measured once there is a test', () => {
  assert.equal(measured({ speed: { a: null, b: late } }), true);
  assert.equal(measured({ speed: { a: null } }), false);
  assert.equal(measured({}), false);
});
