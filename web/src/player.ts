// Plays the frames of a <video> with new ones between them on a canvas of its own. The video element goes on by itself and stays the source of picture, sound and time;
// the canvas runs a little behind it, because a new frame needs the next one too, and the sound is held back by as much. This is what the page does of it: it hands every frame over to drawing.ts, says
// when the video goes elsewhere, and lets the sound wait. While the video plays it asks for no picture of the page: with much on it, as texts that fly over the video, every one of these is work
import type { Kept } from './choice.js';
import { begin, HELD_UP, type Arrived, type Drawing, type Given, type Known, type Status as Drawn } from './drawing.js';
import type { Asked, Told } from './drawing_worker.js';
import { small } from './gpu.js';
import { hdrOf } from './hdr.js';
import type { Options } from './rife.js';
import { Sound } from './sound.js';
import { wait } from './wait.js';

export type { Known, Times } from './drawing.js';
export { highRange } from './hdr.js';
export { remains } from './sound.js';
export type Status = Drawn & { apart: boolean }; // apart: drawn in a worker

const LESS = [{}, { first: true }, { first: true, lines: 720 }, { first: true, lines: 480 }];

export type Size = { width: number; height: number };

// The size of our picture: on a phone no larger than its screen, which would only show less of it and keep more. Even, for the planes of colour
export function sizeOf(width: number, height: number, screen?: { width: number; height: number }, lines = Infinity): Size {
  const [long, short] = screen ? [Math.max(screen.width, screen.height), Math.min(screen.width, screen.height)] : [Infinity, Infinity];
  const share = Math.min(1, long / Math.max(width, height), short / Math.min(width, height), lines / Math.min(width, height));
  const even = (n: number) => 2 * Math.round((n * share) / 2);
  return share < 1 ? { width: even(width), height: even(height) } : { width, height };
}

// Whether a network that is open for one size of picture does for another one too: it has the same shape, and is not so much smaller that the GPU would work for nothing
const NEAR = 0.75; // 576 lines where 720 are open
export const holds = (open: Size, next: Size): boolean =>
  next.width <= open.width &&
  next.height <= open.height &&
  next.height >= NEAR * open.height &&
  Math.abs((next.width * open.height) / (next.height * open.width) - 1) < 0.01;

const EVENTS = ['seeking', 'pause', 'emptied', 'ended', 'waiting', 'enterpictureinpicture'];
const ANSWERS = 3000; // ms in which a worker has to say that it can draw
const WORKER = 'drawing_worker.js';
const AWAY = 10000; // ms that the animation below lasts, and then stays

// What of a Drawing the page uses, wherever that is
type Far = Pick<Drawing, 'arrived' | 'cutAt' | 'sound' | 'choose' | 'stop'> & { status(): Drawn } & { on: boolean; wanted: string };
type Tells = { seen(on: boolean, cut: number): void; wants(on: boolean): void; behind(seconds: number): void; failed(e: unknown): void };

// The part of an extension in a page may start no worker from its own files, nor a page from those of another site, but one of the page that reads them. A bundler that puts
// everything into the files of the page (webpack) leaves `file:` here
const elsewhere = async (): Promise<string | undefined> => {
  const here = new URL(import.meta.url);
  return here.origin === location.origin || here.protocol === 'file:' ? undefined : `import ${JSON.stringify(new URL(WORKER, here).href)};`;
};

// A Drawing in a worker. There a page that is held up holds up nothing but the arrival of frames
class Remote implements Far {
  private last?: Drawn;

  private constructor(private readonly worker: Worker) {}

  // None if there may be no worker in this page, as on YouTube, whose rules for scripts forbid it, or if a worker of this browser cannot draw with WebGPU
  // source: gives the text of the worker, where its file has no address
  static async open(source?: () => Promise<string>): Promise<Remote | undefined> {
    const text = await (source ?? elsewhere)();
    const made = text ? URL.createObjectURL(new Blob([text], { type: 'text/javascript' })) : undefined;
    let worker: Worker | undefined;
    try {
      // Bundlers find the file of the worker by this very form
      worker = made ? new Worker(made, { type: 'module' }) : new Worker(new URL('./drawing_worker.js', import.meta.url), { type: 'module' });
      const able = await new Promise<boolean>((done) => {
        worker!.onmessage = ({ data }) => done(data.able);
        worker!.onerror = (e) => (e.preventDefault(), done(false));
        void wait(ANSWERS).then(() => done(false));
      });
      if (able) return new Remote(worker);
    } catch {
      // The browser says it at once
    } finally {
      if (made) URL.revokeObjectURL(made);
    }
    worker?.terminate();
    return undefined;
  }

