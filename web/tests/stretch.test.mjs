import assert from 'node:assert/strict';
import { test } from 'node:test';
import { Stretch } from '../dist/stretch.js';

const RATE = 48000;
const whole = (parts) => Float32Array.from(parts.flatMap((p) => [...p]));
function stretched(sound, times, block = 1024) {
  const stretch = new Stretch(1, RATE, times);
  const parts = [];
  for (let i = 0; i < sound.length; i += block) parts.push(stretch.push([sound.subarray(i, i + block)])[0]);
  parts.push(stretch.end()[0]);
  return whole(parts);
}
const tone = (hertz, seconds) => Float32Array.from({ length: seconds * RATE }, (_, i) => 0.5 * Math.sin((2 * Math.PI * hertz * i) / RATE));
const risings = (s) => s.reduce((n, x, i) => n + (i > 0 && s[i - 1] < 0 && x >= 0), 0);
const loudness = (s) => Math.sqrt(s.reduce((sum, x) => sum + x * x, 0) / s.length);

for (const times of [1.5, 2, 8])
  test(`${times} times as long, with the same pitch and loudness`, () => {
    const made = stretched(tone(440, 1), times);
    assert.equal(made.length, times * RATE);
    const inside = made.subarray(4800, made.length - 9600);
    const hertz = (risings(inside) * RATE) / inside.length;
    assert.ok(Math.abs(hertz - 440) < 4, `${hertz}`);
    assert.ok(Math.abs(loudness(inside) - 0.5 / Math.SQRT2) < 0.01, `${loudness(inside)}`);
  });

test('what happens in the sound happens at its time', () => {
  const sound = new Float32Array(2 * RATE);
  sound.set(tone(1000, 0.2), RATE); // after a second
  const made = stretched(sound, 4);
  const begins = made.findIndex((x) => Math.abs(x) > 0.1) / RATE;
  assert.ok(Math.abs(begins - 4) < 0.03, `${begins}`);
});

test('the channels stay together, whatever the blocks', () => {
  const sound = tone(300, 0.5);
  const both = (...ends) => {
    const stretch = new Stretch(2, RATE, 2);
    const parts = ends.map((end, i) => sound.subarray(ends[i - 1] ?? 0, end)).map((s) => stretch.push([s, s.map((x) => -x)]));
    return [...parts, stretch.end()];
  };
  const [left, right] = [0, 1].map((c) => whole(both(7, 9000, sound.length).map((p) => p[c])));
  assert.ok(left.every((x, i) => x === -right[i]));
  assert.deepEqual(left, whole(both(sound.length).map((p) => p[0])));
});
