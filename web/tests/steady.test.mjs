import assert from 'node:assert/strict';
import { test } from 'node:test';
import { around, Beat, Moving } from '../dist/steady.js';

test('the even times of a film come back from pictures of the screen', () => {
  for (const rate of [23.976, 24, 25, 29.97, 30, 50]) {
    const beat = new Beat();
    const off = [];
    for (let n = 0; n < 300; ++n) {
      if (n % 37 === 5) continue; // lost
      const at = (Math.ceil((n / rate) * 60 - 1e-6) * 1000) / 60;
      const even = beat.told(at);
      if (n > 100) off.push(even - (1000 * n) / rate);
      if (n > 20 && n % 20 === 7) assert.equal(beat.told(at + 1000 / 60 / 2.5, true), undefined); // a comment moves
    }
    assert.ok(Math.abs(1000 / beat.gap - rate) < 0.01 * rate, `${rate}: ${1000 / beat.gap}`);
    const jumps = off.slice(1).map((x, i) => Math.abs(x - off[i])); // they came with 17
    assert.ok(
      Math.max(...jumps) < (rate < 50 ? 1.5 : 21), // at 50 two frames can be as far apart as one and a lost one
      `${rate}: ${Math.max(...jumps)} ms`,
    );
  }
});

test('a film that was taken for a slower one is found out', () => {
  const beat = new Beat();
  for (let n = 0; n < 20; ++n) beat.told((n * 1000) / 12);
  for (let n = 40; n < 140; ++n) beat.told((n * 1000) / 24, true);
  assert.ok(Math.abs(1000 / beat.gap - 24) < 0.1, `${1000 / beat.gap}`);
});

test('frames that are shown late do not change the rate', () => {
  const beat = new Beat();
  for (let n = 0; n < 200; ++n) beat.told((n * 1000) / 24 + (n % 23 === 9 ? 25 : 0));
  assert.ok(Math.abs(1000 / beat.gap - 24) < 0.2, `${1000 / beat.gap}`);
});

// A page of 1280 x 720 with a film, an advert that moves and a line of text in the film's lower edge
const film = { x: 133, y: 70, width: 853, height: 481 };
const page = (n, { x, y, width, height } = film) => {
  const luma = { data: new Uint8Array(1280 * 720).fill(200), at: 0, stride: 1280, width: 1280, height: 720 };
  const fill = (x0, y0, w, h, value) => {
    for (let r = y0; r < y0 + h; ++r) for (let c = x0; c < x0 + w; ++c) luma.data[r * 1280 + c] = value(c, r);
  };
  fill(x, y, width, height, (c, r) => (c * 7 + r * 13 + n * 29) % 200);
  fill(1020, 100, 240, 200, (c, r) => (c + r + n * 5) % 256);
  return luma;
};
test('the film is the largest thing that moves, to the pixel', () => {
  const moving = new Moving();
  for (let n = 0; n < 25; ++n) moving.take(page(n));
  const found = moving.find();
  for (const [k, by] of Object.entries({ x: 8, y: 8, width: 16, height: 16 })) assert.ok(Math.abs(found[k] - film[k]) <= by, `${k} ${found[k]}`);
  assert.deepEqual(around(found, page(1)), film);
  assert.deepEqual(around({ x: 500, y: 300, width: 90, height: 70 }, page(1)), film); // only something in the middle moves
  const { inside, outside } = moving.take(page(25), film);
  assert.ok(inside > 0.9 && outside < 0.15);
});
test('nothing is found where nothing moves', () => {
  const moving = new Moving();
  for (let n = 0; n < 25; ++n) moving.take(page(1));
  assert.equal(moving.find(), undefined);
});
