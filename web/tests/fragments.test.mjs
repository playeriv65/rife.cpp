import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { test } from 'node:test';
import { Fragments } from '../webview/native/fragments.js';

const ffmpeg = process.env.RIFE_FFMPEG;
const film = (...more) =>
  new Uint8Array(
    execFileSync(
      ffmpeg,
      [
        ...[
          '-v',
          'error',
          '-f',
          'lavfi',
          '-i',
          'testsrc2=size=320x192:rate=24',
          '-f',
          'lavfi',
          '-i',
          'sine',
          '-t',
          '6',
          '-c:v',
          'libx264',
          '-pix_fmt',
          'yuv420p',
          '-g',
          '48',
          ...more,
        ],
        ...['-movflags', 'frag_keyframe+empty_moov+default_base_moof', '-f', 'mp4', 'pipe:1'],
      ],
      { maxBuffer: 1 << 28 },
    ),
  );
const near = (a, b) => assert.ok(Math.abs(a - b) < 0.1, `${a} is not ${b}`);

test('appends that are cut anywhere give the same pieces', { skip: !ffmpeg }, () => {
  const all = film('-c:a', 'aac');
  const whole = new Fragments().push(all);
  assert.ok(whole[0].init);
  const [a, b, c] = whole.slice(1);
  assert.equal(whole.length, 4);
  for (const [n, piece] of [a, b, c].entries()) {
    near(piece.start, 2 * n);
    near(piece.end, 2 * n + 2);
    assert.equal(piece.key, true);
  }
  for (const size of [7, 1000, 65536]) {
    const cut = new Fragments();
    const found = [];
    for (let at = 0; at < all.length; at += size) found.push(...cut.push(all.slice(at, at + size)));
    assert.deepEqual(found, whole);
  }
});

test('a fragment that no player can begin with says so', { skip: !ffmpeg }, () => {
  const found = new Fragments().push(film('-an', '-frag_duration', '1000000')).slice(1);
  assert.deepEqual([...new Set(found.map((p) => p.key))].sort(), [false, true]);
});

test('after a reset the rest of a box is forgotten, the track is not', { skip: !ffmpeg }, () => {
  const all = film('-an');
  const cut = new Fragments();
  const [, first] = cut.push(all);
  cut.push(first.bytes.slice(0, 500));
  cut.reset();
  assert.deepEqual(cut.push(first.bytes), [first]);
});

test('sound alone has no pieces', { skip: !ffmpeg }, () => assert.deepEqual(new Fragments().push(film('-vn', '-c:a', 'aac')), []));
