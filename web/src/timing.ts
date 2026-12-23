// When which frame is shown. Nothing here knows a browser: times come in, so that tests need no clock.

// Every how many pictures of the screen a new one is shown: the rate nearest to 60 per second that is not under 48 (docs/plan.md). A slower screen gets every one
export function every(refresh: number): number {
  const n = Math.max(1, Math.round(refresh / 60));
  return n > 1 && refresh / n < 47.5 ? n - 1 : n;
}

// The refresh rate from the times of some pictures in a row, ms. The median: single ones may be late
export function refreshRate(times: number[]): number {
  const gaps = times.slice(1).map((t, i) => t - times[i]);
  gaps.sort((x, y) => x - y);
  return 1000 / gaps[gaps.length >> 1];
}

// The time in the video at a moment. The browser tells it with every frame, but rounded to the pictures of the screen: 24 frames per second come after 33 and 50 ms in
// turn on a screen with 60. So the clock runs evenly and only leans towards what it is told
export class MediaClock {
  private static readonly LEAN = 0.05;
  private static readonly JUMP = 0.15; // s: more is a seek or a pause
  private offset?: number;
  private rate = 1;

  told(media: number, now: number, rate: number): void {
    if (rate !== this.rate) this.offset = undefined;
    this.rate = rate;
    const offset = media - (now / 1000) * rate;
    const error = offset - (this.offset ?? Infinity);
    this.offset = Math.abs(error) < MediaClock.JUMP ? this.offset! + error * MediaClock.LEAN : offset;
  }
  at(now: number): number | undefined {
    return this.offset === undefined ? undefined : this.offset + (now / 1000) * this.rate;
  }
  reset(): void {
    this.offset = undefined;
  }
}

export interface Seen {
  id: number;
  time: number; // s, in the video
  change?: 'follows' | 'cut' | 'same'; // from the frame before it; not known yet
}
export type Shown = { frame: Seen } | { a: Seen; b: Seen; t: number };

// What to show for a time in the video: a frame, or a new one between two. frames: in their order
export function shownAt(frames: Seen[], time: number): Shown | undefined {
  const NEAR = 0.002; // s: nobody sees the difference
  const next = frames.findIndex((f) => f.time > time);
  if (next === 0) return undefined;
  if (next < 0) return frames.length ? { frame: frames[frames.length - 1] } : undefined;
  const [a, b] = [frames[next - 1], frames[next]];
  if (time - a.time < NEAR) return { frame: a };
  if (b.time - time < NEAR) return { frame: b };
  const t = (time - a.time) / (b.time - a.time);
  if (b.change === 'same') return { frame: a };
  if (b.change === 'cut') return { frame: t < 0.5 ? a : b };
  return { a, b, t };
}

// How long after its time a frame is shown: the next one has to be there and encoded. It grows at once and never shrinks while the video plays, since every change is
// a jump of the picture
export class Delay {
  private static readonly LONGEST = 0.12; // s between two frames; slower videos are not worth a longer wait
  private last?: number;
  seconds = 0;

  arrived(time: number, step: number): void {
    const gap = time - (this.last ?? time);
    this.last = time;
    if (gap > 0 && gap <= Delay.LONGEST) this.seconds = Math.max(this.seconds, gap + 1.5 * step);
  }
  reset(): void {
    this.last = undefined;
  }
}
