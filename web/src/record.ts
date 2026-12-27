// What happened to a video on a page of others, for a report: the site by its name alone, the film by size and rate, what the player says of itself, and what went wrong. No address, no title. It
// stays in the page, and in the browser until that is closed (extension/records.js), and goes along only with a report that somebody sends from the home page
import type { Status } from './player.js';
import type { Now } from './words.js';

const LONG = 60_000; // ms after which the same is written again
const PAUSE = 10_000; // between two lines about what was there before, for what goes back and forth
const MOST = 300; // lines
const LATE = 0.1; // share of the turns

// The name of a site; nothing of an address in the network at home
export function siteOf(address: string): string {
  const { hostname } = new URL(address);
  return /^[\d.]+$|^\[|^[^.]*$|\.(local|lan|home|internal|arpa)$/.test(hostname) ? 'a computer nearby' : hostname;
}
// Messages of the browser may name what they are about
export const clean = (text: string, title = ''): string =>
  (title.trim().length > 2 ? text.replaceAll(title.trim(), '<title>') : text).replace(/\b(?:blob:|data:|[a-z-]+:\/\/)\S+/g, '<link>').replaceAll('\n', '\n  ');

export class Record {
  private readonly lines: string[] = [];
  private readonly before = new Set<string>();
  private state = '';
  private at = -Infinity;
  private write = () => {}; // a line about this moment
  private turns = { missed: 0, behind: 0 };
  private held = { times: 0, ms: 0, longest: 0 };
  used = false; // there was a video with new frames, or an attempt

  constructor(
    private readonly head: string,
    private readonly clock: () => number = Date.now,
  ) {}

  add(text: string): void {
    this.lines.push(`${new Date(this.clock()).toISOString().replace('T', ' ')} video: ${text}`);
    if (this.lines.length > MOST) this.lines.shift();
  }
  // The page's thread was not free for so long
  heldUp(ms: number): void {
    const { times, ms: all, longest } = this.held;
    this.held = { times: times + 1, ms: all + ms, longest: Math.max(longest, ms) };
  }

  // Twice a second. status: of the player, if there is one
  seen(now: Now, chosen: string, film?: { videoWidth: number; videoHeight: number }, status?: Status): void {
    this.used = true;
    const size = film ? `${film.videoWidth}x${film.videoHeight}` : '';
    const late = !!status?.settled && status.late > LATE;
    const state = [now.is, 'message' in now ? now.message : '', size, chosen, now.is === 'new' ? `${now.level} ${late}` : ''].join();
    const time = this.clock();
    this.write = () => this.line(now, chosen, size, status);
    const since = time - this.at;
    if (state === this.state ? now.is !== 'new' || since < LONG : this.before.has(state) && since < PAUSE) return;
    this.before.add(state);
    this.state = state;
    this.write();
  }

  private line(now: Now, chosen: string, size: string, status?: Status): void {
    this.at = this.clock();
    const parts = [
      now.is === 'failed' ? `failed: ${now.message}` : now.is === 'too_slow' ? `too slow, ${now.ms.toFixed(1)} ms` : now.is,
      size && `film ${size}`,
    ];
    if (status) {
      const { source, served, rate, late, level, ms, p95, delay, settled, missed, behind, apart } = status;
      parts.push(
        `${source.toFixed(2)} fps`,
        apart ? 'drawn in a worker' : 'drawn in the page',
        `chosen ${chosen}`,
        `level ${level}${settled ? '' : ' (not all are ready)'}`,
        `${served.toFixed(1)} of ${rate.toFixed(0)} turns per second served, ${(100 * late).toFixed(0)}% late`,
        `since the last line ${missed - this.turns.missed} never came and ${behind - this.turns.behind} found the GPU at work`,
        `${ms.toFixed(1)} ms per new frame, P95 ${p95.toFixed(1)}`,
        `${(1000 * delay).toFixed(0)} ms behind the film`,
      );
      this.turns = { missed, behind };
    } else this.turns = { missed: 0, behind: 0 };
    const { times, ms, longest } = this.held;
    if (times) parts.push(`page held up ${times} times, ${Math.round(ms)} ms together, ${Math.round(longest)} ms the longest`);
    this.held = { times: 0, ms: 0, longest: 0 };
    this.add(parts.filter(Boolean).join(', '));
  }

  // With what was since the last line
  text(): string {
    if (this.clock() > this.at) this.write();
    return [this.head, ...this.lines, ''].join('\n');
  }
}

// For the page that this runs in
export function record(): Record {
  const top = [...location.ancestorOrigins].at(-1);
  const site = siteOf(location.href) + (top && siteOf(top) !== siteOf(location.href) ? ` in a page of ${siteOf(top)}` : '');
  const it = new Record(`site: ${site}, screen ${screen.width}x${screen.height} x${devicePixelRatio}, ${navigator.hardwareConcurrency} threads`);
  try {
    new PerformanceObserver((list) => list.getEntries().forEach(({ duration }) => it.heldUp(duration))).observe({ type: 'longtask' });
  } catch {
    // Not every browser tells it
  }
  // The console of the extension's part alone: a page has another one
  for (const kind of ['info', 'warn', 'error'] as const) {
    const before = console[kind].bind(console);
    console[kind] = (...all) => {
      it.add(clean(`${kind}: ${all.map((e) => (e instanceof Error ? `${e.name}: ${e.message}` : String(e))).join(' ')}`, document.title));
      before(...all);
    };
  }
  return it;
}
