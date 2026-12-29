import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { test } from 'node:test';
import { Clusters } from '../webview/native/clusters.js';

const ffmpeg = process.env.RIFE_FFMPEG;
const film = (...more) =>
  new Uint8Array(
    execFileSync(
      ffmpeg,
      [
        ...['-v', 'error', '-f', 'lavfi', '-i', 'testsrc2=size=320x192:rate=24', '-f', 'lavfi', '-i', 'sine', '-t', '6'],
        ...['-c:v', 'libvpx-vp9', '-deadline', 'realtime', '-cpu-used', '8', '-pix_fmt', 'yuv420p', '-g', '48', ...more, '-f', 'webm', 'pipe:1'],
      ],
      { maxBuffer: 1 << 28 },
    ),
  );
const near = (a, b) => assert.ok(Math.abs(a - b) < 0.1, `${a} is not ${b}`);
const byTime = ['-cluster_time_limit', '2000'];

test('appends of a WebM that are cut anywhere give the same pieces', { skip: !ffmpeg }, () => {
  const all = film('-c:a', 'libopus', ...byTime);
  const whole = new Clusters().push(all);
  assert.ok(whole[0].init);
  const pieces = whole.slice(1);
  assert.equal(pieces.filter((p) => p.init).length, 0);
  near(pieces[0].start, 0);
  near(pieces.at(-1).end, 6);
  for (const [n, piece] of pieces.entries()) if (n) near(piece.start, pieces[n - 1].end);
  assert.equal(pieces[0].key, true);
  for (const size of [7, 1000, 65536]) {
    const cut = new Clusters();
    const found = [];
    for (let at = 0; at < all.length; at += size) found.push(...cut.push(all.slice(at, at + size)));
    assert.deepEqual(found, whole);
  }
});

test('the head and any cluster with a key frame are a film of their own', { skip: !ffmpeg }, () => {
  const [head, ...pieces] = new Clusters().push(film('-an', ...byTime));
  const from = pieces.findIndex((p, n) => n && p.key);
  assert.ok(from > 0);
  const input = Buffer.concat([head.init, ...pieces.slice(from).map((p) => p.bytes)]);
  const count = execFileSync(ffmpeg, ['-v', 'error', '-f', 'webm', '-i', 'pipe:0', '-f', 'framehash', '-'], { input });
  const frames = `${count}`.split('\n').filter((line) => /^0,/.test(line)).length;
  near(frames / 24, 6 - pieces[from].start);
});

test('a live stream has clusters without a length', { skip: !ffmpeg }, () => {
  const all = film('-an', '-live', '1', ...byTime);
  const found = new Clusters().push(all).slice(1);
  assert.ok(found.length >= 2);
  near(found[0].start, 0);
  near(found[1].start, found[0].end);
});

test('after a reset a cluster can follow at once', { skip: !ffmpeg }, () => {
  const cut = new Clusters();
  const [, first] = cut.push(film('-an', ...byTime));
  cut.push(first.bytes.slice(0, 500));
  cut.reset();
  assert.deepEqual(cut.push(first.bytes), [first]);
});

test('sound alone has no pieces', { skip: !ffmpeg }, () => assert.deepEqual(new Clusters().push(film('-vn', '-c:a', 'libopus')), []));
test('what is no WebM is refused', () => assert.throws(() => new Clusters().push(new Uint8Array(64))));
