// As fragments.js, for WebM: clusters (RFC 8794, RFC 9559) in the place of fragments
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

export class Clusters {
  #rest = new Uint8Array();
  #head; // [EBML, Info, Tracks], as they come
  #told = false; // the pieces' head
  #scale = 1e6; // ns
  #track;

  // The pieces that these bytes complete: { init: bytes } or { bytes, start, end, key }
  push(more) {
    const all = new Uint8Array(this.#rest.length + more.length);
    all.set(this.#rest);
    all.set(more, this.#rest.length);
    const found = [];
    let at = 0;
    for (;;) {
      const e = element(all, at);
      if (!e) break;
      if (e.id === ID.segment) {
        at = e.from;
        continue;
      }
      const end = e.end === Infinity ? this.#end(all, e) : e.end;
      if (!(end <= all.length)) break;
      found.push(...this.#take(all.slice(at, end), e.id));
      at = end;
    }
    this.#rest = all.slice(at);
    return found;
  }

  // Of a cluster without a length: where the next one begins
  #end(all, e) {
    for (const child of inside(all, e)) if (child.id >= TOP) return child.at;
  }

  #take(bytes, id) {
    const e = element(bytes, 0);
    if (id === ID.ebml) [this.#head, this.#told, this.#track, this.#scale] = [[bytes], false, undefined, 1e6];
    if (id === ID.info) {
      this.#head?.push(bytes);
      for (const c of inside(bytes, e)) if (c.id === ID.scale) this.#scale = uint(bytes, c);
    }
    if (id === ID.tracks) {
      this.#head?.push(bytes);
      for (const t of inside(bytes, e)) {
        if (t.id !== ID.track) continue;
        const has = Object.fromEntries([...inside(bytes, t)].map((c) => [c.id, c]));
        if (uint(bytes, has[ID.kind]) !== VIDEO) continue;
        this.#track = { number: uint(bytes, has[ID.number]), frame: has[ID.frame] ? uint(bytes, has[ID.frame]) / 1e9 : undefined };
      }
    }
    if (id !== ID.cluster || !this.#track) return [];
    const found = [];
    if (!this.#told) {
      this.#told = true;
      const [ebml, ...others] = this.#head;
      found.push({ init: new Uint8Array([ebml, ENDLESS, ...others].flatMap((part) => [...part])) });
    }
    const when = this.#times(bytes, e);
    return when ? [...found, { ...when, bytes }] : found;
  }

  // From when to when the cluster shows pictures, in seconds, and whether one can begin with it; nothing if it has none
  #times(bytes, cluster) {
    let time = 0;
    let key;
    const all = [];
    const block = (at, isKey) => {
      const track = number(bytes, at);
      if (track.value !== this.#track.number) return;
      const data = new DataView(bytes.buffer, bytes.byteOffset + at + track.length);
      key ??= isKey ?? !!(data.getUint8(2) & 0x80);
      all.push(((time + data.getInt16(0)) * this.#scale) / 1e9);
    };
    for (const e of inside(bytes, cluster)) {
      if (e.id === ID.time) time = uint(bytes, e);
      if (e.id === ID.simple) block(e.from);
      if (e.id !== ID.group) continue;
      const parts = [...inside(bytes, e)];
      const own = parts.find((c) => c.id === ID.block);
      if (own) block(own.from, !parts.some((c) => c.id === ID.refers));
    }
    if (!all.length) return;
    all.sort((a, b) => a - b);
    const last = all.at(-1);
    return { start: all[0], end: last + (this.#track.frame ?? (all.length > 1 ? last - all.at(-2) : 0.04)), key };
  }

  // The page begins anew, in the middle of a cluster or not
  reset() {
    this.#rest = new Uint8Array();
  }
}
