// What new frames come to, from what the player says of itself. As PlayerStatus in app/lib/src/model/player_status.dart, which RIFE Kit uses in a browser too; both are tested with app/test/data/figures.json
import type { Status } from './player.js';

export interface Figures {
  fps: number; // pictures per second that are to be seen
  seen: number; // and are
  newFps: number; // how many of them are new: from 24 to 60 all but one of every two of the video
  allowedMs: number; // that a new frame may take so that all of them are made
  lost: number; // whole pictures per second that came too late
}

export function figures({ source, rate, late }: Pick<Status, 'source' | 'rate' | 'late'>): Figures {
  const fps = Math.round(rate);
  const seen = fps * (1 - late);
  const newFps = Math.max(0, fps - source / 2);
  return { fps, seen, newFps, allowedMs: 1000 / newFps, lost: Math.max(0, Math.round(fps - seen)) };
}

// `23.98`, `24`
export const rateOf = (fps: number): string => (Math.abs(fps - Math.round(fps)) < 0.02 ? `${Math.round(fps)}` : fps.toFixed(2).replace(/\.?0+$/, ''));
// The one that is seen, which wavers when some are missing
export const seenOf = ({ seen, fps }: Figures): string => (seen < 0.95 * fps ? `${Math.round(seen)}` : rateOf(fps));
