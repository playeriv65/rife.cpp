// Plays the frames of a <video> with new ones between them on a canvas of its own. The video element goes on by itself and stays the source of picture, sound and time;
// the canvas runs a little behind it, because a new frame needs the next one too, and the sound is held back by as much.
import { causeOf, open, PIPELINE, small } from './gpu.js';
import { needs, Rife, type Options, type Source, type Wish } from './rife.js';
import type { Size, Timed } from './plan.js';
import { Screen } from './screen.js';
import { Sound } from './sound.js';
import { Delay, every, MediaClock, nearest, NEARLY, Phase, refreshRate, shownAt, worthwhile, type Seen } from './timing.js';

export type RightHalf = 'film' | 'dis' | 'memc';

export interface Status {
  visible: boolean; // our pictures are seen, not the element
  source: number; // frames per second of the video as it plays; 0 while unknown
  shown: number; // new frames per second of the last seconds, and frames of the video as they are
  given: number; // both together are the pictures per second
  late: number; // pictures of the screen that came while the GPU still worked, share of 1
  level: string; // its name
  ms: number; // of the GPU per new frame
  p95: number;
  rate: number; // pictures per second that are to come; 0 while no new frames are made
  enough: boolean; // the video has so many frames that new ones would not be seen
  settled: boolean; // all levels are ready: until then some pictures come late because of the compiler
  delay: number; // s
}

const SHARE = 0.6; // of the time between two pictures that the GPU may work for them: other programs draw too
const REST = 50; // ms between two measurements while the video plays
const AHEAD = 2; // calls on their way; more only if the GPU does them within one picture: on full screen the browser's own work on it lies in between
const MOST = 4;
const STILL = 250; // ms, or four gaps between frames: when the video has given nothing new to draw for so long, the element itself is shown
const STALL = 50; // ms: what a picture of the page takes longer is the page's or the browser's, as on the way to full screen, and the video had no turn
// ms after which our picture goes away by itself if the page is held up, as many are on the way to full screen: the browser goes on drawing the element below it without the page. An animation does that,
// which needs the page no more than the element does; as long as the page is alive it is begun anew all the time.
// Its first part is a part of it and no delay: Chrome leaves an animation that has not begun to the page
const HELD_UP = 64;
const AWAY = 10000; // ms that it lasts, and then stays
const SLOWEST = 1 / 48; // s between two pictures of a screen: a page that is slow for a moment is no screen with 30 per second, which would need no new frames
const SLOWLY = 0.02; // the picture runs at most by so much faster or slower than the video to get to its place
const SPAN = 2000; // ms that `status` counts
const EVENTS = ['seeking', 'pause', 'emptied', 'ended', 'waiting', 'enterpictureinpicture'];

// What is left out when the GPU had no room or gave up: better levels than the first one, then lines of the picture
const LESS = [{}, { first: true }, { first: true, lines: 720 }, { first: true, lines: 480 }];

// The size of our picture: on a phone no larger than its screen, which would only show less of it and keep more. Even, for the planes of colour
export function sizeOf(width: number, height: number, screen?: { width: number; height: number }, lines = Infinity): { width: number; height: number } {
  const [long, short] = screen ? [Math.max(screen.width, screen.height), Math.min(screen.width, screen.height)] : [Infinity, Infinity];
  const share = Math.min(1, long / Math.max(width, height), short / Math.min(width, height), lines / Math.min(width, height));
  const even = (n: number) => 2 * Math.round((n * share) / 2);
  return share < 1 ? { width: even(width), height: even(height) } : { width, height };
}

