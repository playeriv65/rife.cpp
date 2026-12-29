// New frames between those of a video, drawn on a canvas. It knows no page: frames and what happens to the video come in, so it runs in a worker (drawing_worker.ts), where nothing that the page does
// holds it up, or, where that cannot be, in the page itself
import { wanted, type Kept } from './choice.js';
import { causeOf, open, PIPELINE } from './gpu.js';
import { BITS, type Hdr } from './hdr.js';
import { needs, Rife, type Options, type Source, type Wish } from './rife.js';
import { Screen } from './screen.js';
import { know, sharing, type Sharing } from './sharing.js';
import { Beat, Delay, MediaClock, NEARLY, Phase, shownAt, Slack, Turns, worthwhile, type Seen, type PerSecond } from './timing.js';
import { wait } from './wait.js';

export interface Status {
  visible: boolean; // our pictures are seen, not the element
  source: number; // frames per second of the video as it plays; 0 while unknown
  served: number; // pictures per second of the last seconds that had what belongs there: a new frame, one of the video, or the same as before where the video repeats one
  late: number; // those that had not, because the GPU still worked or the browser did not get to the page, share of 1
  missed: number; // of these since the start: the browser did not get to the page, or not to the worker
  behind: number; // and here the GPU still worked
  turns: PerSecond; // of the last seconds
  level: string; // its name
  ms: number; // of the GPU per new frame
  p95: number;
  rate: number; // pictures per second that are to come; 0 while no new frames are made
  enough: boolean; // the video has so many frames that new ones would not be seen
  lowest: boolean; // no faster level will be taken by itself
  presets: Record<string, string>; // the level of each, by the test of RIFE Kit if there is one
  settled: boolean; // all levels are ready: until then some pictures come late because of the compiler
  delay: number; // s
}

// One frame of the video
export interface Arrived {
  time: number; // s, in the video
  now: number; // ms, when the browser showed it
  frames: number; // that the video has gone on by; more than 1: the page was not told of all
  rate: number; // of playback
}
// What the page is told
export interface Place {
  seen(on: boolean, cut: number): void; // the canvas has the picture that belongs there, or no longer; cut: the last one that is known here
  wants(on: boolean): void; // frames are of use; at first they are
  behind(seconds: number): void; // the picture is behind the video by this, and the sound is to be too
  alive?(): void; // at every turn, as long as the canvas may stay. Without it the canvas is made transparent when it runs out of frames
  failed(e: unknown): void;
}
export interface Given extends Pick<Options, 'model' | 'plan'> {
  width: number; // of our picture
  height: number;
  first: boolean; // the first level only
  phone: boolean; // no room for two networks
  hdr?: Hdr; // the film is, and it is to be seen so
}

// What is known of a GPU, a browser and a size of video from an earlier time: a start then needs only the level that was used last, and measures nothing
export interface Times {
  at: number; // Date.now() when it was measured
  alone: number[]; // ms per level, see Rife.choose
  level: string; // the last one that was chosen
  sharing: Sharing;
}
export interface Known {
  get(of: string): Promise<Times | undefined>;
  keep(of: string, times: Times): void;
}
const AGAIN = 24 * 3600 * 1000; // ms after which the levels are measured again, while the video plays: the first time the GPU may have been busy with something else
const SHARE = 0.6; // of the time between two pictures that the GPU may work for them: other programs draw too
const REST = 50; // ms between two measurements while the video plays
const AHEAD = 2; // calls on their way; more only if the GPU does them within one picture: on full screen the browser's own work on it lies in between
const MOST = 4;
const REPEATS = 24; // frames
const STILL = 250; // ms, or four gaps between frames: when the video has given nothing new to draw for so long, the element itself is shown
const GONE = 1000; // ms
const STALL = 50; // ms: what a picture takes longer is the browser's, as on the way to full screen, and the video had no turn
export const HELD_UP = 64; // ms without the picture that belongs there, after which the element is seen
const SLOWEST = 1 / 48; // s between two pictures of a screen: one that is slow for a moment is no screen with 30 per second, which would need no new frames
const SLOWLY = 0.02; // the picture runs at most by so much faster or slower than the video to get to its place
const SLOW = 47.5; // turns per second: no screen has fewer, except for a few that show a film with 24
const TICK = 1000 / 60; // ms
const TOLD = 0.004; // s: a smaller change of what the sound has to wait is not worth a message

