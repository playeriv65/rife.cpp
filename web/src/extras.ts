// Whether a file has subtitles, chapters and HDR metadata, which Mediabunny does not tell. Only the places in which mp4 and Matroska list them are read, and the
// first picture.
import { IsobmffInputFormat, MatroskaInputFormat, type InputFormat, type VideoCodec } from './mediabunny.js';

export interface Extras {
  subtitles: boolean;
  chapters: boolean;
  light: boolean; // mastering display or MaxCLL and MaxFALL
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
  if (!moov) return { subtitles: false, chapters: false, light: false };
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
  const light = kinds.some((b) => boxes(d, b.at + 78, b.end).some(({ type }) => ['mdcv', 'clli', 'SmDm', 'CoLL'].includes(type)));
  return { subtitles: texts.some((t) => !chapters.has(id(t))), chapters: chapters.size > 0 || inside(top, 'udta', 'chpl').length > 0, light };
}

const SEGMENT = 0x18538067;
const CLUSTER = 0x1f43b675;
const TRACKS = 0x1654ae6b;
const ENTRY = 0xae;
const TRACK_TYPE = 0x83;
const VIDEO = 0xe0;
const COLOUR = 0x55b0;
const LIGHT = [0x55bc, 0x55bd, 0x55d0]; // MaxCLL, MaxFALL, MasteringMetadata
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
  const found = { subtitles: false, chapters: false, light: false };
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
  return { subtitles: false, chapters: false, light: false };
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

// Types of the messages in a unit of additional information
function messages(unit: Uint8Array, header: number): number[] {
  const d = unit.filter((byte, i) => !(byte === 3 && i > 1 && !unit[i - 1] && !unit[i - 2])); // those only keep 0, 0, 1 from appearing
  const all: number[] = [];
  for (let at = header; at + 2 < d.length;) {
    const number = () => {
      let sum = 0;
      while (d[at] === 255) sum += d[at++];
      return sum + d[at++];
    };
    all.push(number());
    const size = number();
    at += size;
  }
  return all;
}

// Types of the metadata in the data of an AV1 picture
function metadata(d: Uint8Array): number[] {
  const all: number[] = [];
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
    if (((head >> 3) & 15) === 5) all.push(d[at]);
    at += size;
  }
  return all;
}

// The same as `light`, in the first picture: most files have it only there. `description`: of WebCodecs
export function lightIn(codec: VideoCodec, picture: Uint8Array, description?: Uint8Array): boolean {
  if (codec === 'av1') return metadata(picture).some((type) => type === 1 || type === 2);
  if (codec !== 'avc' && codec !== 'hevc') return false;
  const [kind, header, lengths] = codec === 'hevc' ? [(byte: number) => (byte >> 1) & 63, 2, 21] : [(byte: number) => byte & 31, 1, 4];
  return units(picture, description ? (description[lengths] & 3) + 1 : 0)
    .filter((unit) => kind(unit[0]) === (codec === 'hevc' ? 39 : 6))
    .some((unit) => messages(unit, header).some((type) => type === 137 || type === 144));
}