  begin(given: Given, canvas: HTMLCanvasElement, tells: Tells, known?: Known, told?: (done: number, needed: number) => void): Promise<void> {
    return new Promise((done, refused) => {
      let begun = false;
      const failed = (e: unknown) => {
        this.worker.terminate();
        if (begun) tells.failed(e);
        else refused(e);
      };
      this.worker.onerror = (e) => failed(new Error(e.message));
      this.worker.onmessage = async ({ data }: MessageEvent<Told>) => {
        if ('status' in data) this.last = data.status;
        if ('seen' in data) tells.seen(data.seen, data.cut);
        if ('wants' in data) tells.wants(data.wants);
        if ('behind' in data) tells.behind(data.behind);
        if ('kernels' in data) told?.(...data.kernels);
        if ('keep' in data) known?.keep(data.keep, data.times);
        if ('warns' in data) console.warn(data.warns);
        if ('asks' in data) this.ask({ do: 'known', times: await known?.get(data.asks).catch(() => undefined) });
        if ('failed' in data) {
          const { message, name, cause } = data.failed;
          failed(Object.assign(new Error(message, { cause }), { name }));
        }
        if ('begun' in data) done(void (begun = true));
      };
      const off = canvas.transferControlToOffscreen();
      this.ask({ do: 'begin', given, canvas: off }, [off]);
    });
  }
  private ask(asked: Asked, over: Transferable[] = []): void {
    this.worker.postMessage(asked, over);
  }

  arrived(frame: Arrived, source?: VideoFrame): void {
    this.ask({ do: 'arrived', frame: { ...frame, now: frame.now + performance.timeOrigin }, source }, source ? [source] : []);
  }
  cutAt = (cut: number): void => this.ask({ do: 'cut', cut });
  sound = (hold: number, audible: boolean): void => this.ask({ do: 'sound', hold, audible });
  choose = (kept: Kept): void => this.ask({ do: 'choose', kept });
  set on(on: boolean) {
    this.ask({ do: 'on', on });
  }
  set wanted(name: string) {
    this.ask({ do: 'wanted', name });
  }
  status = (): Drawn => this.last!; // some 100 ms old
  stop = (): void => this.ask({ do: 'stop' });
}

// Everything for a video whose size is known (`begin` in drawing.ts). The canvas gets the size of the picture. less: how often the GPU has given up with this video, 0 to 3; apart: in a worker, if that can be, or the text of it
export async function play(
  given: Pick<Options, 'model' | 'plan'> & {
    video: HTMLVideoElement;
    canvas: HTMLCanvasElement;
    less?: number;
    apart?: boolean | (() => Promise<string>);
    known?: Known;
    told?: (done: number, needed: number) => void; // kernels, until the first new frame can be made
  },
): Promise<Player> {
  const { video, canvas, model, plan, told, known, less = 0, apart = false } = given;
  const { first = false, lines } = LESS[less] as { first?: boolean; lines?: number };
  const phone = small();
  const hdr = await hdrOf(video);
  const picture = ({ videoWidth, videoHeight }: HTMLVideoElement) => {
    const pixels = phone ? { width: screen.width * devicePixelRatio, height: screen.height * devicePixelRatio } : undefined;
    return sizeOf(videoWidth, videoHeight, pixels, lines);
  };
  const player = new Player(video, canvas, !!hdr, picture);
  const all = { model, plan, first, phone, hdr, ...player.size };
  const remote = apart ? await Remote.open(apart === true ? undefined : apart) : undefined;
  if (remote) await remote.begin(all, canvas, player.tells, known, told);
  player.begin(remote ?? (await begin(all, canvas, player.here(), known, told)));
  return player;
}

export class Player {
  private far?: Far;
  private sound!: Sound;
  private width!: number; // of the video
  private height!: number;
  readonly size: Size; // of our picture
  private turn = 0; // of `goTo` and `rest`: only the last one counts
  private follows = false; // the frames of `video`
  private presented = 0; // frames of the video so far
  private cut = 0; // how often the video went elsewhere
  private wants = true;
  private behind = 0; // s
  private running = true;
  private away?: Animation;
  onerror: (e: unknown) => void = (e) => console.error(e);