// Everything for a video whose size is known: a device, the network, the player. It begins with the lowest level; the better ones are compiled and measured while the video
// plays, by a second network, because measuring takes the place of the frames that are held. A phone has no room for two: there the element is seen for that moment. The
// canvas gets the size of the picture. less: how often the GPU has given up with this video, 0 to 3
export async function play(
  given: Pick<Options, 'model' | 'plan'> & {
    video: HTMLVideoElement;
    canvas: HTMLCanvasElement;
    less?: number;
    told?: (done: number, needed: number) => void; // kernels, until the first new frame can be made
  },
): Promise<Player> {
  const { video, canvas, model, plan, told, less = 0 } = given;
  const adapter = await navigator.gpu?.requestAdapter({ powerPreference: 'high-performance' });
  if (!adapter) throw new Error('This browser has no WebGPU', { cause: { is: 'no_webgpu' } });
  const { first = false, lines } = LESS[less] as { first?: boolean; lines?: number };
  const pixels = small() ? { width: screen.width * devicePixelRatio, height: screen.height * devicePixelRatio } : undefined;
  const device = await open(adapter, needs(adapter));
  const options = { model, plan, video: { ...sizeOf(video.videoWidth, video.videoHeight, pixels, lines), rgb: false }, fullRange: true };
  try {
    const rife = await Rife.open(device, options);
    const most = 2 * SHARE * (1000 / 60); // twice what a frame may take: a GPU that has been idle is slow at first
    const alone = [await rife.time(0, 0, told)];
    if (alone[0] > most)
      throw new Error(`This GPU is too slow for this video: ${Math.round(alone[0])} ms per frame`, { cause: { is: 'too_slow', ms: alone[0] } });
    rife.choose(alone);
    const player = new Player(rife, video, canvas);
    const fail = async (e: unknown) => player.fail(await causeOf(device, e));
    device.onuncapturederror = ({ error }) => void fail(error);
    void device.lost.then(({ reason, message }) => void (reason === 'destroyed' || fail(new Error(message))));
    void (first ? Promise.resolve() : small() ? betterAlone(player, rife, alone, most) : better(rife, options, alone, most))
      .catch((e) => player.stopped || console.warn(e)) // the levels that are there go on
      .finally(() => setTimeout(() => (player.settled = true), SPAN));
    return player;
  } catch (e) {
    const cause = await causeOf(device, e);
    device.destroy();
    throw cause;
  }
}

const another = (rife: Rife, alone: number[], most: number) => rife.levels[alone.length]?.automatic && alone[alone.length - 1] <= most;

async function better(rife: Rife, options: Options, alone: number[], most: number): Promise<void> {
  const other = await Rife.open(rife.device, { ...options, calm: true });
  while (another(rife, alone, most)) {
    alone.push(await other.time(alone.length, REST));
    await rife.prepare(alone.length - 1); // the browser still has these pipelines
    rife.choose(alone);
  }
  other.destroy();
}

async function betterAlone(player: Player, rife: Rife, alone: number[], most: number): Promise<void> {
  rife.calm();
  while (another(rife, alone, most) && !player.stopped) {
    await rife.prepare(alone.length);
    alone.push(await player.aside(() => rife.time(alone.length)));
    rife.choose(alone);
  }
}

