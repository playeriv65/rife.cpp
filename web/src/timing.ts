// When which frame is shown. Nothing here knows a browser: times come in, so that tests need no clock.

// Every how many pictures of the screen a new one is shown: the rate nearest to 60 per second that is not under 48 (docs/plan.md). A slower screen gets every one
export function every(refresh: number): number {
  const n = Math.max(1, Math.round(refresh / 60));
  return n > 1 && refresh / n < 47.5 ? n - 1 : n;
}

// The refresh rate from the times of some pictures in a row, ms. Gaps are long while the page or the GPU is busy, as on the way to full screen, but never short: so of the shorter
// ones the longest counts
export function refreshRate(times: number[]): number {
  const gaps = times.slice(1).map((t, i) => t - times[i]);
  gaps.sort((x, y) => x - y);
  return 1000 / gaps[gaps.length >> 2];
}

// Which pictures of the screen get a new one of ours, from the times at which the page is asked for them. A page that is busy is not asked for all of them, so
// what comes too late does not push back what follows: every second one of those that do come would be too few
export class Beat {
  private static readonly AWAY = 1000; // ms: nobody sees the page, or it has just begun
  private times: number[] = [];
  private next = -Infinity;
  private owed = 0; // a turn that passed, which the next picture of the page makes up for if it comes before another turn is due
  refresh = 60; // of the screen, not known yet
  step = 1; // pictures of the screen per picture of ours

  // Turns come from a clock, `rate` per second, and every one gets a picture
  clocked(rate: number): void {
    [this.refresh, this.step] = [rate, 1];
  }

  // How many of our turns are due: 0 not yet, 1 now, more when some have passed for which the page was not asked. counts: the pictures of the page come as often as those
  // of the screen
  due(now: number, counts: boolean): number {
    if (counts) this.times.push(now);
    else this.times = [];
    if (this.times.length > 30) {
      this.step = every((this.refresh = refreshRate(this.times)));
      this.times = [];
    }
    const picture = 1000 / this.refresh;
    const period = this.step * picture;
    const behind = now - this.next;
    const { owed } = this;
    this.owed = 0;
    if (this.step > 1 && behind < -picture / 2) return owed;
    if (behind <= picture / 2 || behind > Beat.AWAY) {
      this.next = now + period;
      return 1 + (behind > Beat.AWAY ? 0 : owed);
    }
    const turns = 1 + Math.floor((behind + picture / 4) / period);
    this.next += turns * period;
    this.owed = turns > 1 && this.step > 1 ? 1 : 0;
    return turns + owed - this.owed;
  }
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

// What the turns of a player came to, those of the last SPAN ms: a turn is served when the picture that belongs there is on the screen, also if it was there before, because the video
// repeats a frame or goes to another scene
export type Turn = 'new' | 'given' | 'kept' | 'missed' | 'behind'; // a new frame, one of the video, the same picture as before, or none in time: `behind`, the GPU
// still worked, or `missed`, the page was not asked for a picture
export interface PerSecond {
  drawn: number; // another picture than before
  kept: number; // the same one, because the video repeats it
  missed: number;
  behind: number;
}
export class Turns {
  static readonly SPAN = 2000;
  private all: { at: number; kind: Turn; ms: number }[] = [];
  private from = 0;
  private last = 0;
  private readonly late = { missed: 0, behind: 0 }; // since the start

  begin(now: number): void {
    this.from = now;
  }
  // ms: of the GPU, for a new frame
  add(at: number, kind: Turn, ms = 0): void {
    this.all.push({ at, kind, ms });
    if (kind === 'new') this.last = ms;
    if (kind === 'missed' || kind === 'behind') ++this.late[kind];
  }
  // served: turns per second; late: the share of those that were not; ms and p95 of a new frame, those of the last one while there are none
  over(now: number): { served: number; late: number; missed: number; behind: number; ms: number; p95: number; turns: PerSecond } {
    const since = Math.max(now - Turns.SPAN, this.from);
    this.all = this.all.filter(({ at }) => at >= since);
    const served = this.all.filter(({ kind }) => kind !== 'missed' && kind !== 'behind').length;
    const seconds = (now - since) / 1000 || 1;
    const per = (...kinds: Turn[]) => this.all.filter(({ kind }) => kinds.includes(kind)).length / seconds;
    const times = this.all.filter(({ kind }) => kind === 'new').map(({ ms }) => ms);
    times.sort((x, y) => x - y);
    return {
      served: served / seconds,
      late: this.all.length ? 1 - served / this.all.length : 0,
      ...this.late,
      ms: times.length ? times.reduce((x, y) => x + y) / times.length : this.last,
      p95: times[Math.floor(0.95 * times.length)] ?? this.last,
      turns: { drawn: per('new', 'given'), kept: per('kept'), missed: per('missed'), behind: per('behind') },
    };
  }
}

// How far the picture is behind the latest frame at the moment when that one arrives. The network holds three frames. The picture is between two of them, so one gap is the
// least, until the next frame is there, and two are the most, since then the first of the three is needed: in the middle frames may come half a gap too soon or too late.
// It follows the usual gap between frames, because every change is a jump of the picture
export class Delay {
  static readonly GAPS = 1.5;
  private last?: number;
  private gaps: number[] = [];
  seconds = 0;

