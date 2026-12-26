// What RIFE Kit keeps of the choice of a level and of the test of this device (app/lib/src/state: playback.dart, speed_test.dart), read by the part of the extension that lies
// in other pages
import type { Size, Timed } from './plan.js';

export interface Kept {
  level?: string; // `smooth`, `balanced`, `quality`, or a level by hand: `720/4`
  language?: string; // of the texts; none: that of the browser
  speed?: Record<string, Test | null>; // by GPU, browser, model and version
  sites?: Record<string, string[]>; // web/extension/settings.js
  ball?: boolean; // false: the ball never shows (ball.ts)
  ballAt?: { side: 'left' | 'right'; height: number }; // of its middle, share of the window
  everywhere?: boolean; // the ball shows on all pages with a video, which the browser has allowed
}
// What plays over a video (cover.ts)
export interface Choice {
  chosen: string;
  of: Record<string, string>; // the level of each preset, if known
}
interface Test {
  at: string;
  sizes: Size[]; // the smallest first
}
const FPS = 60; // pictures per second of ours, whatever the screen has (`every` in timing.ts)

// Whether RIFE Kit has timed this device
export const measured = ({ speed = {} }: Kept): boolean => Object.values(speed).some((test) => !!test);

// The level for a video with so many lines, as Player.wanted takes it. The last test counts, also after an update of the browser
// by: what the presets are by the times of the test, which an earlier version may have made with another rule; without it as they were kept
export function wanted({ level = 'balanced', speed = {} }: Kept, lines: number, by?: (items: Timed[]) => Size['presets']): string {
  if (level.includes('/')) return level;
  const tests = Object.values(speed).filter((test) => !!test);
  const sizes = tests.sort((a, b) => a.at.localeCompare(b.at)).at(-1)?.sizes ?? [];
  const size = sizes.find((size) => size.lines >= lines) ?? sizes.at(-1);
  const presets = size && by ? by(size.items) : size?.presets;
  const found = presets?.find(({ fps }) => fps === FPS)?.[level as 'smooth' | 'balanced' | 'quality'];
  return found ? `max-${found}` : level;
}
