// The video of a page, shown by the app outside of it. The page's own <video> plays on, unseen: it has the sound, and with it the time, the pause, the speed and the next video, so every control of the page works as
// before. The app follows its time with the same video in its own player and shows that below the page; here is the hole through which it is seen. Whenever the two cannot agree (a jump, a page that moves, an
// error) the hole is closed, and there is the page's own picture, at the right time.
//
// To the app (`ask`, one argument): film.open { n, address | parts, referrer, size, clock, place }, film.clock { n, clock, size }, film.place { n, place }, film.close { n }; pieces of a stream as bytes: the length of a
// JSON head (little endian), the head { n, init | start, end, key, offset, webm }, the piece.
// From the app (`told.film`): { n, state: 'shows' | 'hidden' | 'failed' | 'measured', place, why, filter }: `filter` is what the filter of mpv says of itself (players/mpv/README.md). Neither names Android, so an extension could speak the same to a program.
import { chosen } from '../../dist/page.js';
import { Hole } from './hole.js';

const TICK = 250; // ms between two messages about the time
const STILL = 120; // ms without a movement until the hole opens again

// Where the video is, in pixels of the view that shows the page
export function placeOf(video) {
  const { left, top, width, height } = video.getBoundingClientRect();
  const { offsetLeft, offsetTop, scale } = visualViewport;
  const by = scale * devicePixelRatio;
  const fit = getComputedStyle(video).objectFit;
  return { left: (left - offsetLeft) * by, top: (top - offsetTop) * by, width: width * by, height: height * by, fit };
}
const same = (a, b) => a && b && ['left', 'top', 'width', 'height', 'fit'].every((k) => a[k] === b[k]);

export function clockOf(video) {
  const runs = !video.paused && !video.seeking && !video.ended && video.readyState >= 3;
  return { time: video.currentTime, at: performance.timeOrigin + performance.now(), rate: video.playbackRate, runs };
}

// Why the app cannot show this video, if so
export function reason(video) {
  if (video.mediaKeys) return 'protected';
  if (video.srcObject) return 'live'; // a camera, a call, or a stream made in a worker
  if (!/^(https:|blob:)/.test(video.currentSrc)) return 'address';
  const { b, c, a, d } = new DOMMatrix(getComputedStyle(video).transform);
  if (b || c || a < 0 || d < 0) return 'turned';
  return undefined;
}

export function packed(head, bytes) {
  const text = new TextEncoder().encode(JSON.stringify(head));
  const all = new Uint8Array(4 + text.length + bytes.length);
  new DataView(all.buffer).setUint32(0, text.length, true);
  all.set(text, 4);
  all.set(bytes, 4 + text.length);
  return all.buffer;
}

const EVENTS = ['play', 'playing', 'pause', 'waiting', 'seeking', 'seeked', 'ratechange', 'ended', 'stalled'];
let last = 0;

export class Film {
  #app;
  #told; // { fails(), opens() }: another way is needed for this video, or not any more
  #hole = new Hole();
  #film; // what the app was asked for
  #refused = new WeakMap(); // video -> the address with which it did not work
  #frame = 0;
  #off;

