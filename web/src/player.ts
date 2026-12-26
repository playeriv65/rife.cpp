// Plays the frames of a <video> with new ones between them on a canvas of its own. The video element goes on by itself and stays the source of picture, sound and time;
// the canvas runs a little behind it, because a new frame needs the next one too, and the sound is held back by as much.
import { causeOf, open, PIPELINE, small } from './gpu.js';
import { needs, Rife, type Options, type Source, type Wish } from './rife.js';
import type { Size, Timed } from './plan.js';
import { Screen } from './screen.js';
import { Sound } from './sound.js';
import { Beat, Delay, MediaClock, NEARLY, Phase, shownAt, Turns, worthwhile, type Seen } from './timing.js';

export interface Status {
  visible: boolean; // our pictures are seen, not the element
  source: number; // frames per second of the video as it plays; 0 while unknown
  served: number; // pictures per second of the last seconds that had what belongs there: a new frame, one of the video, or the same as before where the video repeats one
  late: number; // those that had not, because the GPU still worked or the browser did not get to the page, share of 1
  missed: number; // of these since the start: the browser did not get to the page
  behind: number; // and here the GPU still worked
  level: string; // its name
  ms: number; // of the GPU per new frame
  p95: number;
  rate: number; // pictures per second that are to come; 0 while no new frames are made
  enough: boolean; // the video has so many frames that new ones would not be seen
  lowest: boolean; // no faster level will be taken by itself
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

// What is known of a GPU, a browser and a size of video from an earlier time: a start then needs only the level that was used last, and measures nothing
export interface Times {
  at: number; // Date.now() when it was measured
  alone: number[]; // ms per level, see Rife.choose
  level: string; // the last one that was chosen
}
export interface Known {
  get(of: string): Promise<Times | undefined>;
  keep(of: string, times: Times): void;
}
const AGAIN = 24 * 3600 * 1000; // ms after which the levels are measured again, while the video plays: the first time the GPU may have been busy with something else

// Everything for a video whose size is known: a device, the network, the player. It begins with the level of the last time, or else with the lowest; the others are compiled and, if their times are not
// known, measured while the video plays, by a second network, because measuring takes the place of the frames that are held. A phone has no room for two: there the element is seen for that moment.
// The canvas gets the size of the picture. less: how often the GPU has given up with this video, 0 to 3
export async function play(
  given: Pick<Options, 'model' | 'plan'> & {
    video: HTMLVideoElement;
    canvas: HTMLCanvasElement;
    less?: number;
    known?: Known;
    told?: (done: number, needed: number) => void; // kernels, until the first new frame can be made
  },
): Promise<Player> {
  const { video, canvas, model, plan, told, known, less = 0 } = given;
  const adapter = await navigator.gpu?.requestAdapter({ powerPreference: 'high-performance' });
  if (!adapter) throw new Error('This browser has no WebGPU', { cause: { is: 'no_webgpu' } });
  const { first = false, lines } = LESS[less] as { first?: boolean; lines?: number };
  const pixels = small() ? { width: screen.width * devicePixelRatio, height: screen.height * devicePixelRatio } : undefined;
  const device = await open(adapter, needs(adapter));
  const options = { model, plan, video: { ...sizeOf(video.videoWidth, video.videoHeight, pixels, lines), rgb: false }, fullRange: true };
  try {
    const rife = await Rife.open(device, options);
    const most = 2 * SHARE * (1000 / 60); // twice what a frame may take: a GPU that has been idle is slow at first
    const { vendor, architecture, device: name, description } = adapter.info;
    const { width, height } = options.video;
    const of = [vendor, architecture, name, description, navigator.userAgent, model.byteLength, `${width}x${height}`].join(' ');
    const before = first ? undefined : await known?.get(of);
    const level = rife.levels.findIndex((l) => l.name === before?.level);
    const alone: number[] = [];
    const goesOn = !!before?.alone[level];
    if (goesOn) {
      await rife.prepare(level, told);
      rife.choose(
        before.alone.slice(0, level + 1).map((ms, l) => (l === level ? ms : 0)),
        level,
      );
    } else {
      alone.push(await rife.time(0, 0, told));
      if (alone[0] > most)
        throw new Error(`This GPU is too slow for this video: ${Math.round(alone[0])} ms per frame`, { cause: { is: 'too_slow', ms: alone[0] } });
      rife.choose(alone);
    }
    const player = new Player(rife, video, canvas, goesOn ? level : 0);
    const fail = async (e: unknown) => player.fail(await causeOf(device, e));
    device.onuncapturederror = ({ error }) => void fail(error);
    void device.lost.then(({ reason, message }) => void (reason === 'destroyed' || fail(new Error(message))));
    const others = async () => {
      if (first) return;
      let times = before;
      if (goesOn && Date.now() - before!.at < AGAIN) await ready(player, rife, before!.alone);
      else {
        await (small() ? betterAlone(player, rife, alone, most, goesOn) : better(player, rife, options, alone, most, goesOn));
        times = { at: Date.now(), alone, level: '' };
      }
      player.chooses((level) => known?.keep(of, { ...times!, level }));
    };
    void others()
      .catch((e) => player.stopped || console.warn(e)) // the levels that are there go on
      .finally(() => setTimeout(() => (player.settled = true), Turns.SPAN));
    return player;
  } catch (e) {
    const cause = await causeOf(device, e);
    device.destroy();
    throw cause;
  }
}

const another = (rife: Rife, alone: number[], most: number) => rife.levels[alone.length]?.automatic && !(alone[alone.length - 1] > most);

// The others of the levels whose times are known: first those below, in case the one that plays is too slow today
async function ready(player: Player, rife: Rife, alone: number[]): Promise<void> {
  rife.calm();
  const { level } = player;
  const below = [...alone.keys()].filter((l) => l < level).reverse();
  for (const l of [...below, ...[...alone.keys()].slice(level + 1)]) {
    if (player.stopped) return;
    await rife.prepare(l);
  }
  rife.choose(alone, player.level);
}

// holds: the level that plays is one that is known to do
async function better(player: Player, rife: Rife, options: Options, alone: number[], most: number, holds: boolean): Promise<void> {
  const other = await Rife.open(rife.device, { ...options, calm: true });
  while (another(rife, alone, most)) {
    alone.push(await other.time(alone.length, REST));
    await rife.prepare(alone.length - 1); // the browser still has these pipelines
    if (alone.length > player.level) rife.choose(alone, holds ? player.level : -1);
  }
  other.destroy();
}

async function betterAlone(player: Player, rife: Rife, alone: number[], most: number, holds: boolean): Promise<void> {
  rife.calm();
  while (another(rife, alone, most) && !player.stopped) {
    await rife.prepare(alone.length);
    alone.push(await player.aside(() => rife.time(alone.length)));
    if (alone.length > player.level) rife.choose(alone, holds ? player.level : -1);
  }
}

export class Player {
  private readonly screen: Screen;
  private readonly clock = new MediaClock();
  private readonly delay = new Delay();
  private readonly phase = new Phase();
  private frames: (Seen & { shown?: boolean })[] = [];
  private next = 1; // number of the next frame
  private readonly beat = new Beat();
  private presented = 0; // frames of the video so far
  private ticked = 0; // the last picture of the page
  private told?: (level: string) => void;
  private readonly sound: Sound;
  private readonly waiting: { time: number; planes: GPUTexture[] }[] = []; // frames that are kept because the sound comes later than our picture
  private hold = 0; // s that they are to wait
  private held = 0; // and do; it follows slowly
  private busy = 0;
  private took = Infinity; // ms of the GPU for the last new frame
  private done = 0; // when it was ready
  private last = '';
  private still = 0; // ms since the canvas last got what belongs there
  private readonly away: Animation;
  private alive = 0; // when the page last had its turn
  private old = false; // what is on the canvas is from before the page was held up
  private cuts = 0; // how often `interrupted` was called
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
  private pending = 0; // ms of the frames that were taken since the last new one
  private running = true;
  private readonly turns = new Turns();
  onerror: (e: unknown) => void = (e) => console.error(e);
  private picked: number; // the last level that was not wanted by name
  // told: gets the level that was chosen by the time that the GPU takes, now and whenever it is another one
  chooses(told: (level: string) => void): void {
    this.told = told;
    told(this.rife.levels[this.picked].name);
  }

