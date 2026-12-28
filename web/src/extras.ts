// Whether a file has subtitles, chapters and data about its light, which Mediabunny does not tell. Only the places in which mp4 and Matroska list them are read, and the
// first picture.
import { IsobmffInputFormat, MatroskaInputFormat, type InputFormat, type VideoCodec } from './mediabunny.js';

export interface Light {
  light: boolean; // mastering display or MaxCLL and MaxFALL
  plus: boolean; // HDR10+
  // Dolby Vision. beside: with a picture that others show as HDR10, HLG or SDR; alone: the picture has colours of its own and is wrong without the data
  vision?: 'beside' | 'alone';
}
export interface Extras extends Light {
  subtitles: boolean;
  chapters: boolean;
}
const NOTHING: Extras = { subtitles: false, chapters: false, light: false, plus: false };

const RECORDS = ['dvcC', 'dvvC', 'dvwC'];
// The record of Dolby Vision in a container, at `at`. As `probe` in cli/media.cpp: before profile 10 a missing compatibility can also mean an old record
function visionOf(d: DataView, at: number, end: number): 'beside' | 'alone' {
  const profile = d.getUint8(at + 2) >> 1;
  const compatible = end - at > 4 && d.getUint8(at + 4) >> 4 > 0;
  return profile === 5 || (profile >= 10 && !compatible) ? 'alone' : 'beside';
}

type Read = (at: number, bytes: number) => Promise<DataView<ArrayBuffer>>; // less at the end of the file

const word = (d: DataView, at: number) => String.fromCharCode(...[0, 1, 2, 3].map((i) => d.getUint8(at + i)));

interface Box {
  type: string;
  at: number; // of what it holds
  end: number;
}
function box(d: DataView, at: number, offset: number, end: number): Box {
  const long = d.getUint32(at) === 1;
  const size = long ? Number(d.getBigUint64(at + 8)) : d.getUint32(at) || end - offset;
  if (size < 8) throw new Error('a damaged box');
  return { type: word(d, at + 4), at: offset + (long ? 16 : 8), end: offset + size };
}
function boxes(d: DataView, from: number, end: number): Box[] {
  const all: Box[] = [];
  for (let at = from; at + 8 <= end; at = all[all.length - 1].end) all.push(box(d, at, at, end));
  return all;
}

async function mp4(read: Read): Promise<Extras> {
  let moov: DataView | undefined;
  for (let at = 0; !moov;) {
    const head = await read(at, 16);
    if (head.byteLength < 16) break;
    const b = box(head, 0, at, Infinity);
    if (b.type === 'moov') moov = await read(b.at, b.end - b.at);
    at = b.end;
  }
  if (!moov) return NOTHING;
  const d = moov;
  const inside = (of: Box[], ...path: string[]): Box[] =>
    path.reduce((all, type, i) => all.filter((b) => b.type === type).flatMap((b) => (i < path.length - 1 ? boxes(d, b.at, b.end) : [b])), of);
  const top = boxes(d, 0, d.byteLength);
  const tracks = top.filter((b) => b.type === 'trak').map((b) => boxes(d, b.at, b.end));
  // Chapters are a track of texts that others refer to, or a list of Nero's
  const chapters = new Set(tracks.flatMap((t) => inside(t, 'tref', 'chap')).map((b) => d.getUint32(b.at)));
  const id = (t: Box[]) => inside(t, 'tkhd').map((b) => d.getUint32(b.at + (d.getUint8(b.at) ? 20 : 12)))[0];
  const texts = tracks.filter((t) => inside(t, 'mdia', 'hdlr').some((b) => ['sbtl', 'subt', 'text', 'clcp'].includes(word(d, b.at + 8))));
  // Behind the fields that all kinds of pictures have
  const pictures = tracks.filter((t) => inside(t, 'mdia', 'hdlr').some((b) => word(d, b.at + 8) === 'vide'));
  const kinds = pictures.flatMap((t) => inside(t, 'mdia', 'minf', 'stbl', 'stsd')).flatMap((b) => boxes(d, b.at + 8, b.end));
  const about = kinds.flatMap((b) => boxes(d, b.at + 78, b.end));
  const record = about.find(({ type }) => RECORDS.includes(type));
  return {
    subtitles: texts.some((t) => !chapters.has(id(t))),
    chapters: chapters.size > 0 || inside(top, 'udta', 'chpl').length > 0,
    light: about.some(({ type }) => ['mdcv', 'clli', 'SmDm', 'CoLL'].includes(type)),
    plus: false, // only the pictures say it
    vision: record && visionOf(d, record.at, record.end),
  };
}

