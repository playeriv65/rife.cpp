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

const cutIn = (all, size, cut = new Clusters()) => {
  const found = [];
  for (let at = 0; at < all.length; at += size) found.push(...cut.push(all.slice(at, at + size)));
  return found;
};
const played = (pieces) =>
  `${execFileSync(ffmpeg, ['-v', 'error', '-f', 'webm', '-i', 'pipe:0', '-map', '0:v', '-f', 'framemd5', '-'], { input: Buffer.concat(pieces) })}`
    .split('\n')
    .filter((line) => /^0,/.test(line))
    .map((line) => line.split(',').at(-1).trim());

test('a film goes on from every key frame, wherever clusters and appends are cut', { skip: !ffmpeg }, () => {
  const pictures = played([film('-an')]);
  assert.equal(pictures.length, 144);
  for (const kind of [byTime, ['-cluster_time_limit', '700'], ['-live', '1', ...byTime]]) {
    const all = film('-c:a', 'libopus', ...kind);
    for (const size of [7, 1000, 65536, all.length]) {
      const [head, ...pieces] = cutIn(all, size);
      assert.ok(head.init);
      assert.equal(pieces.filter((p) => p.init).length, 0);
      for (const [n, piece] of pieces.entries()) if (n) near(piece.start, pieces[n - 1].end);
      near(pieces[0].start, 0);
      near(pieces.at(-1).end, 6);
      const keys = pieces.filter((p) => p.key);
      assert.deepEqual(keys.map((p) => Math.round(p.start)), [0, 2, 4]); // prettier-ignore
      assert.deepEqual(played([head.init, ...pieces.map((p) => p.bytes)]), pictures);
      assert.deepEqual(played([head.init, ...pieces.slice(pieces.indexOf(keys[1])).map((p) => p.bytes)]), pictures.slice(48));
    }
  }
});

test('the pictures of a long cluster are there as they come', { skip: !ffmpeg }, () => {
  const all = film('-an', '-cluster_time_limit', '60000', '-cluster_size_limit', '100000000', '-g', '1000');
  const found = new Clusters().push(all.slice(0, all.length * 0.6));
  assert.equal(found.length, 2);
  assert.ok(found[1].key && found[1].end > 2, `until ${found[1].end}`);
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
