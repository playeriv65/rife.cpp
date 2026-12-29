// What a page hands to a SourceBuffer, cut into pieces that a player outside of the page can begin and go on with: fragmented MP4 (ISO/IEC 14496-12). A page may cut its appends anywhere, and a fragment may be
// long, or have its key frame in the middle: each piece is a fragment of its own with the pictures that have come so far, and begins anew at every key frame
const HEAD = 8;
const LATER = 0x10000; // sample_is_non_sync_sample: needs others before it
const view = (bytes) => new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
const name = (bytes, at) => String.fromCharCode(...bytes.subarray(at, at + 4));

// The size of the box at a place and of its head; undefined: there is more to come
function sizeOf(bytes, at) {
  if (bytes.length - at < HEAD) return;
  const data = view(bytes);
  let [size, head] = [data.getUint32(at), HEAD];
  if (size === 1) {
    if (bytes.length - at < 16) return;
    [size, head] = [Number(data.getBigUint64(at + 8)), 16];
  }
  if (size < head) throw new Error('not a fragmented MP4');
  return { size, head };
}
function* boxes(bytes) {
  for (let at = 0; at < bytes.length;) {
    const { size, head } = sizeOf(bytes, at) ?? {};
    if (!size) return;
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
    const [entry, duration, size, flags] = trex ? [8, 12, 16, 20].map((at) => view(trex).getUint32(at)) : [1, 0, 0, 0];
    return { id, scale: view(mdhd).getUint32(mdhd[0] ? 20 : 12), entry, duration, size, flags };
  }
}

// The pictures of a fragment: { at, size, time, long, flags, shift, entry }; `at`: from the beginning of the moof; times as they are decoded, in ticks, `shift` later they are seen
function samplesOf(moof, track) {
  const found = [];
  for (const traf of inside(moof, 'traf')) {
    const [tfhd] = inside(traf, 'tfhd');
    const [tfdt] = inside(traf, 'tfdt');
    const head = view(tfhd);
    if (head.getUint32(4) !== track.id || !tfdt) continue;
    const own = { ...track };
    const has = head.getUint32(0);
    let p = 8 + (has & 0x1 ? 8 : 0);
    for (const [bit, what] of Object.entries({ 0x2: 'entry', 0x8: 'duration', 0x10: 'size', 0x20: 'flags' }))
      if (has & bit) ((own[what] = head.getUint32(p)), (p += 4));
    let time = tfdt[0] ? Number(view(tfdt).getBigUint64(4)) : view(tfdt).getUint32(4);
    let at = moof.length + 2 * HEAD; // where nothing says it: behind the head of the mdat
    for (const trun of inside(traf, 'trun')) {
      const run = view(trun);
      const has = run.getUint32(0);
      let p = 8;
      const next = () => run.getInt32((p += 4) - 4);
      if (has & 0x1) at = next();
      const first = has & 0x4 ? next() >>> 0 : undefined;
      for (let n = 0; n < run.getUint32(4); ++n) {
        const long = has & 0x100 ? next() >>> 0 : own.duration;
        const size = has & 0x200 ? next() >>> 0 : own.size;
        const said = has & 0x400 ? next() >>> 0 : own.flags;
        const shift = has & 0x800 ? next() : 0;
        found.push({ at, size, time, long, shift, flags: n ? said : (first ?? said), entry: own.entry });
        at += size;
        time += long;
      }
    }
  }
  // Where all are said to be key frames nobody has said anything: one can begin with the first of them
  if (found.every(({ flags }) => !(flags & LATER))) for (const s of found.slice(1)) s.flags |= LATER;
  return found;
}