  // rife: opened with fullRange, for the size of the video, with a level to choose
  constructor(
    private readonly rife: Rife,
    private readonly video: HTMLVideoElement,
    private readonly canvas: HTMLCanvasElement,
    public level = 0, // that is in use
  ) {
    this.picked = level;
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
    const { served, late, missed, behind, ms, p95 } = this.turns.over(performance.now());
    return {
      visible: this.visible,
      source: this.delay.rate * this.video.playbackRate,
      served,
      late,
      missed,
      behind,
      level: this.rife.levels[this.level].name,
      ms,
      p95,
      rate: this.helps ? this.rate : 0,
      enough: this.gap > 0 && this.gap / this.video.playbackRate <= NEARLY * this.pace,
      lowest: this.wish.stays || !this.level,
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
    this.turns.add(now, kind, ms);
    this.show(true);
  }
  // The same picture again belongs there
  private stays(now: number): void {
    this.still = 0;
    if (this.visible) this.turns.add(now, 'kept');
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
    if (on && !this.visible) this.turns.begin(performance.now());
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

  // Pictures of ours per second
  private get rate(): number {
    return this.beat.refresh / this.beat.step;
  }
  // s between two of them
  private get pace(): number {
    return Math.min(1 / this.rate, SLOWEST);
  }
  private get gap(): number {
    return this.delay.seconds / Delay.GAPS;
  }

  private readonly drawn = (now: number): void => {
    if (!this.running) return;
    requestAnimationFrame(this.drawn);
    const real = performance.now();
    const stalled = real - this.alive > HELD_UP;
    if (stalled) this.old = true;
    this.alive = real;
    if (!this.old) this.away.currentTime = 0;
    if (real - now > STALL) return; // the picture that was due before the page was held up
    this.still += Math.min(STALL, now - this.ticked);
    this.ticked = now;
    // While a video lies open Chrome draws the page only as often as that has frames
    const due = this.beat.due(now, this.visible);
    if (!due || this.video.paused) return;
    // With calls on their way the GPU is behind, not the video
    if (this.visible && !this.busy && this.still > Math.max(STILL, (4000 * this.gap) / this.video.playbackRate)) return this.interrupted();
    const at = this.clock.at(now);
    if (at === undefined || !this.helps) return;
    // A page that is held up once says nothing of the level. One that the browser does not get to in time, again and again, shares the GPU with too much
    for (let missed = 1; missed < due && this.visible; ++missed) {
      this.turns.add(now, 'missed');
      if (!stalled) this.rife.turn(true);
    }
    const step = 1 / this.rate;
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
      this.rife.turn(false);
      const { id } = what.frame;
      const planes = this.rife.planesOf(id);
      if (!planes) return;
      if (`${id}` !== this.last) {
        this.screen.showFrame(planes);
        this.last = `${id}`;
        this.fresh();
        this.drawnAt(now, 'given', 0);
      } else if (time <= this.frames[this.frames.length - 1].time) this.stays(now);
      return;
    }
    const full = this.busy >= MOST || (this.busy >= AHEAD && (this.busy + 1) * this.took > 1000 * this.pace);
    if (full || !this.rife.planesOf(what.a.id) || !this.rife.planesOf(what.b.id)) {
      this.turns.add(now, 'behind');
      this.rife.turn(true);
      return;
    }
    this.rife.turn(false);
    const { a, b, t } = what;
    // Within one picture of ours, also where every second one is a frame of the video: the browser's own drawing waits for the same GPU
    if (this.wish.stays) this.level = this.wish.level;
    else {
      const level = this.rife.pick(1000 * this.pace * SHARE, this.wish.level);
      if (level >= 0 && level !== this.picked) this.told?.(this.rife.levels[(this.picked = level)].name);
      this.level = this.picked;
    }
    this.last = '';
    this.fresh();
    ++this.busy;
    const { level, cuts } = this;
    const asked = performance.now();
    const held = (id: number) => ({ id, source: () => {} }); // `take` has read it
    this.rife
      .interpolate(held(a.id), held(b.id), t, level, (encoder) => this.screen.showOutput(encoder))
      .then((told) => {
        const ready = performance.now();
        // Not every browser tells it: then it is the time since the GPU had nothing else to do
        const all = (this.took = told ? told + this.pending : ready - Math.max(asked, this.done));
        this.done = ready;
        this.pending = 0;
        this.rife.took(level, a.id, b.id, all);
        if (cuts === this.cuts) this.drawnAt(performance.now(), 'new', all); // else the video has gone elsewhere meanwhile
      })
      .catch((e) => this.fail(e))
      .finally(() => --this.busy);
  };
}
