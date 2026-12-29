// As fragments.js, for WebM: clusters (RFC 8794, RFC 9559) in the place of fragments
import { join } from './fragments.js';

const ID = {
  ...{ ebml: 0x1a45dfa3, segment: 0x18538067, info: 0x1549a966, scale: 0x2ad7b1, tracks: 0x1654ae6b, track: 0xae, number: 0xd7, kind: 0x83, frame: 0x23e383 },
  ...{ cluster: 0x1f43b675, time: 0xe7, simple: 0xa3, group: 0xa0, block: 0xa1, refers: 0xfb },
};
const TOP = 0x10000000; // the elements of a segment have ids of four bytes, those of a cluster shorter ones
const VIDEO = 1;
// The segment without a length: what follows is not all of it
const ENDLESS = Uint8Array.of(0x18, 0x53, 0x80, 0x67, 0x01, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff);

// The number at a place and how long it is; `whole`: with the mark of its length, as ids are written; undefined: there is more to come
function number(bytes, at, whole) {
  if (at >= bytes.length) return;
  const length = Math.clz32(bytes[at]) - 23;
  if (length > 8) throw new Error('not a WebM');
  if (at + length > bytes.length) return;
  let value = whole ? bytes[at] : bytes[at] & (0xff >> length);
  let open = !whole && value === 0xff >> length; // all bits set: the length is not known
  for (let n = 1; n < length; ++n) {
    value = value * 256 + bytes[at + n];
    open &&= bytes[at + n] === 0xff;
  }
  return { value: open ? Infinity : value, length };
}
function element(bytes, at) {
  const id = number(bytes, at, true);
  const size = id && number(bytes, at + id.length);
  return size && { id: id.value, at, from: at + id.length + size.length, end: at + id.length + size.length + size.value };
}
function* inside(bytes, { from, end }) {
  for (let at = from; at < Math.min(end, bytes.length);) {
    const e = element(bytes, at);
    if (!e) return;
    yield e;
    at = e.end;
  }
}
const uint = (bytes, { from, end }) => bytes.subarray(from, end).reduce((all, b) => all * 256 + b, 0);

const CLUSTER = Uint8Array.of(0x1f, 0x43, 0xb6, 0x75);
// A cluster with these parts alone
function cluster(parts) {
  const size = parts.reduce((sum, p) => sum + p.length, 0);
  return join([CLUSTER, Uint8Array.of(0x10 | (size >>> 24), size >>> 16, size >>> 8, size), ...parts]); // the length in four bytes
}

export class Clusters {
  #rest = new Uint8Array(); // not yet read
  #head = []; // [EBML, Info, Tracks], as they come
  #told = false; // the pieces' head
  #scale = 1e6; // ns
  #track;
  #left = 0; // bytes of the cluster that is being read; Infinity: until something else begins
  #time; // of this cluster: { bytes, ticks }
  #blocks = []; // pictures that no piece has yet: { bytes, start, key }
  #step = 0.04; // s from one picture to the next, where the track does not say it

  // The pieces that these bytes complete: { init: bytes } or { bytes, start, end, key }
  push(bytes) {
    const all = this.#rest.length ? join([this.#rest, bytes]) : bytes;
    const found = [];
    let at = 0;
    for (let e; (e = element(all, at));) {
      if (this.#left && !(this.#left === Infinity && e.id >= TOP)) {
        if (e.end > all.length) break;
        this.#child(all, e);
        this.#left -= e.end - at;
        at = e.end;
        if (this.#left <= 0) (found.push(...this.#pieces()), (this.#left = 0));
        continue;
      }
      if (this.#left) (found.push(...this.#pieces()), (this.#left = 0));
      if (e.id === ID.segment || e.id === ID.cluster) {
        at = e.from;
        if (e.id === ID.cluster) [this.#left, this.#time] = [e.end - e.from, undefined];
        continue;
      }
      if (!(e.end <= all.length)) break;
      this.#take(all.slice(at, e.end), e.id);
      at = e.end;
    }
    this.#rest = all.slice(at);
    found.push(...this.#pieces());
    return found;
  }

  #take(bytes, id) {
    const e = element(bytes, 0);
    if (id === ID.ebml) [this.#head, this.#told, this.#track, this.#scale] = [[bytes], false, undefined, 1e6];
    if (id === ID.info) {
      this.#head.push(bytes);
      for (const c of inside(bytes, e)) if (c.id === ID.scale) this.#scale = uint(bytes, c);
    }
    if (id === ID.tracks) {
      this.#head.push(bytes);
      for (const t of inside(bytes, e)) {
        if (t.id !== ID.track) continue;
        const has = Object.fromEntries([...inside(bytes, t)].map((c) => [c.id, c]));
        if (uint(bytes, has[ID.kind]) !== VIDEO) continue;
        this.#track = { number: uint(bytes, has[ID.number]), frame: has[ID.frame] ? uint(bytes, has[ID.frame]) / 1e9 : undefined };
      }
    }
  }

  // Of a cluster: its time, and the pictures; the sound stays out
  #child(all, e) {
    const bytes = all.slice(e.at, e.end);
    if (e.id === ID.time) this.#time = { bytes, ticks: uint(all, e) };
    if (!this.#track || !this.#time) return;
    const block = (at, isKey) => {
      const track = number(all, at);
      if (track.value !== this.#track.number) return;
      const data = new DataView(all.buffer, all.byteOffset + at + track.length);
      this.#blocks.push({ bytes, start: ((this.#time.ticks + data.getInt16(0)) * this.#scale) / 1e9, key: isKey ?? !!(data.getUint8(2) & 0x80) });
    };
    if (e.id === ID.simple) block(e.from);
    if (e.id !== ID.group) return;
    const parts = [...inside(all, e)];
    const own = parts.find((c) => c.id === ID.block);
    if (own) block(own.from, !parts.some((c) => c.id === ID.refers));
  }

  *#pieces() {
    const blocks = this.#blocks;
    this.#blocks = [];
    if (blocks.length && !this.#told) {
      this.#told = true;
      const [ebml, ...others] = this.#head;
      yield { init: join([ebml, ENDLESS, ...others]) };
    }
    for (let n = 0; n < blocks.length;) {
      let end = n + 1;
      while (end < blocks.length && !blocks[end].key) ++end;
      const last = blocks[end - 1].start;
      if (end - 1 > n) this.#step = last - blocks[end - 2].start;
      yield {
        start: blocks[n].start,
        end: blocks[end]?.start ?? last + (this.#track.frame ?? this.#step),
        key: blocks[n].key,
        bytes: cluster([this.#time.bytes, ...blocks.slice(n, end).map((b) => b.bytes)]),
      };
      n = end;
    }
  }

  // The page begins anew, in the middle of a cluster or not
  reset() {
    this.#rest = new Uint8Array();
    this.#left = 0;
    this.#blocks = [];
  }
}