// Everything for a video whose size is known: a device, the network. It begins with the level of the last time, or else with the lowest; the others are compiled and, if their times are not
// known, measured while the video plays, by a second network, because measuring takes the place of the frames that are held. A phone has no room for two: there the element is seen for that moment.
// told: kernels, until the first new frame can be made
export async function begin(
  given: Given,
  canvas: HTMLCanvasElement | OffscreenCanvas,
  place: Place,
  known?: Known,
  told?: (done: number, needed: number) => void,
): Promise<Drawing> {
  const { model, plan, width, height, first, phone, hdr } = given;
  const adapter = await navigator.gpu?.requestAdapter({ powerPreference: 'high-performance' });
  if (!adapter) throw new Error('This browser has no WebGPU', { cause: { is: 'no_webgpu' } });
  const device = await open(adapter, needs(adapter));
  const options = { model, plan, video: { width, height, rgb: false, bits: hdr ? BITS : 8 }, fullRange: true };
  try {
    const most = 2 * SHARE * (1000 / 60); // twice what a frame may take: a GPU that has been idle is slow at first
    const { vendor, architecture, device: name, description } = adapter.info;
    const of = [vendor, architecture, name, description, navigator.userAgent, model.byteLength, `${width}x${height}`, ...(hdr ? ['HDR'] : [])].join(' ');
    const kept = await known?.get(of);
    if (kept?.sharing) know(kept.sharing);
    const before = first ? undefined : kept;
    const rife = await Rife.open(device, options);
    const shared = await sharing(device);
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
      if (alone[0] > most) alone[0] = await rife.timeBusy(0);
      if (alone[0] > most)
        throw new Error(`This GPU is too slow for this video: ${Math.round(alone[0])} ms per frame`, { cause: { is: 'too_slow', ms: alone[0] } });
      rife.choose(alone);
    }
    const drawing = new Drawing(rife, canvas, place, goesOn ? level : 0, hdr);
    const fail = async (e: unknown) => drawing.fail(await causeOf(device, e));
    device.onuncapturederror = ({ error }) => void fail(error);
    void device.lost.then(({ reason, message }) => void (reason === 'destroyed' || fail(new Error(message))));
    const others = async () => {
      if (first) return;
      let times = before;
      if (goesOn && Date.now() - before!.at < AGAIN) await ready(drawing, rife, before!.alone);
      else {
        await (phone ? betterAlone(drawing, rife, alone, most, goesOn) : better(drawing, rife, options, alone, most, goesOn));
        times = { at: Date.now(), alone, level: '', sharing: shared };
      }
      drawing.chooses((level) => known?.keep(of, { ...times!, level, sharing: shared }));
    };
    void others()
      .catch((e) => drawing.stopped || console.warn(e)) // the levels that are there go on
      .finally(() => wait(Turns.SPAN).then(() => (drawing.settled = true)));
    return drawing;
  } catch (e) {
    const cause = await causeOf(device, e);
    device.destroy();
    throw cause;
  }
}

const another = (rife: Rife, alone: number[], most: number) => rife.levels[alone.length]?.automatic && !(alone[alone.length - 1] > most);

// The others of the levels whose times are known: first those below, in case the one that plays is too slow today
async function ready(drawing: Drawing, rife: Rife, alone: number[]): Promise<void> {
  rife.calm();
  const { level } = drawing;
  const below = [...alone.keys()].filter((l) => l < level).reverse();
  for (const l of [...below, ...[...alone.keys()].slice(level + 1)]) {
    if (drawing.stopped) return;
    await rife.prepare(l);
  }
  rife.choose(alone, drawing.level);
}

// holds: the level that plays is one that is known to do
async function better(drawing: Drawing, rife: Rife, options: Options, alone: number[], most: number, holds: boolean): Promise<void> {
  const other = await Rife.open(rife.device, { ...options, calm: true });
  while (another(rife, alone, most)) {
    alone.push(await other.time(alone.length, REST));
    await rife.prepare(alone.length - 1); // the browser still has these pipelines
    if (alone.length > drawing.level) rife.choose(alone, holds ? drawing.level : -1);
  }
  other.destroy();
}