export class Player {
  private readonly screen: Screen;
  private readonly clock = new MediaClock();
  private readonly delay = new Delay();
  private readonly phase = new Phase();
  private frames: (Seen & { shown?: boolean })[] = [];
  private next = 1; // number of the next frame
  private ticks: number[] = [];
  private presented = 0; // frames of the video so far
  private ticked = 0; // the last picture of the page
  private turn = 0; // and the last one that was ours
  private refresh = 60; // of the screen, known once the canvas has been visible: while a video lies open Chrome draws the page only as often as that has frames
  private step = 1; // pictures of the screen per picture of ours
  private level = 0;
  private readonly sound: Sound;
  private readonly waiting: { time: number; planes: GPUTexture[] }[] = []; // frames that are kept because the sound comes later than our picture
  private hold = 0; // s that they are to wait
  private held = 0; // and do; it follows slowly
  private busy = 0;
  private took = Infinity; // ms of the GPU for the last new frame
  private last = '';
  private still = 0; // ms since the canvas last got what belongs there
  private readonly away: Animation;
  private alive = 0; // when the page last had its turn
  private old = false; // what is on the canvas is from before the page was held up
  private cuts = 0; // how often `interrupted` was called
  private seen = 0; // since when the canvas is
  private helps = false; // new frames are wanted for this rate, and the video is on the page
  private makes = true;
  settled = false;
  private busyElsewhere = false;
  private readonly width: number; // of the video
  private readonly height: number;
  // The network does something else for a moment, and the element is seen
  async aside<T>(work: () => Promise<T>): Promise<T> {
    this.busyElsewhere = true;
    this.interrupted();
    try {
      return await work();
    } finally {
      this.busyElsewhere = false;
    }
  }
  private wish: Wish = { level: Infinity, stays: false };
  // The level for the next frames, by name (Plan.find). One that stays is used as soon as its kernels are compiled; until then the one before goes on
  set wanted(name: string) {
    const wish = this.rife.find(name);
    this.compiles = undefined;
    if (!wish.stays) {
      this.wish = wish;
      return;
    }
    const asked = (this.compiles = this.rife.prepare(wish.level).then(
      () => {
        if (this.compiles === asked) this.wish = wish;
      },
      (e) => (e.name === PIPELINE ? undefined : this.fail(e)), // of that level alone: the one before goes on
    ));
  }
  // The level that `wanted` stands for
  levelOf(wanted: string): string {
    return this.rife.levels[this.rife.find(wanted).level].name;
  }
  presetsBy(items: Timed[]): Size['presets'] {
    return this.rife.presetsBy(items);
  }
  private compiles?: Promise<void>;
  private right?: RightHalf;
  // What the right half shows beside the new frames: the nearest frame of the video as it is, or new frames by another method. `halves` says
  // what it is now: the kernels of a method take a moment the first time
  get halves(): RightHalf | undefined {
    return this.right;
  }
  async compare(right?: RightHalf): Promise<void> {
    if (right === this.asked) return;
    this.asked = right;
    const [{ width, height }] = this.rife.planes;
    const x = width >> 1;
    const method = right === 'film' ? undefined : right;
    this.switching = this.switching.then(async () => {
      if (this.asked !== right || !this.running) return;
      await this.rife.beside(method, { x, y: 0, width: width - x, height });
      this.right = right;
    });
    return this.switching;
  }
  private asked?: RightHalf;
  private switching: Promise<void> = Promise.resolve();
  private pending = 0; // ms of the frames that were taken since the last new one
  private running = true;
  private readonly counts: { at: number; kind: 'new' | 'given' | 'late'; ms: number }[] = [];
  onerror: (e: unknown) => void = (e) => console.error(e);

  // rife: opened with fullRange, for the size of the video, with a level to choose
  constructor(
    private readonly rife: Rife,
    private readonly video: HTMLVideoElement,
    private readonly canvas: HTMLCanvasElement,
  ) {
    [this.width, this.height] = [video.videoWidth, video.videoHeight];
    this.screen = new Screen(rife, canvas, (e) => this.fail(e));
    this.sound = new Sound(video);
    const offset = HELD_UP / AWAY;
    const seen = [{ opacity: 1 }, { opacity: 1, offset }, { opacity: 0, offset }, { opacity: 0 }];
    this.away = canvas.animate(seen, { duration: AWAY, fill: 'forwards' });
    this.show(false);
    for (const event of EVENTS) video.addEventListener(event, this.interrupted);
    video.requestVideoFrameCallback(this.arrived);
    requestAnimationFrame(this.drawn);
  }

  status(): Status {
    const now = performance.now();
    const since = Math.max(now - SPAN, this.seen);
    const span = (now - since) / 1000 || 1;
    while (this.counts.length && this.counts[0].at < since) this.counts.shift();
    const of = (kind: string) => this.counts.filter((c) => c.kind === kind);
    const made = of('new');
    const times = made.map((c) => c.ms).sort((x, y) => x - y);
    return {
      visible: this.visible,
      source: this.delay.rate * this.video.playbackRate,
      shown: made.length / span,
      given: of('given').length / span,
      late: of('late').length / Math.max(1, this.counts.length),
      level: this.rife.levels[this.level].name,
      ms: made.reduce((x, c) => x + c.ms, 0) / Math.max(1, made.length),
      p95: times[Math.floor(0.95 * times.length)] ?? 0,
      rate: this.helps ? this.refresh / this.step : 0,
      enough: this.gap > 0 && this.gap / this.video.playbackRate <= NEARLY * this.pace,
      settled: this.settled,
      delay: this.delay.seconds,
    };
  }
  // Without new frames everything stays ready
  set on(on: boolean) {
    this.makes = on;
    if (on || !this.helps) return;
    this.helps = false;
    this.interrupted();
    this.hold = this.sound.follow(0);
  }

