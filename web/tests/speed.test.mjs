import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { start } from '../dist/plan.js';
import { SpeedTest } from '../dist/speed.js';

const wasm = await start(await WebAssembly.compile(readFileSync(new URL('../dist/plan.wasm', import.meta.url))));

// Does one thing after the other; after a pause its clock rises for half a second
function pretendGpu(tells) {
  let [free, since] = [0, 0];
  return async () => {
    const now = performance.now();
    if (now - free > 1000) since = now;
    const ms = Math.max(now, free) - since < 500 ? 12 : 2;
    free = Math.max(now, free) + ms;
    await new Promise((done) => setTimeout(done, free - now));
    return tells ? ms : 0;
  };
}

test('times of a GPU whose clock still rises do not count', async () => {
  const work = pretendGpu(true);
  const speed = new SpeedTest(wasm, true);
  const times = await speed.times(work, 250);
  assert(times.length > 100 && speed.settled);
  assert.equal(Math.max(...times), 2);
  await new Promise((done) => setTimeout(done, 1100)); // kernels are compiled
  assert.equal(Math.max(...(await speed.times(work, 250))), 2);
});

test('nor where the browser tells no times of the GPU', async () => {
  const times = await new SpeedTest(wasm, true).times(pretendGpu(false), 250);
  assert(times.reduce((x, y) => x + y) / times.length < 4);
});

test('a test that is ended ends', async () => {
  await assert.rejects(new SpeedTest(wasm, true).times(pretendGpu(true), 250, AbortSignal.timeout(100)), { name: 'TimeoutError' });
});
