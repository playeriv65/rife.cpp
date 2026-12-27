import assert from 'node:assert/strict';
import { test } from 'node:test';
import { clean, Record, siteOf } from '../dist/record.js';

const status = {
  visible: true,
  source: 29.97,
  served: 58.2,
  late: 0.03,
  level: '480/3',
  ms: 7.12,
  p95: 9,
  rate: 60,
  settled: true,
  delay: 0.1,
  missed: 0,
  behind: 0,
  apart: true,
};
const film = { videoWidth: 1920, videoHeight: 1080 };
const playing = { is: 'new', chosen: 'balanced', level: '480/3' };

test('a site has a name and no address', () => {
  assert.equal(siteOf('https://www.example.com/watch?v=secret#x'), 'www.example.com');
  for (const own of ['http://192.168.1.2:8080/films', 'http://[fe80::1]/', 'http://nas/', 'https://films.local/a'])
    assert.equal(siteOf(own), 'a computer nearby');
});

test('messages lose links and the title', () => {
  assert.equal(clean('error: cannot read https://x.org/a?b of My Film, blob:https://x.org/1-2', 'My Film'), 'error: cannot read <link> of <title>, <link>');
});

test('a line for what changes, and one a minute', () => {
  let now = 0;
  const it = new Record('site: x', () => now);
  const lines = () => it.lines;
  for (; now < 5000; now += 500) it.seen({ is: 'preparing', done: now, needed: 9000 }, 'balanced', film);
  assert.equal(lines().length, 1);
  it.heldUp(80);
  it.heldUp(140);
  for (; now < 60_000; now += 500) it.seen(playing, 'balanced', film, { ...status, missed: 12, behind: 4 });
  assert.equal(lines().length, 2);
  assert.equal(
    lines()[1].replace(/^\S+ \S+ /, ''),
    'video: new, film 1920x1080, 29.97 fps, drawn in a worker, chosen balanced, level 480/3, 58.2 of 60 turns per second served, 3% late, since the last line 12 never came and 4 found the GPU at work, 7.1 ms per new frame, P95 9.0, 100 ms behind the film, page held up 2 times, 220 ms together, 140 ms the longest',
  );
  for (; now < 70_000; now += 500) it.seen(playing, 'balanced', film, { ...status, missed: 13, behind: 4 });
  assert.match(lines()[2], /since the last line 1 never came and 0 found/);
  it.heldUp(400);
  assert.match(it.text(), /0 never came and 0 found .*, page held up 1 times, 400 ms together, 400 ms the longest\n$/); // the last seconds too
  assert.equal(it.text().split('\n').length, 6); // the site, four lines, the end
  it.seen({ is: 'failed', message: 'Device lost.' }, 'balanced', film);
  assert.match(lines()[4], /video: failed: Device lost\., film 1920x1080$/);
});

test('what goes back and forth fills nothing', () => {
  let now = 0;
  const it = new Record('site: x', () => now);
  for (let i = 0; i < 600; ++i, now += 500) it.seen(playing, 'balanced', film, { ...status, late: i % 2 ? 0.5 : 0 });
  assert(it.text().split('\n').length < 35);
});