const SEGMENT = 0x18538067;
const CLUSTER = 0x1f43b675;
const TRACKS = 0x1654ae6b;
const ENTRY = 0xae;
const TRACK_TYPE = 0x83;
const VIDEO = 0xe0;
const COLOUR = 0x55b0;
const LIGHT = [0x55bc, 0x55bd, 0x55d0]; // MaxCLL, MaxFALL, MasteringMetadata
const ADDITION = 0x41e4; // BlockAdditionMapping, with BlockAddIDType and BlockAddIDExtraData
const ADDITION_TYPE = 0x41e7;
const ADDITION_DATA = 0x41ed;
const CHAPTERS = 0x1043a770;
const SEEK_HEAD = 0x114d9b74;
const SEEK = 0x4dbb;
const SEEK_ID = 0x53ab;

interface Element {
  id: number;
  at: number;
  end: number; // Infinity: it does not say
}
function element(d: DataView, at: number, offset: number): Element {
  const idBytes = Math.clz32(d.getUint8(at)) - 23;
  let id = 0;
  for (let i = 0; i < idBytes; ++i) id = id * 256 + d.getUint8(at + i);
  const first = d.getUint8(at + idBytes);
  const sizeBytes = Math.clz32(first) - 23;
  let size = first - (256 >> sizeBytes);
  let unknown = size === (256 >> sizeBytes) - 1;
  for (let i = 1; i < sizeBytes; ++i) {
    const byte = d.getUint8(at + idBytes + i);
    size = size * 256 + byte;
    unknown &&= byte === 255;
  }
  const inside = offset + idBytes + sizeBytes;
  return { id, at: inside, end: unknown ? Infinity : inside + size };
}
function elements(d: DataView, id: number, from = 0, end = d.byteLength): Element[] {
  const all: Element[] = [];
  for (let at = from; at < end; at = all[all.length - 1].end) all.push(element(d, at, at));
  return all.filter((e) => e.id === id);
}

async function matroska(read: Read): Promise<Extras> {
  const found = { ...NOTHING };
  for (let at = 0; ;) {
    const head = await read(at, 12);
    if (head.byteLength < 12) return found;
    const e = element(head, 0, at);
    if (e.id === CLUSTER) return found; // what comes behind the pictures is named in front of them
    if (e.id === CHAPTERS) found.chapters = true;
    if (e.id === TRACKS || e.id === SEEK_HEAD) {
      const d = await read(e.at, e.end - e.at);
      const number = (n: Element) => Array.from({ length: n.end - n.at }, (_, i) => d.getUint8(n.at + i)).reduce((sum, byte) => sum * 256 + byte, 0);
      const values = (outer: number, inner: number) => elements(d, outer).flatMap((o) => elements(d, inner, o.at, o.end).map(number));
      if (e.id === TRACKS) {
        found.subtitles = values(ENTRY, TRACK_TYPE).includes(17);
        const colours = [VIDEO, COLOUR].reduce((all, id) => all.flatMap((o) => elements(d, id, o.at, o.end)), elements(d, ENTRY));
        for (const a of elements(d, ENTRY).flatMap((o) => elements(d, ADDITION, o.at, o.end))) {
          const [type] = elements(d, ADDITION_TYPE, a.at, a.end);
          const [data] = elements(d, ADDITION_DATA, a.at, a.end);
          if (type && data && RECORDS.includes(word(d, type.end - 4))) found.vision = visionOf(d, data.at, data.end);
        }
        found.light = colours.some((c) => LIGHT.some((id) => elements(d, id, c.at, c.end).length > 0));
      } else found.chapters ||= values(SEEK, SEEK_ID).includes(CHAPTERS);
    }
    at = e.id === SEGMENT ? e.at : e.end;
  }
}

export async function extras(url: string, format: InputFormat): Promise<Extras> {
  const read: Read = async (at, bytes) => {
    const answer = await fetch(url, { headers: { Range: `bytes=${at}-${at + bytes - 1}` } });
    if (answer.status === 416) return new DataView(new ArrayBuffer(0)); // behind the end
    if (answer.status !== 206) throw new Error(`no part of the file: ${answer.status}`);
    return new DataView(await answer.arrayBuffer());
  };
  if (format instanceof IsobmffInputFormat) return mp4(read);
  if (format instanceof MatroskaInputFormat) return matroska(read);
  return NOTHING;
}