async function betterAlone(drawing: Drawing, rife: Rife, alone: number[], most: number, holds: boolean): Promise<void> {
  rife.calm();
  while (another(rife, alone, most) && !drawing.stopped) {
    await rife.prepare(alone.length);
    alone.push(await drawing.aside(() => rife.time(alone.length)));
    if (alone.length > drawing.level) rife.choose(alone, holds ? drawing.level : -1);
  }
}

export class Drawing {
  private readonly screen: Screen;
  private readonly clock = new MediaClock();
  private readonly delay = new Delay();
  private readonly phase = new Phase();
  private readonly slack = new Slack();
  private readonly beat = new Beat();
  private readonly turns = new Turns();
  private frames: Seen[] = [];
  private next = 1; // number of the next frame
  private readonly waiting: { time: number; planes: GPUTexture[] }[] = []; // frames that are kept because their time has not come
  private loading: Promise<unknown> = Promise.resolve();
  private hold = 0; // s that they are to wait for the sound
  private audible = false; // the sound of the video is heard and cannot be put off
  private held = 0; // s that they do wait; it follows slowly
  private told = 0; // s: the last `behind`
  private rated = 1; // rate of playback
  private busy = 0;
  private took = Infinity; // ms of the GPU for the last new frame
  private done = 0; // when it was ready
  private last = ''; // what is on the canvas, if it is a frame of the video
  private still = 0; // ms since the canvas last got what belongs there
  private ticked = 0; // the last turn
  private real = 0; // when that was
  private seen = false; // the canvas, as far as it goes by us
  private old = false; // what is on the canvas is from before a stall
  private clear = false; // it is transparent, because the frames have run out
  private cut = 0; // the last one of the page
  private cuts = 0; // and all, also those of our own
  private helps = false; // new frames are wanted for this rate, and the video is on the page
  private wants = true; // what the page knows of that
  private makes = true;
  private elsewhere = false;
  private repeats = 0; // frames for which no run is begun early, because one before them was a repeated one
  private pending = 0; // ms of the frames that were taken since the last new one
  private running = true;
  private timer = 0; // gives the turns instead of the screen
  private wish: Wish = { level: Infinity, stays: false };
  private compiles?: Promise<void>;
  private kept: Kept = {};
  private of: Record<string, string> = {};
  private picked: number; // the last level that was not wanted by name
  private keep?: (level: string) => void;
  settled = false;

  // rife: opened with fullRange, for the size of the picture, with a level to choose
  constructor(
    private readonly rife: Rife,
    private readonly canvas: HTMLCanvasElement | OffscreenCanvas,
    private readonly place: Place,
    public level = 0, // that is in use
    private readonly hdr?: Hdr,
  ) {
    this.picked = level;
    this.screen = new Screen(rife, canvas, (e) => this.fail(e), hdr);
    this.presets();
    requestAnimationFrame(this.turn);
  }

  // told: gets the level that was chosen by the time that the GPU takes, now and whenever it is another one
  chooses(told: (level: string) => void): void {
    this.keep = told;
    told(this.rife.levels[this.picked].name);
  }
  // The network does something else for a moment, and the element is seen
  async aside<T>(work: () => Promise<T>): Promise<T> {
    this.elsewhere = true;
    this.interrupted();
    try {
      return await work();
    } finally {
      this.elsewhere = false;
    }
  }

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
  // The same by what RIFE Kit keeps
  choose(kept: Kept): void {
    this.kept = kept;
    this.presets();
    this.wanted = this.nameOf(kept.level);
  }
  private nameOf(level?: string): string {
    const { width, height } = this.canvas;
    return wanted({ ...this.kept, level }, Math.min(width, height), (items) => this.rife.presetsBy(items));
  }
  private presets(): void {
    const { rife } = this;
    this.of = Object.fromEntries(['smooth', 'balanced', 'quality'].map((preset) => [preset, rife.levels[rife.find(this.nameOf(preset)).level].name]));
  }

  status(): Status {
    const { served, late, missed, behind, ms, p95, turns } = this.turns.over(performance.now());
    return {
      visible: this.seen,
      source: this.delay.rate * this.rated,
      served,
      late,
      missed,
      behind,
      turns,
      level: this.rife.levels[this.level].name,
      ms,
      p95,
      rate: this.helps ? this.rate : 0,
      enough: this.gap > 0 && this.gap / this.rated <= NEARLY * this.pace,
      lowest: this.wish.stays || !this.level,
      presets: this.of,
      settled: this.settled,
      delay: this.delay.seconds + this.slack.seconds * this.rated,
    };
  }
  // Without new frames everything stays ready
  set on(on: boolean) {
    this.makes = on;
    if (on || !this.helps) return;
    this.help(false);
    this.behind();
  }
  // hold: s that the picture has to wait for the sound. audible: more delay would be heard
  sound(hold: number, audible: boolean): void {
    this.hold = hold;
    this.audible = audible;
  }