  get stopped(): boolean {
    return !this.running;
  }
  fail(e: unknown): void {
    if (!this.running) return;
    this.stop();
    this.onerror(e);
  }

  stop(): void {
    if (!this.running) return;
    this.running = false;
    this.show(false);
    for (const event of EVENTS) this.video.removeEventListener(event, this.interrupted);
    this.sound.stop();
    this.rife.destroy();
    this.rife.device.destroy();
  }

  private drawnAt(now: number, kind: 'new' | 'given', ms: number): void {
    this.counts.push({ at: now, kind, ms });
    this.show(true);
  }
  // The next picture of the page has a new one of ours
  private fresh(): void {
    this.still = 0;
    this.old = false;
    this.away.currentTime = 0;
  }
  private get visible(): boolean {
    return this.canvas.style.visibility === 'visible';
  }
  private show(on: boolean): void {
    if (on && !this.visible) this.seen = performance.now();
    this.canvas.style.visibility = on ? 'visible' : 'hidden';
  }
  // The element itself shows what it has now, until frames follow each other again
  private readonly interrupted = (): void => {
    ++this.cuts;
    this.show(false);
    this.frames = [];
    this.clock.reset();
    this.delay.reset();
    this.last = '';
    for (const { planes } of this.waiting.splice(0)) this.screen.free(planes);
  };

  private readonly arrived = (now: number, { mediaTime, presentedFrames }: VideoFrameCallbackMetadata): void => {
    if (!this.running) return;
    this.video.requestVideoFrameCallback(this.arrived);
    const frames = presentedFrames - this.presented;
    this.presented = presentedFrames;
    // Another size: the network for it is not here yet
    if (this.busyElsewhere || this.video.paused || this.video.seeking || this.video.videoWidth !== this.width || this.video.videoHeight !== this.height) return;
    const newest = this.waiting[this.waiting.length - 1] ?? this.frames[this.frames.length - 1];
    if (newest && mediaTime <= newest.time) this.interrupted();
    this.clock.told(mediaTime, now, this.video.playbackRate);
    this.delay.arrived(mediaTime, Math.max(1, frames));
    const rate = this.video.playbackRate;
    const helps = this.makes && worthwhile(this.gap / rate, this.pace) && !this.video.matches(':picture-in-picture');
    if (this.helps && !helps) this.interrupted();
    this.helps = helps;
    this.hold = this.sound.follow(helps ? this.delay.seconds / rate : 0);
    if (!helps) return;
    try {
      if (this.hold || this.held || this.waiting.length) this.waiting.push({ time: mediaTime, planes: this.screen.keep(this.video) });
      else this.take(mediaTime, (encoder, planes) => this.screen.read(encoder, this.video, planes));
    } catch (e) {
      this.unread(e);
    }
  };
  private unread(e: unknown): void {
    if (this.video.readyState < 2)
      this.interrupted(); // the source changes
    else this.fail(e);
  }

  // Gives a frame to the network
  private take(time: number, source: Source): void {
    const frame: Seen = { id: this.next++, time };
    const before = this.frames[this.frames.length - 1];
    this.frames.push(frame);
    if (this.frames.length > 3) this.frames.shift(); // the network holds three
    this.rife
      .take({ id: frame.id, source }, this.level)
      .then((ms) => {
        this.pending += ms;
        try {
          if (before) frame.change = this.rife.change(before.id, frame.id);
        } catch {
          // Too late to be compared: then it follows
        }
      })
      .catch((e) => this.unread(e));
  }

