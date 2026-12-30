// The way into WebAssembly; what it computes is tested by tests/test_timeline.py
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { NewRate, value } from '../dist/new_rate.js';

const open = () => NewRate.open(new WebAssembly.Module(readFileSync(new URL('../dist/plan.wasm', import.meta.url))));
const FILM = { num: 24000, den: 1001 };

test('a rate as people write it', async () => {
  const rates = await open();
  assert.deepEqual(rates.rate('60', { fps: FILM, grid: FILM }), { rate: { num: 60, den: 1 }, changes: true });
  assert.deepEqual(rates.rate('2x', { fps: FILM, grid: FILM }), { rate: { num: 48000, den: 1001 }, changes: true });
  assert.equal(rates.rate('23.976', { fps: FILM, grid: FILM }).changes, false);
  assert.equal(rates.rate('24', { fps: FILM, grid: FILM }).changes, true);
  assert.equal(rates.rate('12', { fps: FILM, grid: FILM }).changes, true);
  assert.equal(rates.rate('23.976', { fps: FILM, grid: { num: 90000, den: 1 } }).changes, true); // varying lengths become constant
  assert.throws(() => rates.rate('fast', { fps: FILM, grid: FILM }), /neither a frame rate/);
});

test('film becomes 60 frames per second', async () => {
  const rates = await open();
  rates.begin({ fps: FILM, grid: FILM, tick: 1e-3 }, { num: 60, den: 1 }, 1);
  const seen = [];
  let read = 0;
  for (let n = 0; ; ++n) {
    for (; rates.wants(n); ++read) read < 24 ? rates.add(Math.round((1e3 * read) / value(FILM)) / 1e3) : rates.end();
    const t = rates.at(n);
    if (t === undefined) break;
    seen.push(+(read - 2 + t).toFixed(3));
  }
  assert.deepEqual(seen.slice(0, 6), [0, 0.4, 0.799, 1.199, 1.598, 1.998]);
  assert.equal(seen.length, 61);
  assert.equal(rates.expected(1.001), 60);
});

const table = readFileSync(new URL('../../tests/times.tsv', import.meta.url), 'utf8');
for (const line of table.split('\n').filter((line) => line && !line.startsWith('#'))) {
  const [name, own, fps, times, marks, out] = line.split('\t');
  test(`every picture has its time: ${name}`, async () => {
    const rates = await open();
    const fraction = { num: Number(own), den: 1 };
    rates.begin({ fps: fraction, grid: fraction, tick: 1e-3 }, { num: Number(fps), den: 1 }, 1);
    const film = times.split(' ').map((ms) => ms / 1e3);
    let read = 0;
    const beside = [];
    const seen = out.split(' ').map((_, n) => {
      for (; rates.wants(n); ++read) read < film.length ? rates.add(film[read]) : rates.end();
      const what = read > film.length ? 0 : rates.shown(rates.at(n));
      const a = read > film.length ? film.length - 1 : read - 2;
      const new_ = what === 1 && marks[a] === 'm';
      if (new_) beside.push(rates.beside(n));
      return `${Math.round((n * 1e6) / fps)}=${what === 2 ? a + 1 : a}${new_ ? '+' : ''}`;
    });
    assert.deepEqual(seen, out.split(' '));
    const made = seen.filter((one) => one.endsWith('+')).map((one) => one.split('=')[1]);
    assert.deepEqual(
      beside,
      made.map((one) => Math.min(2, made.filter((other) => other === one).length)),
    );
  });
}

test('a time that is rounded to just before a frame is not the end', async () => {
  const rates = await open();
  rates.begin({ fps: FILM, grid: FILM, tick: 1e-3 }, FILM, 3);
  let read = 0;
  let n = 0;
  for (; ; ++n) {
    for (; rates.wants(n); ++read) read < 24 ? rates.add(0.4 + read / value(FILM)) : rates.end();
    if (rates.at(n) === undefined) break;
  }
  assert.equal(n, 72);
});
