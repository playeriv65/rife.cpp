import assert from 'node:assert/strict';
import { test } from 'node:test';
import { lightIn } from '../dist/extras.js';

const bytes = (hex) => Uint8Array.from(hex.split(' '), (byte) => parseInt(byte, 16));
// As x265 writes them: MaxCLL and MaxFALL, a mastering display with bytes that keep 0, 0, 1 from appearing, a text, and the start of a picture
const LEVELS = '4e 01 90 04 04 d2 01 41 80';
const DISPLAY = '4e 01 89 18 33 c2 86 c4 1d 4c 0b b8 84 d0 3e 80 3d 13 40 42 00 98 96 80 00 00 03 00 32 80';
const TEXT = '4e 01 05 03 90 89 90 80';
const PICTURE = '26 01 af 1d 80 90';
const HVCC = Uint8Array.from({ length: 23 }, (_, i) => (i === 21 ? 0x0f : 0)); // lengths of four bytes
const behindLengths = (...units) => bytes(units.map((u) => `00 00 00 ${u.split(' ').length.toString(16)} ${u}`).join(' '));
const behindStarts = (...units) => bytes(units.map((u) => `00 00 01 ${u}`).join(' '));

test('the first picture of HEVC says how bright the film is, in files and in streams', () => {
  for (const [units, light] of [
    [[LEVELS, PICTURE], true],
    [[TEXT, DISPLAY, PICTURE], true],
    [[`${DISPLAY.slice(0, -3)} 90 04 04 d2 01 41 80`, PICTURE], true],
    [[TEXT, PICTURE], false],
    [[PICTURE], false],
  ]) {
    assert.equal(lightIn('hevc', behindLengths(...units), HVCC), light);
    assert.equal(lightIn('hevc', behindStarts(...units)), light);
  }
});

test('and that of H.264 and AV1', () => {
  const avcc = Uint8Array.of(1, 100, 0, 40, 0xff);
  assert.equal(lightIn('avc', behindLengths('06 90 04 04 d2 01 41 80', '65 88'), avcc), true);
  assert.equal(lightIn('avc', behindLengths('06 05 01 90 80', '65 88'), avcc), false);
  assert.equal(lightIn('av1', bytes('12 00 2a 06 01 04 d2 01 41 80 32 02 10 00')), true);
  assert.equal(lightIn('av1', bytes('12 00 2a 03 04 00 80 32 02 10 00')), false);
  assert.equal(lightIn('vp9', bytes('82 49 83 42')), false);
});