  // s between two pictures of ours
  private get pace(): number {
    return Math.min(this.step / this.refresh, SLOWEST);
  }
  private get gap(): number {
    return this.delay.seconds / Delay.GAPS;
  }

  private readonly drawn = (now: number): void => {
    if (!this.running) return;
    requestAnimationFrame(this.drawn);
    const real = performance.now();
    if (real - this.alive > HELD_UP) this.old = true;
    this.alive = real;
    if (!this.old) this.away.currentTime = 0;
    if (real - now > STALL) return; // the picture that was due before the page was held up
    if (this.visible) this.ticks.push(now);
    else this.ticks = [];
    if (this.ticks.length > 30) {
      this.step = every((this.refresh = refreshRate(this.ticks)));
      this.ticks = [];
    }
    this.still += Math.min(STALL, now - this.ticked);
    this.ticked = now;
    if (now - this.turn < ((this.step - 0.5) * 1000) / this.refresh || this.video.paused) return;
    this.turn = now;
    // With calls on their way the GPU is behind, not the video
    if (this.visible && !this.busy && this.still > Math.max(STILL, (4000 * this.gap) / this.video.playbackRate)) return this.interrupted();
    const at = this.clock.at(now);
    if (at === undefined || !this.helps) return;
    const step = this.step / this.refresh;
    this.held = this.visible ? this.held + Math.max(-SLOWLY * step, Math.min(SLOWLY * step, this.hold - this.held)) : this.hold;
    const reached = at - this.held * this.video.playbackRate;
    while (this.waiting.length && this.waiting[0].time < reached + step / 2) {
      const { time, planes } = this.waiting.shift()!;
      this.take(time, (encoder, to) => planes.forEach((p, i) => encoder.copyTextureToTexture({ texture: p }, { texture: to[i] }, [p.width, p.height])));
      this.screen.free(planes);
    }
    const time = reached - this.delay.seconds - this.phase.seconds;
    const what = shownAt(this.frames, time);
    if (!what) return;
    this.phase.shown(this.frames, time, step * this.video.playbackRate, this.gap);
    if ('frame' in what) {
      const { id } = what.frame;
      const planes = this.rife.planesOf(id);
      if (!planes) return;
      if (`${id}` !== this.last) {
        this.screen.showFrame(planes);
        this.last = `${id}`;
        this.fresh();
        this.drawnAt(now, 'given', 0);
      } else if (time <= this.frames[this.frames.length - 1].time) this.still = 0; // the same picture again belongs there
      return;
    }
    const full = this.busy >= MOST || (this.busy >= AHEAD && (this.busy + 1) * this.took > 1000 * this.pace);
    if (full || !this.rife.planesOf(what.a.id) || !this.rife.planesOf(what.b.id)) {
      this.counts.push({ at: now, kind: 'late', ms: 0 });
      return;
    }
    const { a, b, t } = what;
    // Within one picture of ours, also where every second one is a frame of the video: the browser's own drawing waits for the same GPU
    this.level = this.wish.stays ? this.wish.level : this.rife.pick(1000 * this.pace * SHARE, this.wish.level);
    this.last = '';
    this.fresh();
    ++this.busy;
    const { level, cuts } = this;
    const held = (id: number) => ({ id, source: () => {} }); // `take` has read it
    this.rife
      .interpolate(held(a.id), held(b.id), t, level, (encoder) => {
        this.screen.showOutput(encoder);
        const planes = this.right === 'film' && this.rife.planesOf(nearest(a, b, t).id);
        if (planes) this.screen.showFrame(planes, encoder);
      })
      .then((ms) => {
        const all = ms + this.pending;
        this.took = ms ? all : Infinity; // not every browser tells it
        this.pending = 0;
        this.rife.took(level, a.id, b.id, all);
        if (cuts === this.cuts) this.drawnAt(performance.now(), 'new', all); // else the video has gone elsewhere meanwhile
      })
      .catch((e) => this.fail(e))
      .finally(() => --this.busy);
  };
}
