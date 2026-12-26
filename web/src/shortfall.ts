// Why new frames are missing in a picture, for the bar over a video. As app/lib/src/model/shortfall.dart, which RIFE Kit uses in a browser too; both are tested with
// app/test/data/shortfall.json
export type Shortfall = 'comparison' | 'videos' | 'level' | 'late';

export interface Playing {
  missed: number; // share of the frames that did not come
  busy: number; // share of its time that the GPU needs for all new frames of this video, by the times that were measured
  others: number; // and for those of other videos
  compares: boolean; // another method makes a half
  tooSlow: boolean; // the level is known to be too slow without that
}

const FEW = 0.05; // of the frames, which nobody notices
const FULL = 0.95; // of the time of the GPU
const COUNTS = 0.1;

export function shortfall({ missed, busy, others, compares, tooSlow }: Playing): Shortfall | undefined {
  if (missed <= FEW) return undefined;
  if (busy + others < FULL) return 'late';
  if (others >= COUNTS) return 'videos';
  return compares && !tooSlow ? 'comparison' : 'level';
}

const SETTLE = 3; // s
const LONG = 3;

// Says when frames are missing for so long that it is no accident, and every reason once per video
export class ShortfallWatch {
  private quiet = SETTLE;
  private bad = 0;
  private readonly said = new Set<Shortfall>();

  // Something changed: the next seconds say nothing yet
  disturbed(): void {
    [this.quiet, this.bad] = [SETTLE, 0];
  }
  // Another video
  begin(): void {
    this.disturbed();
    this.said.clear();
  }
  // A second of playback with nothing left that would make it faster by itself. true: ask for the reason now
  second(missed: number): boolean {
    if (this.quiet-- > 0) return false;
    if (missed <= FEW) this.bad = 0;
    return missed > FEW && ++this.bad % LONG === 0;
  }
  // Whether this reason is new
  says(why: Shortfall): boolean {
    return !this.said.has(why) && !!this.said.add(why);
  }
}