  // frames: how many the video has gone on by; a page that is busy is not told of every one
  arrived(time: number, frames = 1): void {
    const gap = (time - (this.last ?? time)) / frames;
    this.last = time;
    if (gap <= 0) return;
    this.gaps.push(gap);
    if (this.gaps.length > 9) this.gaps.shift();
    const wanted = Delay.GAPS * [...this.gaps].sort((x, y) => x - y)[this.gaps.length >> 1];
    if (Math.abs(wanted - this.seconds) > 0.1 * this.seconds) this.seconds = wanted;
  }
  reset(): void {
    this.last = undefined;
  }
  // Frames per second, 0 while unknown: the mean, because some files round their times to ms; without the gaps where a frame was left out
  get rate(): number {
    const whole = this.gaps.filter((gap) => gap < this.seconds);
    return whole.length ? whole.length / whole.reduce((x, y) => x + y) : 0;
  }
}

// How much more the picture is to be behind because the page is held up again and again, by scripts of its own when the mouse moves for example: the browser tells of frames only when the page has a turn.
// What happens once is not worth it. The way there is slow, so that the sound can follow unheard
export class Slack {
  static readonly MOST = 0.25; // s
  private static readonly SPEED = 0.01; // the change per second
  private static readonly UNSEEN = 0.005; // s that a frame may be missing
  private static readonly SPAN = 10000; // ms
  private needs: { at: number; need: number }[] = [];
  seconds = 0;

  // A frame arrives when the one before it is `need` s old: the picture had to be behind by as much to go on until now
  arrived(at: number, need: number): void {
    this.needs.push({ at, need });
  }
  // At every picture. delay: s that it is behind anyway; gap: s between frames; may: more delay does no harm; step: s since the last picture
  follow(now: number, delay: number, gap: number, may: boolean, step: number): void {
    this.needs = this.needs.filter(({ at }) => now - at < Slack.SPAN);
    let [first, second] = [0, 0];
    for (const { need } of this.needs) {
      if (need > first) [first, second] = [need, first];
      else if (need > second) second = need;
    }
    const wanted = may && second > delay + Slack.UNSEEN ? Math.min(second - delay + gap / 2, Slack.MOST) : 0;
    this.seconds += Math.max(-Slack.SPEED * step, Math.min(Slack.SPEED * step, wanted - this.seconds));
  }
}

// Whether new frames help: not when the screen shows every frame already, and not for slides, where the picture would be far behind. gap, step: s between frames as they are
// played, and between pictures of the screen
export const NEARLY = 1.1;
export const SLIDES = 0.105;
export function worthwhile(gap: number, step: number): boolean {
  return gap > NEARLY * step && gap < SLIDES;
}

// Moves the pictures of the screen by a part of a step to where frames of the video are, if the rates allow it: at 30 frames per second on a screen with 60 every second
// picture is then a frame as it came, else none is. The way there is 2% faster or slower than the video, which nobody sees; rates that only nearly fit, as 29.97 on 60,
// go through a whole step in this way now and then
export class Phase {
  private static readonly PICTURES = 12; // in which the best one is looked for: 25 on 60 fit every 12
  private static readonly SPEED = 0.02;
  private offs: number[] = [];
  private to = 0;
  seconds = 0; // to take off the time that is shown

  // The time that has just been shown, with the frames around it
  shown(frames: Seen[], time: number, step: number, gap: number): void {
    if (gap < 1.5 * step)
      this.to = 0; // there is no room between the frames that are held
    else {
      this.offs.push(frames.reduce((least, f) => (Math.abs(time - f.time) < Math.abs(least) ? time - f.time : least), Infinity));
      if (this.offs.length === Phase.PICTURES) {
        this.to = this.seconds + this.offs.reduce((x, y) => (Math.abs(y) < Math.abs(x) ? y : x));
        if (Math.abs(this.to) > 0.6 * step) this.to -= Math.sign(this.to) * step;
        this.offs = [];
      }
    }
    const most = Phase.SPEED * step;
    this.seconds += Math.max(-most, Math.min(most, this.to - this.seconds));
  }
}
