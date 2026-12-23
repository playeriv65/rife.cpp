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

// How far the picture is behind the latest frame at the moment when that one arrives. The network holds three frames. The picture is between two of them, so one gap is the
// least, until the next frame is there, and two are the most, since then the first of the three is needed: in the middle frames may come half a gap too soon or too late.
// It follows the usual gap between frames, because every change is a jump of the picture
export class Delay {
  private last?: number;
  private gaps: number[] = [];
  seconds = 0;

  arrived(time: number): void {
    const gap = time - (this.last ?? time);
    this.last = time;
    if (gap <= 0) return;
    this.gaps.push(gap);
    if (this.gaps.length > 9) this.gaps.shift();
    const wanted = 1.5 * [...this.gaps].sort((x, y) => x - y)[this.gaps.length >> 1];
    if (Math.abs(wanted - this.seconds) > 0.1 * this.seconds) this.seconds = wanted;
  }
  reset(): void {
    this.last = undefined;
  }
}
