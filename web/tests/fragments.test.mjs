import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { test } from 'node:test';
import { Fragments } from '../webview/native/fragments.js';

const ffmpeg = process.env.RIFE_FFMPEG;
const FRAGMENTS = ['-movflags', 'frag_keyframe+empty_moov+default_base_moof'];
const SMALL = ['-frag_duration', '700000', '-movflags', 'empty_moov+default_base_moof']; // not where the key frames are
const film = (...more) =>
  new Uint8Array(
    execFileSync(
      ffmpeg,
      [
        ...['-v', 'error', '-f', 'lavfi', '-i', 'testsrc2=size=320x192:rate=24', '-f', 'lavfi', '-i', 'sine', '-t', '6'],
        ...['-c:v', 'libx264', '-pix_fmt', 'yuv420p', '-g', '48', '-bf', '3', ...more, '-f', 'mp4', 'pipe:1'],
      ],
      { maxBuffer: 1 << 28 },
    ),
  );
const near = (a, b) => assert.ok(Math.abs(a - b) < 0.01, `${a} is not ${b}`);
const cutIn = (all, size, cut = new Fragments()) => {
  const found = [];
  for (let at = 0; at < all.length; at += size) found.push(...cut.push(all.slice(at, at + size)));
  return found;
};
// What a player makes of them: the times of the pictures, and a sum over each
const played = (pieces) =>
  `${execFileSync(ffmpeg, ['-v', 'error', '-f', 'mov', '-i', 'pipe:0', '-map', '0:v', '-f', 'framemd5', '-'], { input: Buffer.concat(pieces) })}`
    .split('\n')
    .filter((line) => /^0,/.test(line))
    .map((line) => line.split(',').at(-1).trim());
const follow = (pieces) => pieces.forEach((piece, n) => n && near(piece.start, pieces[n - 1].end));

test('a film goes on from every key frame, wherever fragments and appends are cut', { skip: !ffmpeg }, () => {
  const pictures = played([film('-an', ...FRAGMENTS)]);
  assert.equal(pictures.length, 144);
  for (const kind of [FRAGMENTS, SMALL, [...FRAGMENTS, '-frag_duration', '100000']]) {
    const all = film('-c:a', 'aac', ...kind);
    for (const size of [7, 1000, 65536, all.length]) {
      const [head, ...pieces] = cutIn(all, size);
      assert.ok(head.init);
      follow(pieces);
      near(pieces.at(-1).end - pieces[0].start, 6);
      const keys = pieces.filter((p) => p.key);
      assert.deepEqual(keys.map((p) => Math.round(p.start - pieces[0].start)), [0, 2, 4]); // prettier-ignore
      assert.deepEqual(played([head.init, ...pieces.map((p) => p.bytes)]), pictures);
      const from = pieces.indexOf(keys[1]);
      assert.deepEqual(played([head.init, ...pieces.slice(from).map((p) => p.bytes)]), pictures.slice(48));
    }
  }
});

test('a film may begin before zero, so that its first picture is seen at zero', { skip: !ffmpeg }, () => {
  const all = film('-an', ...FRAGMENTS);
  const pictures = played([all]);
  const data = new DataView(all.buffer, all.byteOffset);
  const [head, first] = new Fragments().push(all);
  let count = 0;
  for (let at = 0; (at = Buffer.from(all.buffer, all.byteOffset, all.length).indexOf('tfdt', at + 1)) > 0; ++count) {
    assert.equal(all[at + 4], 1); // 64 bits
    data.setBigInt64(at + 8, data.getBigInt64(at + 8) - 1024n);
  }
  assert.equal(count, 3);
  const [, ...pieces] = new Fragments().push(all);
  assert.ok(pieces[0].start < first.start && pieces[0].start > -1, `${pieces[0].start}`);
  follow(pieces);
  assert.deepEqual(played([head.init, ...pieces.map((p) => p.bytes)]), pictures);
});

test('the pictures of a long fragment are there as they come', { skip: !ffmpeg }, () => {
  const all = film('-an', ...FRAGMENTS, '-g', '1000');
  const found = new Fragments().push(all.slice(0, all.length * 0.6));
  assert.equal(found.length, 2);
  assert.equal(found[1].key, true);
  assert.ok(found[1].end > 2, `until ${found[1].end}`);
});

test('nothing comes before the first key frame', { skip: !ffmpeg }, () => {
  const all = film('-an', ...SMALL);
  const [head, ...pieces] = cutIn(all, 5000);
  const later = new Fragments();
  later.push(head.init);
  const middle = pieces.findIndex((p) => !p.key);
  assert.deepEqual(later.push(pieces[middle].bytes), []);
  assert.equal(later.push(pieces.find((p, n) => n > middle && p.key).bytes).length, 1);
});

test('after a reset the rest of a box is forgotten, the track is not', { skip: !ffmpeg }, () => {
  const cut = new Fragments();
  const [, first] = cut.push(film('-an', ...FRAGMENTS));
  cut.push(first.bytes.slice(0, 500));
  cut.reset();
  assert.deepEqual(cut.push(first.bytes), [first]);
});

test('sound alone has no pieces', { skip: !ffmpeg }, () => assert.deepEqual(new Fragments().push(film('-vn', '-c:a', 'aac', ...FRAGMENTS)), []));
test('what is no MP4 is refused', () => assert.throws(() => new Fragments().push(new Uint8Array(64))));