  get stopped(): boolean {
    return !this.running;
  }
  fail(e: unknown): void {
    if (!this.running) return;
    this.stop();
    this.place.failed(e);
  }
  stop(): void {
    if (!this.running) return;
    this.running = false;
    clearTimeout(this.timer);
    this.screen.close();
    this.rife.destroy();
    this.rife.device.destroy();
  }

  private help(on: boolean): void {
    if (this.helps && !on) this.interrupted();
    this.helps = on;
    if (this.wants !== on) this.place.wants((this.wants = on));
  }
  private behind(): void {
    const seconds = this.helps ? this.delay.seconds / this.rated + this.slack.seconds : 0;
    if (Math.abs(seconds - this.told) > TOLD || (!seconds && this.told)) this.place.behind((this.told = seconds));
  }

  private drawnAt(now: number, kind: 'new' | 'given', ms: number): void {
    if (!this.seen) {
      this.turns.begin(performance.now());
      this.seen = true;
      this.place.seen(true, this.cut);
    }
    this.turns.add(now, kind, ms);
  }
  // The same picture again belongs there
  private stays(now: number): void {
    this.still = 0;
    if (this.seen) this.turns.add(now, 'kept');
  }
  // The canvas gets a new picture
  private fresh(): void {
    this.still = 0;
    this.old = false;
    if (this.clear) this.screen.opaque(!(this.clear = false));
    this.place.alive?.();
  }
  // The page cannot take the canvas away while it is held up
  private runsOut(now: number): void {
    if (this.seen) this.turns.add(now, 'missed');
    if (this.place.alive || this.clear) return;
    this.screen.opaque(!(this.clear = true));
    this.last = '';
  }

  // The video goes elsewhere, or stops. The page has taken the canvas away already
  cutAt(cut: number): void {
    this.cut = cut;
    this.seen = false;
    this.interrupted();
  }
  // The element itself shows what it has now, until frames follow each other again
  private interrupted(): void {
    ++this.cuts;
    if (this.seen) this.place.seen((this.seen = false), this.cut);
    this.frames = [];
    this.clock.reset();
    this.delay.reset();
    this.last = '';
    for (const { planes } of this.waiting.splice(0)) this.screen.free(planes);
  }