  constructor(app, told) {
    this.#app = app;
    this.#told = told;
    this.#off = new AbortController();
    addEventListener('encrypted', ({ target }) => this.#give(target, 'protected'), { capture: true, signal: this.#off.signal });
    for (const name of EVENTS) document.addEventListener(name, (e) => this.#event(e), { capture: true, signal: this.#off.signal });
    // The hole is another one there, also where the video keeps its place
    document.addEventListener('fullscreenchange', () => this.#film && (this.#film.place = undefined), { capture: true, signal: this.#off.signal });
    addEventListener('pagehide', () => this.#close(), { signal: this.#off.signal });
    this.#look();
  }

  get state() {
    const { n, state, place, address } = this.#film ?? {};
    return { n, state, place, kind: address?.slice(0, 5), why: this.why, open: !!this.#hole.video };
  }

  #event({ type, target }) {
    const film = this.#film;
    if (!film || target !== film.video) return;
    if (type === 'seeking') this.#hide();
    this.#tell();
  }

  #tell() {
    const { n, video } = this.#film;
    this.#film.told = performance.now();
    void this.#app.ask('film.clock', { n, clock: clockOf(video), size: [video.videoWidth, video.videoHeight] });
  }

  #look = () => {
    this.#frame = requestAnimationFrame(this.#look);
    const now = performance.now();
    let film = this.#film;
    if (!film || now - film.checked > TICK) {
      const video = chosen(document, film?.video);
      if (film) {
        if (video !== film.video || video.currentSrc !== film.address || reason(video)) film = this.#close();
      }
      if (film) film.checked = now;
      else if (video && !video.paused && video.videoWidth && this.#refused.get(video) !== video.currentSrc) {
        const why = reason(video);
        if (why) this.#give(video, why);
        else film = this.#open(video);
      }
    }
    if (!film) return;
    if (now - film.told > TICK) this.#tell();
    const place = placeOf(film.video);
    if (!same(place, film.place)) {
      // It moves: the page's own picture is at the right place
      this.#hide();
      film.place = place;
      film.moved = now;
      film.sent = false;
    } else if (!film.sent && now - film.moved > STILL) {
      film.sent = true;
      void this.#app.ask('film.place', { n: film.n, place });
    }
    if (film.state === 'shows' && film.sent && same(film.shown, place) && !film.video.seeking) {
      if (!this.#hole.video) this.#hole.open(film.video);
      else if (this.#hole.lost) (this.#hole.close(), this.#hole.open(film.video));
    }
  };

  #open(video) {
    const film = {
      n: ++last,
      video,
      address: video.currentSrc,
      place: placeOf(video),
      state: 'waits',
      checked: performance.now(),
      told: 0,
      moved: 0,
      sent: true,
    };
    this.#film = film;
    this.#told.opens();
    const parts = film.address.startsWith('blob:');
    const { n, place, address } = film;
    const referrer = document.querySelector('meta[name=referrer]')?.content ?? ''; // the page's rule; what a header says of it is not seen here
    void this.#app.ask('film.open', {
      n,
      address: parts ? undefined : address,
      parts,
      referrer,
      page: location.href,
      size: [video.videoWidth, video.videoHeight],
      clock: clockOf(video),
      place,
    });
    if (parts) film.port = this.#pieces(film);
    return film;
  }

  // From tap.js, in the page's own world
  #pieces({ n, address, video }) {
    const { port1, port2 } = new MessageChannel();
    port1.onmessage = ({ data }) => {
      if (data.broken) return this.#give(video, data.broken);
      const { init, bytes, ...head } = data;
      this.#app.send(packed({ n, ...head, init: !!init }, init ?? bytes));
    };
    dispatchEvent(new MessageEvent('rife-tap', { ports: [port2] }));
    port1.postMessage({ address });
    return port1;
  }

  hear({ n, state, place, why, filter }) {
    const film = this.#film;
    if (n !== film?.n) return;
    if (state === 'failed') return this.#give(film.video, why);
    if (state === 'measured') return void this.#measured(film, filter);
    if (state === 'shows' && !film.lit) void this.#app.ask('button', (film.lit = true));
    film.state = state;
    if (place) film.shown = place;
    if (state !== 'shows') this.#hide();
  }

  async #measured(film, filter) {
    const { monitor, language } = JSON.parse((await this.#app.ask('get', 'rife-kit')) || '{}');
    if (monitor && !this.#app.monitor) await this.#app.ask('monitor'); // runs monitor.js here, which sets app.monitor
    if (film !== this.#film) return;
    if (monitor) this.#app.monitor?.draw(film.video, filter, language);
    else this.#app.monitor?.hide();
  }

  #hide() {
    this.#hole.close();
  }

  #close() {
    const film = this.#film;
    if (!film) return;
    this.#hide();
    film.port?.close();
    this.#app.monitor?.hide();
    if (film.lit) void this.#app.ask('button', false);
    this.#film = undefined;
    void this.#app.ask('film.close', { n: film.n });
  }

  #give(video, why) {
    if (!(video instanceof HTMLVideoElement)) return;
    this.#refused.set(video, video.currentSrc);
    if (this.#film?.video === video) this.#close();
    this.why = why;
    if (why !== 'enough') this.#told.fails(); // it has so many frames that new ones would not be seen
  }

  stop() {
    cancelAnimationFrame(this.#frame);
    this.#off.abort();
    this.#close();
  }
}