export const join = (parts) => {
  const all = new Uint8Array(parts.reduce((sum, p) => sum + p.length, 0));
  let at = 0;
  for (const p of parts) (all.set(p, at), (at += p.length));
  return all;
};
const words = (...all) => {
  const bytes = new Uint8Array(4 * all.length);
  all.forEach((word, n) => view(bytes).setUint32(4 * n, word)); // the last 32 bits, also of a negative one
  return bytes;
};
const box = (type, ...parts) => {
  const body = join(parts);
  return join([words(HEAD + body.length), new TextEncoder().encode(type), body]);
};
// A fragment with these pictures alone
function fragment(id, samples, pictures) {
  const [{ time, entry }] = samples;
  const moof = (data) =>
    box(
      'moof',
      box('mfhd', words(0, 1)),
      box(
        'traf',
        box('tfhd', words(0x020002, id, entry)), // default-base-is-moof
        box('tfdt', words(0x01000000, Math.floor(time / 2 ** 32), time % 2 ** 32)),
        box('trun', words(0x01000f01, samples.length, data, ...samples.flatMap((s) => [s.long, s.size, s.flags, s.shift]))),
      ),
    );
  return join([moof(moof(0).length + HEAD), box('mdat', ...pictures)]);
}

export class Fragments {
  #rest = new Uint8Array(); // not yet read
  #place = 0; // of these, from the beginning of the last moof
  #left = 0; // bytes of the mdat that is being read
  #samples = []; // of this fragment, that are still to come
  #type; // the file's ftyp, which belongs to what follows
  #track;
  #shift; // ticks from decoding a picture to its time, as a key frame has it: with it the pieces follow each other without a gap, in whatever order their pictures are seen

  // The pieces that these bytes complete: { init: bytes } or { bytes, start, end, key }
  push(bytes) {
    const all = this.#rest.length ? join([this.#rest, bytes]) : bytes;
    const found = [];
    let at = 0;
    const go = (length) => ((at += length), (this.#place += length));
    for (;;) {
      if (this.#left) {
        const [samples, pictures] = [[], []];
        const end = this.#place + this.#left;
        const from = at - this.#place;
        while (this.#samples.length && this.#samples[0].at + this.#samples[0].size <= Math.min(end, all.length - from)) {
          const s = this.#samples.shift();
          samples.push(s);
          pictures.push(all.subarray(from + s.at, from + s.at + s.size));
        }
        found.push(...this.#pieces(samples, pictures));
        const next = Math.min(this.#samples[0]?.at ?? end, end, all.length - from) - this.#place;
        if (next < 0) throw new Error('not a fragmented MP4');
        go(next);
        this.#left -= next;
        if (this.#left) break;
        continue;
      }
      const { size, head } = sizeOf(all, at) ?? {};
      if (!size) break;
      const type = name(all, at + 4);
      if (type === 'mdat') {
        go(head);
        this.#left = size - head;
        continue;
      }
      if (all.length - at < size) break;
      const init = this.#box(type, all.slice(at, at + size), head);
      if (init) found.push(init);
      go(size);
    }
    this.#rest = all.slice(at);
    return found;
  }

  #box(type, bytes, head) {
    if (type === 'ftyp') this.#type = bytes;
    if (type === 'moov') {
      [this.#track, this.#shift, this.#samples] = [trackOf(bytes.subarray(head)), undefined, []];
      return this.#track && { init: join([this.#type ?? new Uint8Array(), bytes]) };
    }
    if (type === 'moof') [this.#samples, this.#place] = [this.#track ? samplesOf(bytes.subarray(head), this.#track) : [], 0];
  }

  // Nobody can begin before the first key frame
  *#pieces(samples, pictures) {
    for (let n = 0; n < samples.length;) {
      const key = !(samples[n].flags & LATER);
      let end = n + 1;
      while (end < samples.length && samples[end].flags & LATER) ++end;
      if (key) this.#shift ??= samples[n].shift;
      if (this.#shift !== undefined) {
        const { time, long } = samples[end - 1];
        const { id, scale } = this.#track;
        const [start, stop] = [samples[n].time, time + long].map((ticks) => (ticks + this.#shift) / scale);
        yield { start, end: stop, key, bytes: fragment(id, samples.slice(n, end), pictures.slice(n, end)) };
      }
      n = end;
    }
  }

  // The page begins anew, in the middle of a box or not
  reset() {
    this.#rest = new Uint8Array();
    this.#left = 0;
    this.#samples = [];
  }
}
