// The level for a video from the choice of a person and a test of this device, as `presets` in actions.ts makes it
import type { Size, Timed } from './plan.js';

export interface Kept {
  level?: string; // `smooth`, `balanced`, `quality`, or a level by hand: `720-5`
  speed?: Record<string, Test | null>; // by GPU, browser, model and version
}
interface Test {
  at: string;
  sizes: Size[]; // the smallest first
}
const FPS = 60; // pictures per second of ours, whatever the screen has (`every` in timing.ts)

// Whether this device has been timed
export const measured = ({ speed = {} }: Kept): boolean => Object.values(speed).some((test) => !!test);

// The level for a video with so many lines, as Player.wanted takes it. The last test counts, also after an update of the browser
// by: what the presets are by the times of the test, which an earlier version may have made with another rule; without it as they were kept
export function wanted({ level = 'balanced', speed = {} }: Kept, lines: number, by?: (items: Timed[]) => Size['presets']): string {
  if (!['smooth', 'balanced', 'quality'].includes(level)) return level;
  const tests = Object.values(speed).filter((test) => !!test);
  const sizes = tests.sort((a, b) => a.at.localeCompare(b.at)).at(-1)?.sizes ?? [];
  const size = sizes.find((size) => size.lines >= lines) ?? sizes.at(-1);
  const items = size?.items.map((item) => {
    const [height, blocks] = item.level.split('-');
    return height === 'full' || height === String(size.lines) ? { ...item, level: `${lines}-${blocks}` } : item;
  });
  const presets = items && by ? by(items) : size?.presets;
  const found = presets?.find(({ fps }) => fps === FPS)?.[level as 'smooth' | 'balanced' | 'quality'];
  return found ? `max-${found}` : level;
}
