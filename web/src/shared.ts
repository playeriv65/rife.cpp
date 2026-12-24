// A film that plays in another tab, which the user shares: its rectangle is found and cut out, and its frames get their even times back, as a <video> for `play`.
// Chrome and Edge: other browsers do not share single tabs or do not hand over their pictures
import { around, Beat, Moving, type Box, type Luma } from './steady.js';

declare class MediaStreamTrackProcessor<T> {
  constructor(from: { track: MediaStreamTrack; maxBufferSize?: number });
  readonly readable: ReadableStream<T>;
}
interface Generator extends MediaStreamTrack {
  readonly writable: WritableStream<VideoFrame>;
}
declare const CaptureController: new () => { setFocusBehavior(behaviour: 'no-focus-change'): void };
declare const MediaStreamTrackGenerator: new (kind: { kind: 'video' }) => Generator;

const LOOK = 1000; // ms at least between two looks at where the film is
const SOON = 250; // as long as that is not known
const OFTEN = 25; // ms between two pictures: then more than a film changes
const PICTURES = 6; // that have to differ until then
const ELSEWHERE = 0.1; // share of the points around the film that change at once: more than an advert

export class Shared {
  readonly video = Object.assign(document.createElement('video'), { muted: true, autoplay: true, playsInline: true });
  box?: Box; // of the film in the tab
  size = { width: 0, height: 0 }; // of the tab
  fixed = false; // the user has set it
  onbox: () => void = () => {};
  onend: () => void = () => {};
  readonly beat = new Beat();
  private readonly moving = new Moving();
  private readonly made: Generator = new MediaStreamTrackGenerator({ kind: 'video' });
  private readonly writer = this.made.writable.getWriter();
  private readonly changes: { at: number; share: number }[] = []; // in the area of the film, the last ones
  private written = -Infinity;
  private looked = 0;
  found: Box[] = []; // in the last looks
  private stirred = false; // much changed around the film with the last picture
  private lost = false; // the page has moved: the next find counts
  private spare: Uint8Array<ArrayBuffer> = new Uint8Array(0);
  sound?: Late;
  lag = 0; // ms from the arrival of a picture until `video` has it
  private came = 0; // performance.now()

  // Has to be called in a click. Chrome draws the tab as large as is asked for here, also when its window is smaller. The other tab goes on being drawn as if it were seen, and is silent from now on
  static async ask(): Promise<Shared> {
    const controller = new CaptureController();
    const asked = {
      controller,
      video: { displaySurface: 'browser', frameRate: 60, width: 1920, height: 1080, cursor: 'never' },
      audio: { suppressLocalAudioPlayback: true, echoCancellation: false, noiseSuppression: false, autoGainControl: false },
      selfBrowserSurface: 'exclude',
      surfaceSwitching: 'include',
      monitorTypeSurfaces: 'exclude',
    };
    const whole = await navigator.mediaDevices.getDisplayMedia(asked as DisplayMediaStreamOptions);
    controller.setFocusBehavior('no-focus-change');
    return new Shared(whole);
  }

  private constructor(readonly whole: MediaStream) {
    this.video.srcObject = new MediaStream([this.made]);
    const [track] = whole.getVideoTracks();
    track.addEventListener('ended', () => this.onend());
    void this.run(new MediaStreamTrackProcessor<VideoFrame>({ track, maxBufferSize: 3 }).readable.getReader());
    const [sound] = whole.getAudioTracks();
    if (sound) this.sound = new Late(sound);
    const shown = (now: number) => {
      this.lag += 0.05 * (now - this.came - this.lag);
      this.video.requestVideoFrameCallback(shown);
    };
    this.video.requestVideoFrameCallback(shown);
  }

  stop(): void {
    for (const track of this.whole.getTracks()) track.stop();
    void this.writer.close().catch(() => {});
    this.sound?.stop();
  }

  // The user's frame, or undefined to look for the film again
  place(box?: Box): void {
    this.fixed = !!box;
    this.lose();
    if (box) this.put(box);
  }

  // picture: s that the new frames are behind those of `video`. The time stamps of the sound are 17 ms later than the arrival of its picture, and about as long takes
  // `video` until it is seen (Chrome 159, Linux), so nothing is to be added
  wait(picture: number): void {
    if (this.sound) this.sound.behind = this.lag / 1000 + picture;
  }

  private async run(reader: ReadableStreamDefaultReader<VideoFrame>): Promise<void> {
    for (;;) {
      const { value: frame, done } = await reader.read();
      if (done) return;
      try {
        await this.take(frame);
      } finally {
        frame.close();
      }
    }
  }

