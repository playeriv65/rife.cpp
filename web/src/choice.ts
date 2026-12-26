// What RIFE Kit keeps of the choice of a level and of the test of this device (app/lib/src/state: playback.dart, speed_test.dart), read by the part of the extension that lies
// in other pages
export interface Kept {
  level?: string; // `smooth`, `balanced`, `quality`, or a level by hand: `720/4`
  language?: string; // of the texts; none: that of the browser
  speed?: Record<string, Test | null>; // by GPU, browser, model and version
  sites?: Record<string, string[]>; // web/extension/settings.js
}
interface Test {
  at: string;
  sizes: { lines: number; presets: ({ fps: number } & Record<string, string | number | boolean>)[] }[]; // the smallest first
}
const FPS = 60; // pictures per second of ours, whatever the screen has (`every` in timing.ts)

// Whether RIFE Kit has timed this device
export const measured = ({ speed = {} }: Kept): boolean => Object.values(speed).some((test) => !!test);

// The level for a video with so many lines, as Player.wanted takes it. The last test counts, also after an update of the browser
export function wanted({ level = 'balanced', speed = {} }: Kept, lines: number): string {
  if (level.includes('/')) return level;
  const tests = Object.values(speed).filter((test) => !!test);
  const sizes = tests.sort((a, b) => a.at.localeCompare(b.at)).at(-1)?.sizes ?? [];
  const found = (sizes.find((size) => size.lines >= lines) ?? sizes.at(-1))?.presets.find(({ fps }) => fps === FPS)?.[level];
  return found ? `max-${found}` : level;
}
