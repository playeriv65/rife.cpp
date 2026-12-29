// What a page hands to a SourceBuffer, cut into pieces that a player outside of the page can begin and go on with: fragmented MP4 (ISO/IEC 14496-12). A page may cut its appends anywhere
const HEAD = 8;
const view = (bytes) => new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
const name = (bytes, at) => String.fromCharCode(...bytes.subarray(at, at + 4));

function* boxes(bytes) {
  const data = view(bytes);
  for (let at = 0; at + HEAD <= bytes.length;) {
    let size = data.getUint32(at);
    let head = HEAD;
    if (size === 1) [size, head] = [Number(data.getBigUint64(at + 8)), 16];
    if (size < head) return;
    yield { type: name(bytes, at + 4), body: bytes.subarray(at + head, at + size) };
    at += size;
  }
}
const inside = (bytes, ...path) =>
  path.reduce((all, type) => all.flatMap((b) => [...boxes(b)].filter((box) => box.type === type).map((box) => box.body)), [bytes]);

// The track with pictures: number, ticks per second, and what a sample has that says nothing of itself
function trackOf(moov) {
  for (const trak of inside(moov, 'trak')) {
    if (name(inside(trak, 'mdia', 'hdlr')[0], 8) !== 'vide') continue;
    const [tkhd] = inside(trak, 'tkhd');
    const [mdhd] = inside(trak, 'mdia', 'mdhd');
    const id = view(tkhd).getUint32(tkhd[0] ? 20 : 12);
    const trex = inside(moov, 'mvex', 'trex').find((b) => view(b).getUint32(4) === id);
    return { id, scale: view(mdhd).getUint32(mdhd[0] ? 20 : 12), duration: trex ? view(trex).getUint32(12) : 0, flags: trex ? view(trex).getUint32(20) : 0 };
  }
}

// From when to when a fragment shows pictures, in seconds, and whether one can begin with it; nothing if it has none
function times(moof, track) {
  for (const traf of inside(moof, 'traf')) {
    const [tfhd] = inside(traf, 'tfhd');
    const head = view(tfhd);
    if (head.getUint32(4) !== track.id) continue;
    let { duration, flags } = track;
    const has = head.getUint32(0) & 0xffffff;
    let at = 8 + (has & 0x1 ? 8 : 0) + (has & 0x2 ? 4 : 0);
    if (has & 0x8) [duration, at] = [head.getUint32(at), at + 4];
    if (has & 0x10) at += 4;
    if (has & 0x20) flags = head.getUint32(at);
    const [tfdt] = inside(traf, 'tfdt');
    if (!tfdt) return;
    let decoded = tfdt[0] ? Number(view(tfdt).getBigUint64(4)) : view(tfdt).getUint32(4);
    let [from, to, key] = [Infinity, -Infinity, undefined];
    for (const trun of inside(traf, 'trun')) {
      const run = view(trun);
      const own = run.getUint32(0) & 0xffffff;
      let p = 8 + (own & 0x1 ? 4 : 0);
      const first = own & 0x4 ? run.getUint32(p) : undefined;
      if (own & 0x4) p += 4;
      for (let n = 0; n < run.getUint32(4); ++n) {
        let [long, kind, shift] = [duration, flags, 0];
        if (own & 0x100) [long, p] = [run.getUint32(p), p + 4];
        if (own & 0x200) p += 4;
        if (own & 0x400) [kind, p] = [run.getUint32(p), p + 4];
        if (n === 0 && first !== undefined) kind = first;
        if (own & 0x800) [shift, p] = [run.getInt32(p), p + 4];
        key ??= !(kind & 0x10000);
        from = Math.min(from, decoded + shift);
        to = Math.max(to, decoded + shift + long);
        decoded += long;
      }
    }
    return key === undefined ? undefined : { start: from / track.scale, end: to / track.scale, key };
  }
}

const join = (parts) => {
  const all = new Uint8Array(parts.reduce((sum, p) => sum + p.length, 0));
  let at = 0;
  for (const p of parts) (all.set(p, at), (at += p.length));
  return all;
};

export class Fragments {
  #waiting = [];
  #length = 0;
  #need = HEAD;
  #type; // the file's ftyp, which belongs to what follows
  #moof;
  #track;

  // The pieces that these bytes complete: { init: bytes } or { bytes, start, end, key }
  push(bytes) {
    this.#waiting.push(bytes);
    this.#length += bytes.length;
    const found = [];
    while (this.#length >= this.#need) {
      const all = this.#waiting.length === 1 ? this.#waiting[0] : join(this.#waiting);
      this.#waiting = [all];
      let size = view(all).getUint32(0);
      if (size === 1 && all.length < 16) {
        this.#need = 16;
        break;
      }
      if (size === 1) size = Number(view(all).getBigUint64(8));
      if (size < HEAD) throw new Error('not a fragmented MP4');
      this.#need = size;
      if (all.length < size) break;
      const piece = this.#box(all.slice(0, size));
      if (piece) found.push(piece);
      const rest = all.subarray(size);
      this.#waiting = rest.length ? [rest] : [];
      this.#length = rest.length;
      this.#need = HEAD;
    }
    return found;
  }

  #box(bytes) {
    const [box] = boxes(bytes);
    if (box.type === 'ftyp') this.#type = bytes;
    if (box.type === 'moov') {
      this.#track = trackOf(box.body);
      return this.#track && { init: join([this.#type ?? new Uint8Array(), bytes]) };
    }
    if (box.type === 'moof') this.#moof = bytes;
    if (box.type !== 'mdat' || !this.#moof || !this.#track) return;
    const moof = this.#moof;
    this.#moof = undefined;
    const when = times([...boxes(moof)][0].body, this.#track);
    return when && { ...when, bytes: join([moof, bytes]) };
  }

  // The page begins anew, in the middle of a box or not
  reset() {
    this.#waiting = [];
    this.#length = 0;
    this.#need = HEAD;
    this.#moof = undefined;
  }
}