  // source: is read before this returns; none if frames are of no use; for HDR a VideoFrame
  arrived({ time, now, frames, rate }: Arrived, source?: VideoFrame | HTMLVideoElement): void {
    if (!this.running || this.elsewhere) return;
    this.rated = rate;
    const newest = this.waiting[this.waiting.length - 1] ?? this.frames[this.frames.length - 1];
    if (newest && time <= newest.time) this.interrupted();
    else if (newest) this.slack.arrived(performance.now(), ((this.clock.at(performance.now()) ?? time) - newest.time) / rate);
    this.clock.told(time, now, rate);
    this.delay.arrived(time, Math.max(1, frames));
    this.help(this.makes && worthwhile(this.gap / rate, this.pace));
    this.behind();
    if (!this.helps || !source) return;
    if (this.hdr) return this.loaded(time, source as VideoFrame);
    this.enter(time, (encoder, planes) => this.screen.read(encoder, source, planes));
  }
  // The planes of a film in HDR can take some ms to come; the frames keep their order
  private loaded(time: number, frame: VideoFrame): void {
    const { cuts } = this;
    const loading = this.screen.load(frame);
    this.loading = Promise.all([loading, this.loading])
      .then(([{ source, drop }]) => {
        if (this.running && cuts === this.cuts) this.enter(time, source);
        else drop();
      })
      .catch((e) => this.fail(e));
  }
  private enter(time: number, source: Source): void {
    if (this.hold || this.held || this.slack.seconds || this.waiting.length) this.waiting.push({ time, planes: this.screen.keep(source) });
    else this.take(time, source);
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
        this.repeats = frame.change === 'same' ? REPEATS : this.repeats - 1;
      })
      .catch((e) => this.fail(e));
    // Between a frame and the same one again the network has nothing to do, and that is known too late
    if (!before || !this.seen || this.repeats > 0) return;
    if (this.rife.ahead(before.id, frame.id, this.level)) this.goOn();
  }

  // A part of the run that was begun, behind every picture: so none waits for all of it
  private goOn(): void {
    this.rife
      .goOn()
      .then((ms) => void (this.pending += ms))
      .catch((e) => this.fail(e));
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

  private readonly turn = (now: number): void => {
    if (!this.running) return;
    if (this.timer) return;
    requestAnimationFrame(this.turn);
    this.draw(now);
    // Chrome may give a worker no more turns than the video has frames, as long as nothing else on the page moves. Then a clock gives them
    if (!this.place.alive && this.beat.refresh < SLOW) this.tick(performance.now());
  };
  private tick(due: number): void {
    const next = Math.max(due + TICK, performance.now());
    this.beat.clocked(1000 / TICK);
    this.timer = setTimeout(() => {
      if (!this.running) return;
      this.tick(next);
      this.draw(performance.now());
    }, next - performance.now());
  }

  private draw(now: number): void {
    const real = performance.now();
    const stalled = real - this.real > HELD_UP;
    this.real = real;
    if (stalled) this.old = true;
    if (!this.old) this.place.alive?.();
    if (real - now > STALL) return; // the picture that was due before the page was held up
    this.still += Math.min(STALL, now - this.ticked);
    this.ticked = now;
    // While a video lies open Chrome draws only as often as that has frames
    const due = this.beat.due(now, this.seen && !this.timer);
    if (!due) return;
    // With calls on their way the GPU is behind, not the video
    // While the canvas is transparent the element is seen already, and the frames may go on where they were
    const long = this.clear ? GONE : Math.max(STILL, (4000 * this.gap) / this.rated);
    if (this.seen && !this.busy && this.still > long) return this.interrupted();
    const at = this.clock.at(now);
    if (at === undefined || !this.helps) return;
    // A stall says nothing of the level. When the browser does not get to it in time, again and again, the GPU is shared with too much
    for (let missed = 1; missed < due && this.seen; ++missed) {
      this.turns.add(now, 'missed');
      if (!stalled) this.rife.turn(true);
    }
    const step = 1 / this.rate;
    this.slack.follow(now, this.delay.seconds / this.rated, this.gap / this.rated, !this.audible && !this.place.alive, step);
    this.behind();
    const hold = this.hold + this.slack.seconds;
    this.held = this.seen ? this.held + Math.max(-SLOWLY * step, Math.min(SLOWLY * step, hold - this.held)) : hold;
    const reached = at - this.held * this.rated;
    while (this.waiting.length && this.waiting[0].time < reached + step / 2) {
      const { time, planes } = this.waiting.shift()!;
      this.take(time, (encoder, to) => planes.forEach((p, i) => encoder.copyTextureToTexture({ texture: p }, { texture: to[i] }, [p.width, p.height])));
      this.screen.free(planes);
    }
    const time = reached - this.delay.seconds - this.phase.seconds;
    const what = shownAt(this.frames, time);
    if (!what) return;
    this.phase.shown(this.frames, time, step * this.rated, this.gap);
    if ('frame' in what) {
      this.rife.turn(false);
      const { id } = what.frame;
      const over = (time - this.frames[this.frames.length - 1].time) / this.rated; // s since the frames ran out
      if (over > HELD_UP / 1000) return this.runsOut(now);
      const planes = this.rife.planesOf(id);
      if (!planes) return;
      if (`${id}` !== this.last) {
        this.fresh();
        this.screen.showFrame(planes);
        this.last = `${id}`;
        this.drawnAt(now, 'given', 0);
      } else if (over <= 0) this.stays(now);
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
      if (level >= 0 && level !== this.picked) this.keep?.(this.rife.levels[(this.picked = level)].name);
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
        this.took = told || ready - Math.max(asked, this.done);
        const all = told ? told + this.pending : this.took;
        this.done = ready;
        this.pending = 0;
        this.rife.took(level, a.id, b.id, all);
        if (cuts === this.cuts) this.drawnAt(performance.now(), 'new', all); // else the video has gone elsewhere meanwhile
      })
      .catch((e) => this.fail(e))
      .finally(() => --this.busy);
    this.goOn();
  }
}
