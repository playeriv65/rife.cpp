// Plays the frames of a <video> with new ones between them on a canvas of its own. The video element goes on by itself and stays the source of picture, sound and time;
// the canvas runs a little behind it, because a new frame needs the next one too, and the sound is held back by as much.
import { needs, Rife, type Options } from './rife.js';
import { Screen } from './screen.js';
import { Delay, every, MediaClock, refreshRate, shownAt, type Seen } from './timing.js';

export interface Status {
  shown: number; // new frames per second of the last seconds, and frames of the video as they are
  given: number;
  late: number; // pictures of the screen that came while the GPU still worked, share of 1
  level: number;
  ms: number; // of the GPU per new frame
  delay: number; // s
}

const SHARE = 0.6; // of the time between two pictures that the GPU may work for them: other programs draw too
const AHEAD = 2; // calls on their way; more would only wait

// Everything for a video whose size is known: a device, the network measured on it, the player. The canvas gets the size of the video
export async function play(given: Pick<Options, 'model' | 'plan'> & { video: HTMLVideoElement; canvas: HTMLCanvasElement }): Promise<Player> {
  const { video, canvas, model, plan } = given;
  const adapter = await navigator.gpu?.requestAdapter({ powerPreference: 'high-performance' });
  if (!adapter) throw new Error('This browser has no WebGPU');
  const device = await adapter.requestDevice(needs(adapter));
  const [width, height] = [video.videoWidth, video.videoHeight];
  try {
    const rife = await Rife.open(device, { model, plan, video: { width, height, rgb: false }, fullRange: true });
    await rife.measure();
    const player = new Player(rife, video, canvas);
    void device.lost.then(({ reason, message }) => reason === 'destroyed' || player.fail(new Error(message)));
    return player;
  } catch (e) {
    device.destroy();
    throw e;
  }
}

export class Player {
  private readonly screen: Screen;
  private readonly clock = new MediaClock();
  private readonly delay = new Delay();
  private frames: (Seen & { shown?: boolean })[] = [];
  private next = 1; // number of the next frame
  private ticks: number[] = [];
  private tick = 0;
  private step = 1; // pictures of the screen per picture of ours
  private level = 0;
  private busy = 0;
  private last = '';
  private pending = 0; // ms of the frames that were taken since the last new one
  private running = true;
  private sound?: { context: AudioContext; delay: DelayNode };
  private readonly counts: { at: number; kind: 'new' | 'given' | 'late'; ms: number }[] = [];
  onerror: (e: unknown) => void = (e) => console.error(e);

  // rife: opened with fullRange, for the size of the video, and measured
  constructor(
    private readonly rife: Rife,
    private readonly video: HTMLVideoElement,
    private readonly canvas: HTMLCanvasElement,
  ) {
    this.screen = new Screen(rife, canvas);
    this.show(false);
    for (const event of ['seeking', 'pause', 'emptied', 'ended']) video.addEventListener(event, this.interrupted);
    video.requestVideoFrameCallback(this.arrived);
    requestAnimationFrame(this.drawn);
  }

  // Holds the sound back as long as the picture. Only on a click or key, browsers want that; the element's sound goes through here from then on
  delaySound(): void {
    if (this.sound) return;
    const context = new AudioContext({ latencyHint: 'playback' });
    const delay = context.createDelay(1);
    context.createMediaElementSource(this.video).connect(delay).connect(context.destination);
    this.sound = { context, delay };
    this.video.addEventListener('play', () => void context.resume());
    void context.resume();
  }

  status(): Status {
    const since = performance.now() - 2000;
    while (this.counts.length && this.counts[0].at < since) this.counts.shift();
    const of = (kind: string) => this.counts.filter((c) => c.kind === kind);
    const made = of('new');
    return {
      shown: made.length / 2,
      given: of('given').length / 2,
      late: of('late').length / Math.max(1, this.counts.length),
      level: this.level,
      ms: made.reduce((x, c) => x + c.ms, 0) / Math.max(1, made.length),
      delay: this.delay.seconds,
    };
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
    for (const event of ['seeking', 'pause', 'emptied', 'ended']) this.video.removeEventListener(event, this.interrupted);
    if (this.sound) this.sound.delay.delayTime.value = 0;
    this.rife.destroy();
    this.rife.device.destroy();
  }