  private async take(frame: VideoFrame): Promise<void> {
    const { width, height } = frame.visibleRect!;
    const now = performance.now();
    if (width !== this.size.width || height !== this.size.height) {
      this.size = { width, height };
      if (this.box) this.put(this.box);
      this.lose();
    }
    const bytes = frame.allocationSize();
    if (this.spare.length !== bytes) this.spare = new Uint8Array(bytes);
    const [{ offset, stride }] = await frame.copyTo(this.spare); // brightness comes first in all formats that Chrome captures in
    const luma: Luma = { data: this.spare, at: offset, stride, width, height };
    const { inside, outside } = this.moving.take(luma, this.box);
    const at = frame.timestamp / 1000;
    this.look(luma, at, outside);

    // A new frame of the film changes much of it. Comments, a menu or the mouse change little, with every picture of the screen
    if (!this.box || !inside) return;
    this.changes.push({ at, share: inside });
    if (this.changes.length > 15) this.changes.shift();
    const often = (at - this.changes[0].at) / this.changes.length < OFTEN;
    const usual = this.changes.map((c) => c.share).sort((a, b) => b - a)[2] ?? 0; // the largest ones may be cuts
    if (often && inside < 0.3 * usual && at - this.written < 1.5 * (this.beat.gap ?? 0)) return;
    const even = this.beat.told(at, often);
    if (even === undefined) return;
    this.written = at;
    this.came = now;
    await this.writer.write(new VideoFrame(frame, { timestamp: Math.round(1000 * even), visibleRect: this.box }));
  }

  private look(luma: Luma, at: number, outside: number): void {
    if (this.fixed) return;
    // The page has been scrolled, or has another layout. Only the beginning counts: around an area that is too small the film itself goes on moving
    if (this.box && outside > ELSEWHERE && !this.stirred) this.lose();
    this.stirred = outside > ELSEWHERE;
    if (at - this.looked < (this.box && !this.lost ? LOOK : SOON) || this.moving.seen < PICTURES) return;
    this.looked = at;
    const moves = this.moving.find();
    this.moving.forget();
    const found = moves && around(moves, luma);
    if (!found) return;
    this.found.push(found);
    if (this.found.length > 5) this.found.shift();
    // Dark scenes hide edges, and in quiet ones other things move more: a smaller film is only believed if it is found again and again
    const larger = this.box && found.width >= this.box.width && found.height >= this.box.height;
    if (this.found.filter((f) => near(f, found, 4)).length < (!this.box || this.lost ? 2 : larger ? 3 : 5)) return;
    if (!this.box || !near(found, this.box, 4)) this.put(found);
    this.lost = false;
  }

  private lose(): void {
    this.moving.forget();
    this.found = [];
    this.lost = true;
  }

  // Colour has half the size, so the cut lies on even pixels. One that has only moved keeps its size, because another size needs another network
  private put({ x, y, width, height }: Box): void {
    const even = (v: number) => 2 * Math.round(v / 2);
    const old = this.box;
    const same = old && Math.abs(old.width - width) <= 8 && Math.abs(old.height - height) <= 8;
    [width, height] = same ? [old.width, old.height] : [even(width), even(height)];
    const within = (v: number, most: number) => Math.max(0, Math.min(even(v), 2 * Math.floor(most / 2)));
    [width, height] = [Math.min(width, 2 * (this.size.width >> 1)), Math.min(height, 2 * (this.size.height >> 1))];
    this.box = { x: within(x, this.size.width - width), y: within(y, this.size.height - height), width, height };
    this.onbox();
  }
}

// The sound of the tab, heard so many seconds after its time stamps. Through a node for streams it would come out 40 to 100 ms late, another number every time
class Late {
  behind = 0; // s
  late = 0; // s that it is behind what is wanted, because the device takes longer
  private readonly context = new AudioContext({ latencyHint: 'interactive' });
  private offset?: number; // of the context's clock against performance.now(), s
  private next = 0;

  constructor(track: MediaStreamTrack) {
    void this.run(new MediaStreamTrackProcessor<AudioData>({ track }).readable.getReader());
  }
  stop(): void {
    void this.context.close();
  }

  private async run(reader: ReadableStreamDefaultReader<AudioData>): Promise<void> {
    for (;;) {
      const { value: data, done } = await reader.read();
      if (done || this.context.state === 'closed') return;
      this.play(data);
      data.close();
    }
  }

  private play(data: AudioData): void {
    const { context } = this;
    const { contextTime = 0, performanceTime = 0 } = context.getOutputTimestamp();
    if (!contextTime || !performanceTime) return;
    const offset = contextTime - performanceTime / 1000;
    this.offset = this.offset === undefined || Math.abs(offset - this.offset) > 0.1 ? offset : this.offset + 0.01 * (offset - this.offset);
    const wanted = data.timestamp / 1e6 + this.behind + this.offset;
    // Piece after piece without a gap; only when that is wrong by more than one hears, a new beginning
    if (Math.abs(wanted - this.next) > 0.02 || this.next < context.currentTime) this.next = Math.max(wanted, context.currentTime + 0.01);
    this.late = this.next - wanted;
    const buffer = new AudioBuffer({ numberOfChannels: data.numberOfChannels, length: data.numberOfFrames, sampleRate: data.sampleRate });
    for (let c = 0; c < data.numberOfChannels; ++c) data.copyTo(buffer.getChannelData(c), { planeIndex: c, format: 'f32-planar' });
    const source = new AudioBufferSourceNode(context, { buffer });
    source.connect(context.destination);
    source.start(this.next);
    this.next += buffer.duration;
  }
}

const near = (a: Box, b: Box, by: number): boolean =>
  Math.abs(a.x - b.x) <= by && Math.abs(a.y - b.y) <= by && Math.abs(a.x + a.width - b.x - b.width) <= by && Math.abs(a.y + a.height - b.y - b.height) <= by;