  constructor(
    private video: HTMLVideoElement,
    private readonly canvas: HTMLCanvasElement,
    private readonly hdr: boolean, // its frames are
    private readonly picture: (video: HTMLVideoElement) => Size,
  ) {
    this.size = picture(video);
    this.show(false);
  }
  begin(far: Far): void {
    this.far = far;
    this.follow(this.video);
  }
  private follow(video: HTMLVideoElement): void {
    [this.video, this.width, this.height] = [video, video.videoWidth, video.videoHeight];
    this.sound = new Sound(video);
    this.follows = true;
    this.presented = 0;
    for (const event of EVENTS) video.addEventListener(event, this.interrupted);
    this.next(++this.turn);
  }
  private next(turn: number): void {
    this.video.requestVideoFrameCallback((now, told) => turn === this.turn && this.arrived(now, told));
  }
  // Lets go of the video; everything stays ready for another one
  rest(): void {
    ++this.turn;
    if (!this.follows) return;
    this.follows = false;
    for (const event of EVENTS) this.video.removeEventListener(event, this.interrupted);
    this.sound.stop();
    this.interrupted();
  }
  // Goes on with another video, if the network does for it too
  async goTo(video: HTMLVideoElement): Promise<boolean> {
    this.rest();
    const { turn } = this;
    if (this.hdr || (await hdrOf(video)) || turn !== this.turn || !this.running || !holds(this.size, this.picture(video))) return false;
    this.follow(video);
    return true;
  }

  // What a Drawing tells
  readonly tells: Tells = {
    seen: (on, cut) => void (cut === this.cut && this.show(on)),
    wants: (on) => void (this.wants = on),
    behind: (seconds) => void (this.behind = seconds),
    failed: (e) => {
      if (this.video.readyState < 2)
        this.interrupted(); // the source changes
      else this.fail(e);
    },
  };
  // The same for one that draws in the page. When the page is held up, as many are on the way to full screen, the browser goes on drawing the element without it: so our picture goes away by itself. An
  // animation does that, which needs the page no more than the element does; as long as the page is alive it is begun anew all the time. Its first part is a part of it and no delay: Chrome leaves an
  // animation that has not begun to the page
  here(): Tells & { alive(): void } {
    const offset = HELD_UP / AWAY;
    const seen = [{ opacity: 1 }, { opacity: 1, offset }, { opacity: 0, offset }, { opacity: 0 }];
    const away = (this.away = this.canvas.animate(seen, { duration: AWAY, fill: 'forwards' }));
    return { ...this.tells, alive: () => void (away.currentTime = 0) };
  }

  status(): Status {
    return { ...this.far!.status(), apart: !this.away };
  }
  // The level by name (Plan.find), or by what RIFE Kit keeps
  set wanted(name: string) {
    this.far!.wanted = name;
  }
  choose(kept: Kept): void {
    this.far!.choose(kept);
  }
  // Without new frames everything stays ready
  set on(on: boolean) {
    this.far!.on = on;
  }

  get stopped(): boolean {
    return !this.running;
  }
  private fail(e: unknown): void {
    if (!this.running) return;
    this.stop();
    this.onerror(e);
  }
  stop(): void {
    if (!this.running) return;
    this.rest();
    this.running = false;
    this.away?.cancel();
    this.far?.stop();
  }

  private show(on: boolean): void {
    this.canvas.style.visibility = on ? 'visible' : 'hidden';
  }
  private readonly interrupted = (): void => {
    this.show(false);
    this.far?.cutAt(++this.cut);
  };

  private arrived(now: number, { mediaTime, presentedFrames, expectedDisplayTime }: VideoFrameCallbackMetadata): void {
    const { video } = this;
    this.next(this.turn);
    const frames = presentedFrames - this.presented;
    this.presented = presentedFrames;
    // Another size: the network for it is not here yet
    if (video.paused || video.seeking || video.videoWidth !== this.width || video.videoHeight !== this.height) return;
    if (video.matches(':picture-in-picture')) return;
    try {
      const source = !this.wants ? undefined : this.away && !this.hdr ? video : new VideoFrame(video);
      // A page that was held up is told late
      (this.far!.arrived as (frame: Arrived, source?: VideoFrame | HTMLVideoElement) => void)(
        { time: mediaTime, now: Math.min(now, expectedDisplayTime || now), frames, rate: video.playbackRate },
        source,
      );
      if (this.away && source instanceof VideoFrame) source.close();
    } catch (e) {
      this.tells.failed(e);
    }
    this.far!.sound(this.sound.follow(this.behind), this.sound.audible);
  }
}
