// Keeps the sound of a video element with a picture that is late. The element lets its own sound start early by what the device takes, and loses that as soon as the sound goes
// through an AudioContext (Chromium, web_audio_source_provider_impl.cc: ProvideInput tells it a delay of 0). So the wait here is what the picture is late by, less what the device
// takes: with wireless headphones the device can be later than the picture, and then the picture has to wait for it.
interface Line {
  context: AudioContext;
  delay: DelayNode;
  device: number; // s
  wait: number; // s, where the delay is or is on its way to
}
// An element can be connected once, and stays so until the page is gone: Chromium does not give it its own output back
const lines = new WeakMap<HTMLVideoElement, Line>();

const PITCH = 0.01; // the sound changes its place by at most so many seconds per second: a sixth of a semitone
const SETTLED = 1; // s: until then the device does not say what it takes, and nobody listens yet
const NOTICED = 0.012; // s: what the device takes is told with a tremble of some ms
const LONGEST = 0.5; // s

// s that the sound of an element will be late by from now on, because it once went through a context
export const remains = (video: HTMLVideoElement): number => lines.get(video)?.device ?? 0;

export class Sound {
  constructor(
    private readonly video: HTMLVideoElement,
    private readonly make = () => new AudioContext({ latencyHint: 'playback' }),
  ) {}

  // picture: s that ours is behind that of the element. Returns how many more it has to wait
  follow(picture: number): number {
    const line = lines.get(this.video) ?? (picture ? this.connect() : undefined);
    if (!line) return 0;
    const { context } = line;
    if (context.state !== 'running') void context.resume();
    // What the context works on now against what is heard now: closer than outputLatency, which is rounded and counts no buffer of the context
    const { contextTime = 0, performanceTime = 0 } = context.getOutputTimestamp();
    // Both are 0 until the device has begun, performanceTime for longer
    const takes = contextTime && performanceTime ? context.currentTime - contextTime - (performance.now() - performanceTime) / 1000 : 0;
    if (Math.abs(takes - line.device) > NOTICED) line.device = takes;
    this.move(line, Math.max(0, picture - line.device));
    return Math.min(LONGEST, Math.max(0, line.device - picture));
  }

  // Whether the element is heard and cannot be put off: then a picture that is later still would be seen to be
  get audible(): boolean {
    const { muted, volume } = this.video;
    return !muted && volume > 0 && lines.get(this.video)?.context.state !== 'running';
  }

  // The picture is the element's again. What remains behind it is the device; only another page takes that away
  stop(): void {
    const line = lines.get(this.video);
    if (line) this.move(line, 0);
  }

  // Only after a click or key in the page: before, browsers let no AudioContext run, and the element would fall silent
  private connect(): Line | undefined {
    if (this.video.muted || !navigator.userActivation?.hasBeenActive) return undefined;
    // An iPhone whose switch is on silent plays a film aloud, but not what goes through an AudioContext, unless the page says that it is a player
    const { audioSession } = navigator as { audioSession?: { type: string } };
    if (audioSession) audioSession.type = 'playback';
    const context = this.make();
    const delay = context.createDelay(1);
    try {
      context.createMediaElementSource(this.video).connect(delay).connect(context.destination);
    } catch {
      void context.close(); // the page does something with the sound itself: it stays as it is
      return undefined;
    }
    const line = { context, delay, device: 0, wait: 0 };
    lines.set(this.video, line);
    return line;
  }

  private move(line: Line, wait: number): void {
    const { context, delay } = line;
    if (Math.abs(wait - line.wait) <= NOTICED && wait) return;
    if (wait === line.wait) return;
    const { delayTime } = delay;
    const now = context.currentTime;
    const at = delayTime.value;
    line.wait = wait;
    delayTime.cancelScheduledValues(now);
    if (now < SETTLED) {
      delayTime.setValueAtTime(wait, now);
      return;
    }
    delayTime.setValueAtTime(at, now);
    delayTime.linearRampToValueAtTime(wait, now + Math.abs(wait - at) / PITCH);
  }
}