  private show(on: boolean): void {
    this.canvas.style.visibility = on ? 'visible' : 'hidden';
  }
  // The element itself shows what it has now, until frames follow each other again
  private readonly interrupted = (): void => {
    this.show(false);
    this.frames = [];
    this.clock.reset();
    this.delay.reset();
    this.last = '';
  };

  private readonly arrived = (now: number, { mediaTime, expectedDisplayTime }: VideoFrameCallbackMetadata): void => {
    if (!this.running) return;
    this.video.requestVideoFrameCallback(this.arrived);
    if (this.video.paused || this.video.seeking) return;
    if (this.frames.length && mediaTime <= this.frames[this.frames.length - 1].time) this.interrupted();
    this.clock.told(mediaTime, Math.max(now, expectedDisplayTime), this.video.playbackRate);
    this.delay.arrived(mediaTime, (this.step / this.refresh()) * this.video.playbackRate);
    if (this.sound) this.sound.delay.delayTime.value = this.delay.seconds / this.video.playbackRate;
    const frame: Seen = { id: this.next++, time: mediaTime };
    const before = this.frames[this.frames.length - 1];
    this.frames.push(frame);
    if (this.frames.length > 3) this.frames.shift(); // the network holds three
    try {
      this.rife
        .take({ id: frame.id, source: (encoder, planes) => this.screen.read(encoder, this.video, planes) }, this.level)
        .then((ms) => {
          this.pending += ms;
          if (before) frame.change = this.rife.change(before.id, frame.id);
        })
        .catch(() => {}); // it was not compared in time: then it follows
    } catch (e) {
      this.fail(e);
    }
  };

  private refresh(): number {
    return this.ticks.length > 10 ? refreshRate(this.ticks) : 60;
  }

  private readonly drawn = (now: number): void => {
    if (!this.running) return;
    requestAnimationFrame(this.drawn);
    this.ticks.push(now);
    if (this.ticks.length > 60) this.ticks.shift();
    if (++this.tick % 60 === 0) this.step = every(this.refresh());
    if (this.tick % this.step || this.video.paused) return;
    const time = this.clock.at(now);
    const what = time === undefined ? undefined : shownAt(this.frames, time - this.delay.seconds);
    if (!what) return;
    if ('frame' in what) {
      const key = `${what.frame.id}`;
      const planes = this.rife.planesOf(what.frame.id);
      if (key === this.last || !planes) return;
      this.last = key;
      this.screen.showFrame(planes);
      this.counts.push({ at: now, kind: 'given', ms: 0 });
      this.show(true);
      return;
    }
    if (this.busy >= AHEAD) {
      this.counts.push({ at: now, kind: 'late', ms: 0 });
      return;
    }
    const { a, b, t } = what;
    const step = (1000 / this.refresh()) * this.step;
    const others = ((b.time - a.time) * 1000) / this.video.playbackRate / step; // pictures from one frame to the next, of which one may be the frame itself
    this.level = this.rife.pick(step * SHARE * (others > 1.5 ? others / (others - 1) : 1));
    this.last = '';
    ++this.busy;
    const level = this.level;
    const held = (id: number) => ({
      id,
      source: () => {
        throw new Error('a frame is gone');
      },
    });
    this.rife
      .interpolate(held(a.id), held(b.id), t, level, (encoder) => this.screen.showOutput(encoder))
      .then((ms) => {
        const all = ms + this.pending;
        this.pending = 0;
        this.rife.took(level, a.id, b.id, all);
        this.counts.push({ at: performance.now(), kind: 'new', ms: all });
        this.show(true);
      })
      .catch((e) => this.fail(e))
      .finally(() => --this.busy);
  };
}
