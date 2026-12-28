import assert from 'node:assert/strict';
import { test } from 'node:test';
import { extras, lightIn } from '../dist/extras.js';
import { MATROSKA, MP4 } from '../dist/mediabunny.js';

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
    assert.equal(lightIn('hevc', behindLengths(...units), HVCC).light, light);
    assert.equal(lightIn('hevc', behindStarts(...units)).light, light);
  }
});

test('and that of H.264 and AV1', () => {
  const avcc = Uint8Array.of(1, 100, 0, 40, 0xff);
  assert.equal(lightIn('avc', behindLengths('06 90 04 04 d2 01 41 80', '65 88'), avcc).light, true);
  assert.equal(lightIn('avc', behindLengths('06 05 01 90 80', '65 88'), avcc).light, false);
  assert.equal(lightIn('av1', bytes('12 00 2a 06 01 04 d2 01 41 80 32 02 10 00')).light, true);
  assert.equal(lightIn('av1', bytes('12 00 2a 03 04 00 80 32 02 10 00')).light, false);
  assert.equal(lightIn('vp9', bytes('82 49 83 42')).light, false);
});

// tests/test_program.py has the whole messages, and says where they come from
const PLUS = '4e 01 04 09 b5 00 3c 00 01 04 01 40 00 80';
const VISION = { alone: '7c 01 19 08 09 00 40 61 b6 50', beside: '7c 01 19 08 09 08 40 61 36 50' };

test('the first picture says HDR10+ and Dolby Vision', () => {
  const said = (...units) => {
    const { plus, vision } = lightIn('hevc', behindLengths(...units), HVCC);
    return [plus, vision];
  };
  assert.deepEqual(said(PLUS, PICTURE), [true, undefined]);
  assert.deepEqual(said('4e 01 04 09 b5 00 31 47 41 39 34 03 00 80', PICTURE), [false, undefined]); // subtitles for the deaf
  for (const [vision, unit] of Object.entries(VISION)) assert.deepEqual(said(PLUS, PICTURE, unit), [true, vision]);
  const av1 = (hex) => lightIn('av1', bytes(`12 00 2a ${hex} 32 02 10 00`));
  assert.equal(av1('08 04 b5 00 3c 00 01 04 01').plus, true);
  assert.equal(av1('09 04 b5 00 3b 00 00 08 00 37').vision, 'beside');
});

const number = (n, length) => Array.from({ length }, (_, i) => Math.floor(n / 256 ** (length - 1 - i)) % 256);
const letters = (text) => [...text].map((c) => c.charCodeAt(0));
const box = (type, ...inside) => [...number(8 + inside.flat().length, 4), ...letters(type), ...inside.flat()];
const element = (id, ...inside) => [...bytes(id), ...number(0x10000000 + inside.flat().length, 4), ...inside.flat()];
const record = (profile, compatible) => [1, 0, profile << 1, 13, compatible << 4, ...Array(19).fill(0)];

test('the container says which Dolby Vision it is', async (t) => {
  const mp4 = (type, data) => {
    const entry = box('hvc1', Array(78).fill(0), box('hvcC', [1]), data ? box(type, data) : []);
    const table = box('minf', box('stbl', box('stsd', number(1, 8), entry)));
    return box('moov', box('trak', box('mdia', box('hdlr', Array(8).fill(0), letters('vide'), Array(12).fill(0)), table)));
  };
  const matroska = (type, data) => {
    const addition = data ? element('41 e4', element('41 e7', letters(type)), element('41 ed', data)) : [];
    return element('18 53 80 67', element('16 54 ae 6b', element('ae', element('83', [1]), addition)), element('1f 43 b6 75', Array(12).fill(0)));
  };
  let file;
  t.mock.method(globalThis, 'fetch', async (_, { headers }) => {
    const [from, to] = headers.Range.match(/\d+/g).map(Number);
    return from < file.length ? new Response(Uint8Array.from(file.slice(from, to + 1)), { status: 206 }) : new Response(null, { status: 416 });
  });
  for (const [type, data, vision] of [
    ['dvcC', undefined, undefined],
    ['dvcC', record(5, 0), 'alone'],
    ['dvcC', record(7, 6), 'beside'],
    ['dvvC', record(8, 1), 'beside'],
    ['dvvC', record(8, 0).slice(0, 4), 'beside'], // an old one
    ['dvvC', record(10, 0), 'alone'],
    ['dvvC', record(10, 4), 'beside'],
    ['dvwC', record(20, 0), 'alone'],
  ])
    for (const [make, format] of [
      [mp4, MP4],
      [matroska, MATROSKA],
    ]) {
      file = make(type, data);
      assert.equal((await extras('film', format)).vision, vision, `${type} ${data} ${format.name}`);
    }
});