// Units of H.264 and HEVC, each behind its length in so many bytes; 0: behind 0, 0, 1
function units(d: Uint8Array, lengthBytes: number): Uint8Array[] {
  const all: Uint8Array[] = [];
  if (lengthBytes) {
    for (let at = 0; at + lengthBytes < d.length;) {
      const size = d.subarray(at, (at += lengthBytes)).reduce((sum, byte) => sum * 256 + byte, 0);
      all.push(d.subarray(at, (at += size)));
    }
    return all;
  }
  const starts: number[] = [];
  for (let i = 3; i < d.length; ++i) if (d[i - 1] === 1 && !d[i - 2] && !d[i - 3]) starts.push(i);
  return starts.map((from, i) => d.subarray(from, starts[i + 1] - 3 || d.length));
}

interface Message {
  type: number;
  data: Uint8Array;
}

// The messages in a unit of additional information
function messages(unit: Uint8Array, header: number): Message[] {
  const d = unit.filter((byte, i) => !(byte === 3 && i > 1 && !unit[i - 1] && !unit[i - 2])); // those only keep 0, 0, 1 from appearing
  const all: Message[] = [];
  for (let at = header; at + 2 < d.length;) {
    const number = () => {
      let sum = 0;
      while (d[at] === 255) sum += d[at++];
      return sum + d[at++];
    };
    const type = number();
    const size = number();
    all.push({ type, data: d.subarray(at, (at += size)) });
  }
  return all;
}

// The metadata in the data of an AV1 picture
function metadata(d: Uint8Array): Message[] {
  const all: Message[] = [];
  for (let at = 0; at < d.length;) {
    const head = d[at];
    at += head & 4 ? 2 : 1;
    let size = d.length - at;
    if (head & 2) {
      size = 0;
      for (let shift = 0, more = true; more; shift += 7) {
        size += (d[at] & 127) * 2 ** shift;
        more = d[at++] > 127;
      }
    }
    if (((head >> 3) & 15) === 5) all.push({ type: d[at], data: d.subarray(at + 1, at + size) });
    at += size;
  }
  return all;
}

// How the messages of a maker begin (ITU-T T.35): the United States, the maker, and what it is
const PLUS = [0xb5, 0, 0x3c, 0, 1, 4]; // SMPTE ST 2094-40
const VISION = [0xb5, 0, 0x3b, 0, 0, 8, 0];
const starts = (d: Uint8Array, with_: number[]) => with_.every((byte, i) => d[i] === byte);

// What the first picture says: most files have it only there. `description`: of WebCodecs
export function lightIn(codec: VideoCodec, picture: Uint8Array, description?: Uint8Array): Light {
  if (codec === 'av1') {
    const all = metadata(picture);
    const makers = all.filter(({ type }) => type === 4);
    return {
      light: all.some(({ type }) => type === 1 || type === 2),
      plus: makers.some(({ data }) => starts(data, PLUS)),
      vision: makers.some(({ data }) => starts(data, VISION)) ? 'beside' : undefined,
    };
  }
  if (codec !== 'avc' && codec !== 'hevc') return { light: false, plus: false };
  const hevc = codec === 'hevc';
  const kind = (unit: Uint8Array) => (hevc ? (unit[0] >> 1) & 63 : unit[0] & 31);
  const all = units(picture, description ? (description[hevc ? 21 : 4] & 3) + 1 : 0);
  const said = all.filter((unit) => kind(unit) === (hevc ? 39 : 6)).flatMap((unit) => messages(unit, hevc ? 2 : 1));
  // Behind the header and a byte 0x19: 6 bits of type, 11 of format, 4 of the profile, which is 0 for colours of its own
  const vision = hevc && all.find((unit) => kind(unit) === 62 && unit[2] === 0x19);
  return {
    light: said.some(({ type }) => type === 137 || type === 144),
    plus: said.some(({ type, data }) => type === 4 && starts(data, PLUS)),
    vision: vision ? ((vision[5] >> 3) & 15 ? 'beside' : 'alone') : undefined,
  };
}
