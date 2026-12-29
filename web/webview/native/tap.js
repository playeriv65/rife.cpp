// In the page's own world, before its scripts: keeps what the page hands to Media Source Extensions, as the browser itself does, so that a player outside of the page can show the same video without loading it
// again. Nothing of the page changes: every call goes on as it came, and what goes wrong here stays here. Films with copy protection are left alone
import { Clusters } from './clusters.js';
import { Fragments } from './fragments.js';

const KEPT = 64 << 20; // bytes for each video; the oldest go first
const EDGE = 0.004; // s, less than any picture is seen

(() => {
  if (!globalThis.MediaSource) return;
  const sources = new Map(); // by the address that the page made for it
  const tracks = new WeakMap(); // SourceBuffer -> track
  const quietly = (work) => {
    try {
      work();
    } catch (e) {
      console.debug('rife tap', e);
    }
  };

  class Track {
    constructor(type) {
      this.is(type);
    }
    // Also in the middle: a page may go on in another format (changeType)
    is(type) {
      this.webm = /^video\/webm/.test(type);
      this.cut = this.webm ? new Clusters() : new Fragments();
    }
    init;
    parts = [];
    size = 0;
    listeners = new Set();
    broken = false;

    add(buffer, data) {
      if (this.broken) return;
      try {
        const bytes = (ArrayBuffer.isView(data) ? new Uint8Array(data.buffer, data.byteOffset, data.byteLength) : new Uint8Array(data)).slice();
        const pieces = this.cut.push(bytes);
        const take = () => pieces.forEach((piece) => this.#take(piece, buffer.timestampOffset));
        // In this mode the browser itself chooses the offset, while it reads the bytes
        if (buffer.mode === 'sequence') buffer.addEventListener('update', take, { once: true });
        else take();
      } catch (e) {
        this.broken = true; // not what it says it is
        this.parts = [];
        for (const tell of this.listeners) tell({ broken: `${e.message ?? e}` });
      }
    }
    #take(piece, offset) {
      if (piece.init) {
        this.init = { init: piece.init };
        for (const tell of this.listeners) tell(this.init);
        return;
      }
      const part = { bytes: piece.bytes, start: piece.start + offset, end: piece.end + offset, key: piece.key, offset, webm: this.webm, of: this.init };
      // Most follow the last one; or it is the same place once more, in another quality
      if (this.parts.at(-1)?.end > part.start + EDGE) this.parts = this.parts.filter((p) => p.end <= part.start + EDGE || p.start >= part.end - EDGE);
      const at = this.parts.findLastIndex((p) => p.start < part.start) + 1;
      this.parts.splice(at, 0, part);
      this.size = this.parts.reduce((sum, p) => sum + p.bytes.length, 0);
      while (this.size > KEPT && this.parts.length > 1) this.size -= this.parts.shift().bytes.length;
      for (const tell of this.listeners) tell(part);
    }
  }

  const after = (type, name, work) => {
    const own = type.prototype[name];
    type.prototype[name] = function (...given) {
      const result = own.apply(this, given);
      quietly(() => work(this, result, given));
      return result;
    };
  };
  const { createObjectURL } = URL;
  URL.createObjectURL = function (what) {
    const address = createObjectURL.call(this, what);
    if (what instanceof MediaSource) quietly(() => sources.set(address, what));
    return address;
  };
  const known = new WeakMap(); // MediaSource -> its track with pictures
  after(MediaSource, 'addSourceBuffer', (source, buffer, [type]) => {
    if (!/^video\//.test(type)) return;
    const track = new Track(type);
    tracks.set(buffer, track);
    known.set(source, track);
  });
  after(SourceBuffer, 'appendBuffer', (buffer, _, [data]) => tracks.get(buffer)?.add(buffer, data));
  after(SourceBuffer, 'changeType', (buffer, _, [type]) => tracks.get(buffer)?.is(type));
  after(SourceBuffer, 'abort', (buffer) => tracks.get(buffer)?.cut.reset());

  // The script of the app in its own world asks for a video by its address and hears of every piece, those from before first
  addEventListener('rife-tap', (event) => {
    event.stopImmediatePropagation();
    const [port] = event.ports;
    let track;
    const tell = (piece) => {
      if (piece.broken) return port.postMessage(piece);
      const { of, ...own } = piece;
      port.postMessage(own);
    };
    port.onmessage = ({ data }) => {
      track?.listeners.delete(tell);
      track = known.get(sources.get(data.address));
      if (!track || track.broken) return void port.postMessage({ broken: 'no pieces' });
      let init;
      for (const part of track.parts) {
        if (part.of !== init) ((init = part.of), tell(init));
        tell(part);
      }
      if (track.init && track.init !== init) tell(track.init);
      track.listeners.add(tell);
    };
  });
})();
