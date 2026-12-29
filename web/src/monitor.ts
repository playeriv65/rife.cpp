// The performance monitor in a corner of the video: the performance panel of RIFE Kit (app/lib/src/ui/player/performance.dart), as elements of a page. Its box has a fixed size and is closed off, so that
// another number in it lays out and draws nothing else of the page; nothing of it moves, and the mouse goes through it
import { figures, rateOf, seenOf } from './figures.js';
import type { Status } from './player.js';
import { line, nameOf, say, type Language, type Now } from './words.js';

const SECONDS = 60; // that the bars show
const [WIDTH, BARS] = [234, 44]; // CSS pixels of these
const HEIGHT = 340; // more than it has with all of its rows
const BAR = 56; // that stay free at the lower edge of a small video: there the page has its time bar
const SOFT = '#b0b0b0';
const ACCENT = '#7dabff';
const WARN = '#ffc145';
const colourOf = (share: number) => (share > 0.9 ? WARN : ACCENT); // yellow when there is little room

// Those of our player in RIFE Kit for Android (webview/native) come without the last three
export type Numbers = Pick<Status, 'source' | 'rate' | 'late' | 'level' | 'ms'> & Partial<Pick<Status, 'turns' | 'delay' | 'apart'>>;

const make = (style: string, ...inside: HTMLElement[]) => {
  const e = document.createElement('div');
  e.style.cssText = style;
  e.append(...inside);
  return e;
};
const put = (e: HTMLElement, text: string) => e.textContent === text || (e.textContent = text);
const show = (e: HTMLElement, style: Partial<CSSStyleDeclaration>) => {
  for (const [k, v] of Object.entries(style)) if (e.style.getPropertyValue(k) !== v) e.style.setProperty(k, v as string);
};

export class Monitor {
  private readonly source = make('');
  private readonly arrow = make(`color:${SOFT}`);
  private readonly reached = make(`color:${ACCENT}`);
  private readonly unit = make(`font-size:13px;font-weight:400;color:${SOFT}`);
  private readonly used = make('height:6px');
  private readonly bars = Object.assign(document.createElement('canvas'), { width: WIDTH * 2, height: BARS * 2 });
  private readonly why = make(`margin:6px 0 8px;color:${SOFT}`);
  private readonly rows = Array.from({ length: 7 }, () => make('display:flex;justify-content:space-between;padding:2px 0', make(`color:${SOFT}`), make('')));
  private readonly made: HTMLElement[]; // what is there with new frames alone
  private readonly times: number[] = []; // ms per new frame, one of every second
  readonly element: HTMLElement;

  constructor() {
    this.bars.style.cssText = `display:block;width:${WIDTH}px;height:${BARS}px;margin:12px 0 10px`;
    const share = make('margin:6px 0 0;border-radius:3px;overflow:hidden;background:#ffffff1a', this.used);
    const [time, ...others] = this.rows;
    time.style.marginTop = '12px';
    this.made = [this.arrow, this.reached, time, share, this.bars, ...others.slice(0, 5)];
    const top = make(
      'display:flex;align-items:baseline;gap:8px;font-size:24px;line-height:34px;font-weight:600',
      this.source,
      this.arrow,
      this.reached,
      this.unit,
    );
    const card = make(
      'box-sizing:border-box;max-height:100%;overflow:hidden;padding:12px 16px 14px;border:1px solid #ffffff1f;border-radius:14px;background:#16161699',
      ...[top, time, share, this.bars, this.why, ...others],
    );
    this.element = make(
      `display:none;position:absolute;left:8px;top:8px;width:268px;height:${HEIGHT}px;max-width:calc(100% - 16px);max-height:calc(100% - ${8 + BAR}px);contain:strict;pointer-events:none;color:#f2f2f2;text-align:start;white-space:nowrap;font:13px/20px Roboto,system-ui,'Microsoft YaHei UI','PingFang SC',sans-serif;font-variant-numeric:tabular-nums`,
      card,
    );
  }

  hide(): void {
    show(this.element, { display: 'none' });
  }
  // Another video
  begin(): void {
    this.times.length = 0;
  }
  // Once a second. Without a status, or without new frames, it says why
  draw(now: Now, status: Numbers | undefined, { width, height }: { width: number; height: number }, language: Language, seen: boolean): void {
    const t = (name: string, values?: Record<string, string | number>) => say(language, name, values);
    const runs = now.is === 'new' && !!status && status.rate > 0;
    if (runs) this.times.push(status.ms);
    if (this.times.length > SECONDS) this.times.shift();
    if (!seen) return this.hide();
    show(this.element, { display: 'block' });
    for (const e of this.made) show(e, { display: runs ? (this.rows.includes(e as HTMLDivElement) ? 'flex' : 'block') : 'none' });
    show(this.source, { color: runs ? SOFT : 'inherit' });
    show(this.why, { display: runs ? 'none' : 'block' });
    put(this.source, status?.source ? rateOf(status.source) : '');
    put(this.unit, status?.source ? t('framesPerSecond') : '');
    this.row(6, t('video'), `${width} × ${height}`);
    if (!runs) return void put(this.why, line(now, language));
    const all = figures(status);
    const { level, ms, turns, delay, apart } = status;
    const share = ms / all.allowedMs;
    put(this.arrow, '→');
    put(this.reached, seenOf(all));
    this.row(0, t('perNewFrame'), t('ofMilliseconds', { ms: ms.toFixed(1), allowed: all.allowedMs.toFixed(1) }));
    show(this.used, { width: `${(100 * Math.min(1, share)).toFixed(0)}%`, 'background-color': colourOf(share) } as Partial<CSSStyleDeclaration>);
    this.paint(all.allowedMs);
    this.row(1, t('newFrames'), t('perSecond', { count: Math.round(all.newFps) }));
    this.row(2, t('level'), nameOf(language, level));
    this.row(3, t('missedFrames'), t('perSecond', { count: all.lost }), all.lost > 0);
    for (const [n, known] of [turns, delay].entries()) if (known === undefined) show(this.rows[4 + n], { display: 'none' });
    if (turns) this.row(4, t('lateBecause'), t('perSecond', { count: `${Math.round(turns.missed)} / ${Math.round(turns.behind)}` }));
    if (delay !== undefined) this.row(5, t('behindFilm'), `${t('milliseconds', { ms: Math.round(1000 * delay) })} · ${t(apart ? 'ownThread' : 'pageThread')}`);
  }

  private row(i: number, name: string, value: string, warns = false): void {
    const [left, right] = this.rows[i].children as unknown as [HTMLElement, HTMLElement];
    put(left, name);
    put(right, value);
    show(right, { color: warns ? WARN : 'inherit' });
  }
  // The newest at the right; the upper edge is the time that there is
  private paint(limit: number): void {
    const c = this.bars.getContext('2d')!;
    c.setTransform(2, 0, 0, 2, 0, 0);
    c.clearRect(0, 0, WIDTH, BARS);
    c.fillStyle = '#ffffff33';
    c.fillRect(0, BARS - 1, WIDTH, 1);
    for (let x = 0; x < WIDTH; x += 8) c.fillRect(x, 0, 4, 1);
    const step = WIDTH / SECONDS;
    this.times.forEach((ms, i) => {
      const share = ms / limit;
      const height = Math.max(1.5, BARS * Math.min(1, share));
      c.fillStyle = colourOf(share);
      c.beginPath();
      c.roundRect(WIDTH - step * (this.times.length - i) + 0.5, BARS - height, step - 1, height, 1);
      c.fill();
    });
  }
}
