// A round button at the side of the window, for the video of the page: a ring says how much of its time the GPU works, a click opens the panel (panel.ts), a double click switches new frames. It is dragged
// anywhere, goes to the nearer side when it is let go, and hides there. It lies in the browser's top layer, so that nothing of the page covers it, and takes the mouse only where it is seen
import type { Kept } from './choice.js';
import { icon } from './labels.js';
import { Panel, sheet as shared, type Act, type Page } from './panel.js';
import { languageOf, message, missing, say, type Now } from './words.js';

// What the ball needs of the extension
export interface World {
  look(whole: boolean): Promise<Page & { video: boolean }>; // whole: for the panel, with what only background.js knows. video: there is one for the ball
  kept(): Promise<Kept>;
  act: Act;
  gone(): void; // closed for this page
}

const SIZE = 40; // CSS pixels
const EDGE = 8; // from the side of the window
const HIDDEN = EDGE + (2 * SIZE) / 3; // that it goes to the side by
const NEAR = 48; // the mouse is near
const DRAG = 4; // less is a click
const STAYS = 2000; // ms without the mouse
const FULL = 3000; // ms after the last movement on full screen, as the controls of players
const SAYS = 3000; // ms
const MISSING = 12000; // ms: why frames are missing
const CLOSED = 6000; // ms that a way back is offered
const DOUBLE = 350; // ms between two clicks
const LONG = 500; // ms
const WIDTH = 322; // of the panel, inside that of the popup
const HEIGHT = 0.58; // of the window, at first
const LOOK = 500; // ms
const PROBLEMS: Now['is'][] = ['protected', 'unreadable', 'insecure', 'no_webgpu', 'too_slow', 'failed'];
const MOUSE = ['click', 'dblclick', 'auxclick', 'contextmenu', 'pointerdown', 'pointerup', 'mousedown', 'mouseup'];
const KEYS = ['keydown', 'keypress', 'keyup'] as const;

const sheet = new CSSStyleSheet();
sheet.replaceSync(`
  .ball { position: absolute; left: 0; top: 0; width: ${SIZE}px; height: ${SIZE}px; transform: translate(var(--x), var(--y)); transition: transform 0.2s ease-out, opacity 0.2s; pointer-events: auto; }
  .ball.held { transition: none; }
  .ball.away { transform: translate(calc(var(--x) + var(--out)), var(--y)); opacity: 0.6; }
  .ball.gone { opacity: 0; pointer-events: none; visibility: hidden; transition: opacity 0.2s, visibility 0s 0.2s; }
  .ball > button { position: absolute; border-radius: 50%; touch-action: none; }
  .main { inset: 0; display: grid; place-items: center; background: var(--ground); box-shadow: 0 1px 6px #0007; }
  .ball { --ground: #fff; --track: #d6d6d6; }
  .ball.dark { --ground: #000; --track: #363636; --accent: #7dabff; --warn: #ffb95c; }
  /* the icon of the program on a dark ground */
  .dark .main path:first-child { fill: #a9b6bf; }
  .dark .main path:last-child { fill: #4b8bff; }
  .main > svg { grid-area: 1 / 1; }
  .main > svg:first-child { width: 20px; height: 20px; }
  .ring { width: ${SIZE}px; height: ${SIZE}px; transform: rotate(-90deg); fill: none; stroke-width: 3; }
  .ring circle:first-child { stroke: var(--track); }
  .ring circle:last-child { stroke: var(--accent); stroke-linecap: round; transition: stroke-dasharray 0.4s; }
  .ball:not(.on) .main > svg:first-child { filter: grayscale(1); opacity: 0.75; }
  .ball:not(.on, .busy) .ring circle:last-child { visibility: hidden; }
  .slow .ring circle:last-child { stroke: var(--warn); }
  .busy .ring { animation: turn 0.9s linear infinite; }
  @keyframes turn { to { transform: rotate(270deg); } }
  .mark { position: absolute; right: -2px; bottom: -2px; width: 16px; height: 16px; border-radius: 50%; background: var(--warn); color: var(--surface); font: 700 12px/16px system-ui, sans-serif; text-align: center; }
  .close { top: -7px; width: 20px; height: 20px; display: grid; place-items: center; background: var(--surface); color: var(--soft); box-shadow: 0 0 3px #0008; opacity: 0; pointer-events: none; }
  .close svg { width: 8px; height: 8px; stroke: currentColor; stroke-width: 2; stroke-linecap: round; }
  .left .close { right: -9px; }
  .right .close { left: -9px; }
  .ball.offers .close, .ball:hover .close, .close:focus-visible { opacity: 1; pointer-events: auto; }
  .ball.held .close, .ball.away .close { opacity: 0; pointer-events: none; }
  .close:hover { color: var(--text); }
  .panel { position: absolute; width: ${WIDTH}px; border: 1px solid var(--edge); border-radius: 12px; box-shadow: 0 4px 24px #0006; pointer-events: auto; animation: come 0.12s; }
  .whole { max-height: calc(100% - 16px); overflow-y: auto; overscroll-behavior: contain; }
  .note { width: max-content; max-width: min(320px, calc(100% - 72px)); display: flex; flex-wrap: wrap; align-items: center; gap: 4px 12px; padding: 7px 12px; font-size: 13px; }
  .note.passes { pointer-events: none; }
  .note button { padding: 2px 6px; margin: 0 -6px; color: var(--accent); font-weight: 500; }
  .note.menu { flex-direction: column; align-items: stretch; padding: 6px; gap: 0; }
  .note.menu button { margin: 0; padding: 6px 10px; color: var(--text); font-weight: 400; text-align: start; }
  .note button:hover { background: var(--card); }
  @keyframes come { from { opacity: 0; } }
  @media (prefers-reduced-motion) { .ball, .ring circle { transition: none !important; } .ring, .panel { animation: none !important; } }
`);

function make<K extends keyof HTMLElementTagNameMap>(tag: K, name = '', text = ''): HTMLElementTagNameMap[K] {
  return Object.assign(document.createElement(tag), { className: name, textContent: text });
}

export class Ball {
  private readonly host = document.createElement('rife-ball');
  private readonly root = this.host.attachShadow({ mode: 'closed' });
  private readonly ball = make('div', 'ball right gone');
  private readonly main = make('button', 'main');
  private readonly mark = make('span', 'mark', '!');
  private readonly close = make('button', 'close');
  private readonly note = make('div', 'panel note');
  private readonly panel = new Panel((name, value) => this.does(name, value));
  private page: Page = {};
  private kept: Kept = {};
  private known = false; // what is kept
  private side: 'left' | 'right' = 'right';
  private height = HEIGHT; // of its middle, share of the window
  private there = false; // a video is
  private until = 0; // stays out
  private pointer?: { x: number; y: number }; // the mouse, while it is in the window
  private moved = -Infinity; // the mouse, on full screen
  private held?: { x: number; y: number; dx: number; dy: number; drags: boolean; long: number }; // by mouse or finger: where it was pressed, and that place in the ball
  private clicked = -Infinity;
  private readonly said = new Set<Now['is']>();
  private lacked?: number; // when frames were missing last
  private full: Element | null = null;
  private size = '';
  private timer = 0;
  private hide = 0;
  private quiet = 0; // takes the note away
  private closed = false;
  private stopped = false;

  constructor(private readonly world: World) {
    this.root.adoptedStyleSheets = [shared, sheet];
    this.main.innerHTML = `${icon}<svg class="ring" viewBox="0 0 40 40"><circle cx="20" cy="20" r="18.5"/><circle cx="20" cy="20" r="18.5" pathLength="100"/></svg>`;
    this.close.innerHTML = '<svg viewBox="0 0 8 8"><path d="M1 1 7 7M7 1 1 7"/></svg>';
    this.mark.hidden = this.note.hidden = this.panel.element.hidden = true;
    this.panel.element.classList.add('whole');
    this.note.role = 'status';
    this.ball.append(this.main, this.mark, this.close);
    this.root.append(this.ball, this.panel.element, this.note);
    this.main.onclick = (e) => e.detail || this.toggle(); // by a key; the mouse may drag, see `up`
    this.close.onclick = () => this.shut();
    this.host.popover = 'manual';
    for (const event of [...MOUSE, 'touchstart', 'touchend', 'wheel']) this.host.addEventListener(event, (e) => e.stopPropagation(), { passive: true });
    this.host.addEventListener('mousedown', (e) => e.preventDefault()); // the keys stay with the page
    this.main.addEventListener('contextmenu', (e) => this.menu(e));
    this.root.addEventListener('focusin', this.wake);
    this.listen(true);
    void this.look();
  }

  remove(): void {
    this.stopped = true;
    clearTimeout(this.timer);
    clearTimeout(this.hide);
    clearTimeout(this.quiet);
    this.listen(false);
    this.host.remove();
  }
  private listen(on: boolean): void {
    const change = (on ? addEventListener : removeEventListener) as (name: string, f: unknown, options?: object) => void;
    for (const event of MOUSE) change(event, this.mouse, { capture: true });
    for (const event of KEYS) change(event, this.key, { capture: true });
    for (const event of ['pointermove', 'pointercancel']) change(event, this.move, { capture: true, passive: true });
    change('pointerout', this.left, { capture: true });
    change('resize', this.lay);
    change('fullscreenchange', this.raise, { capture: true });
  }

  // `kept` may say something else now
  async choose(): Promise<void> {
    this.kept = await this.world.kept();
    this.known = true;
    const { side = 'right', height = HEIGHT } = this.kept.ballAt ?? {};
    if (!this.held?.drags) [this.side, this.height] = [side, height];
    this.draw();
  }

  private async look(): Promise<void> {
    clearTimeout(this.timer);
    try {
      if (!document.hidden) {
        const [{ video, ...page }] = await Promise.all([this.world.look(this.open), this.known ? undefined : this.choose()]);
        if (this.stopped) return;
        this.page = { ...page, top: page.top ?? this.page.top };
        if (video && !this.there) this.wake();
        this.there = video;
        if (!this.host.isConnected) this.raise();
        this.news();
        this.draw();
      }
    } finally {
      if (!this.stopped) this.timer = setTimeout(() => void this.look(), LOOK);
    }
  }
  // Says once for every video what has become of the switch
  private news(): void {
    const { on, now, missing: lack } = this.page;
    if (on && lack && lack.at !== this.lacked) {
      this.lacked = lack.at;
      const useSmooth = () => (this.shutAll(), this.does('level', 'smooth'));
      if (!this.open) this.say(missing(this.language, lack.why), lack.smooth ? { useSmooth } : {}, MISSING); // the open panel says enough
    }
    if (!on || !now || now.is === 'preparing') return this.said.clear();
    const { is } = now;
    if (this.said.has(is) || is === 'paused' || is === 'loading' || is === 'waiting') return;
    this.said.add(is);
    if (!this.open) this.say(message(now, this.language));
  }
  private get language() {
    return languageOf(this.kept.language ?? navigator.language);
  }
  private get open(): boolean {
    return !this.panel.element.hidden;
  }

  private draw(): void {
    const { on, now } = this.page;
    const is = on ? (now?.is ?? 'preparing') : undefined;
    const runs = is === 'new' ? (now as Now & { is: 'new' }) : undefined;
    const { classList } = this.ball;
    classList.toggle('on', !!runs);
    classList.toggle('slow', !!runs?.slow);
    classList.toggle('busy', is === 'preparing');
    const share = runs ? Math.min(100, (100 * runs.ms) / runs.allowed) : 25;
    this.main.querySelector('.ring circle:last-child')!.setAttribute('stroke-dasharray', `${share.toFixed(0)} 100`);
    this.mark.hidden = !is || !PROBLEMS.includes(is as Now['is']);
    this.main.ariaLabel = now && on ? `RIFE · ${message(now, this.language)}` : 'RIFE';
    this.main.ariaExpanded = `${this.open}`;
    this.close.ariaLabel = say(this.language, 'hideHere');
    if (this.open) this.panel.draw(this.page, this.kept);
    this.lay();
  }

  // Where everything is. The window may have another size, and the panel another height
  private readonly lay = (): void => {
    const { clientWidth: width } = document.documentElement; // without the scroll bar
    const style = {
      all: 'initial',
      display: 'block',
      position: 'fixed',
      left: '0',
      top: '0',
      width: `${width}px`,
      height: `${innerHeight}px`,
      overflow: 'clip',
      background: 'none',
    };
    const size = `${width} ${innerHeight}`;
    if (size !== this.size) for (const [k, v] of Object.entries({ ...style, 'pointer-events': 'none' })) this.host.style.setProperty(k, v, 'important');
    this.size = size;
    const { ball, held, side } = this;
    const now = performance.now();
    const framed = this.full instanceof HTMLIFrameElement; // nothing outside of it gets the mouse
    const x = side === 'left' ? EDGE : width - SIZE - EDGE;
    const y = Math.min(Math.max(this.height * innerHeight - SIZE / 2, EDGE), innerHeight - SIZE - EDGE);
    const { pointer } = this;
    if (pointer && Math.max(x - pointer.x, pointer.x - x - SIZE, y - pointer.y, pointer.y - y - SIZE) < NEAR) this.until = now + STAYS;
    const busy = this.open || !this.note.hidden || !!held;
    const gone = this.closed || framed || !this.there || (!!this.full && !busy && now >= this.until && now - this.moved >= FULL);
    const out = busy || now < this.until || !!this.root.activeElement?.matches(':focus-visible');
    ball.classList.toggle('dark', !!this.full || matchMedia('(prefers-color-scheme: dark)').matches);
    ball.classList.toggle('gone', gone);
    ball.classList.toggle('away', !out);
    ball.classList.toggle('held', !!held?.drags);
    for (const s of ['left', 'right']) ball.classList.toggle(s, s === side);
    if (!held?.drags) this.at(x, y);
    ball.style.setProperty('--out', `${side === 'left' ? -HIDDEN : HIDDEN}px`);
    for (const e of [this.panel.element, this.note]) {
      if (e.hidden) continue;
      if (gone && e !== this.note) e.hidden = true;
      const beside = width >= WIDTH + SIZE + 4 * EDGE || e === this.note;
      e.style[side] = `${beside ? SIZE + 2.5 * EDGE : EDGE}px`;
      e.style[side === 'left' ? 'right' : 'left'] = 'auto';
      const { offsetHeight } = e;
      const wish = beside ? y + SIZE / 2 - (e === this.note ? offsetHeight / 2 : 60) : y > innerHeight / 2 ? y - offsetHeight - EDGE : y + SIZE + EDGE;
      e.style.top = `${Math.max(EDGE, Math.min(wish, innerHeight - offsetHeight - EDGE))}px`;
    }
    clearTimeout(this.hide);
    const next = Math.min(...[this.until - now, this.full ? this.moved + FULL - now : 0].filter((ms) => ms > 0));
    if (next < Infinity) this.hide = setTimeout(this.lay, next + 20);
  };
  private at(x: number, y: number): void {
    this.ball.style.setProperty('--x', `${x}px`);
    this.ball.style.setProperty('--y', `${y}px`);
  }
  private readonly wake = (): void => {
    this.until = performance.now() + STAYS;
    this.lay();
  };

  // The last thing that comes into the top layer is above all others in it
  readonly raise = (): void => {
    if (this.stopped) return;
    let full = (this.full = document.fullscreenElement);
    while (full?.shadowRoot?.fullscreenElement) full = full.shadowRoot.fullscreenElement;
    this.full = full;
    this.moved = -Infinity;
    // What is not inside of the element on full screen gets no input; a <video> shows nothing that is inside of it
    const parent = !full || full instanceof HTMLVideoElement || full instanceof HTMLIFrameElement ? document.documentElement : (full.shadowRoot ?? full);
    if (this.host.parentNode !== parent) parent.append(this.host);
    if (this.host.matches(':popover-open')) this.host.hidePopover();
    this.host.showPopover();
    this.lay();
  };

  // What of ours is meant. Over a <video> on full screen the mouse goes through everything to the video, and has to be brought here
  private under({ clientX: x, clientY: y }: MouseEvent): HTMLElement | undefined {
    const all = [this.close, this.main, ...this.root.querySelectorAll<HTMLElement>('.panel button'), this.panel.element, this.note];
    return all.find((e) => {
      const { left, right, top, bottom } = e.getBoundingClientRect();
      return x >= left && x < right && y >= top && y < bottom && getComputedStyle(e).pointerEvents !== 'none' && e.checkVisibility();
    });
  }
  private readonly mouse = (e: MouseEvent): void => {
    const lost = this.full instanceof HTMLVideoElement;
    if (e.type === 'pointerup' && this.held) {
      this.up(e as PointerEvent);
      if (!lost) return;
    }
    const ours = e.composedPath().includes(this.host);
    const meant = lost || ours ? this.under(e) : undefined;
    if (e.type === 'pointerdown') {
      if (meant === this.main && !e.button) this.down(e as PointerEvent);
      else if (!meant) this.shutAll();
    }
    if (!lost || !meant) return;
    e.stopImmediatePropagation();
    e.preventDefault();
    if (e.type === 'click' && meant !== this.main) meant.click();
    if (e.type === 'contextmenu' && meant === this.main) this.menu(e);
  };

  private down({ clientX: x, clientY: y, pointerType, pointerId }: PointerEvent): void {
    const { left, top } = this.ball.getBoundingClientRect();
    if (!(this.full instanceof HTMLVideoElement)) this.main.setPointerCapture(pointerId); // the mouse may leave the window
    const long = pointerType === 'touch' ? setTimeout(() => this.offer(), LONG) : 0;
    this.held = { x, y, dx: x - left, dy: y - top, drags: false, long };
    this.wake();
  }
  private readonly move = (e: PointerEvent): void => {
    const { clientX: x, clientY: y } = e;
    const { held } = this;
    if (e.type === 'pointercancel') return void (held && this.letGo());
    if (held) {
      if (!held.drags && Math.hypot(x - held.x, y - held.y) < DRAG) return;
      if (!held.drags) this.shutAll();
      clearTimeout(held.long);
      held.drags = true;
      const { clientWidth } = document.documentElement;
      this.at(Math.min(Math.max(x - held.dx, 0), clientWidth - SIZE), Math.min(Math.max(y - held.dy, 0), innerHeight - SIZE));
      this.ball.classList.add('held');
      return;
    }
    if (e.pointerType === 'touch' && !this.full) return;
    this.pointer = e.pointerType === 'touch' ? undefined : { x, y };
    if (!this.there) return;
    const woken = this.full && performance.now() - this.moved >= FULL;
    this.moved = performance.now();
    if (woken || (Math.min(x, document.documentElement.clientWidth - x) < SIZE + EDGE + NEAR && performance.now() > this.until - STAYS / 2)) this.lay();
  };
  private readonly left = (e: MouseEvent): void => {
    if (!e.relatedTarget) this.pointer = undefined; // out of the window
  };
  private up(e: PointerEvent): void {
    const { drags, long } = this.held!;
    const offered = this.ball.classList.contains('offers');
    clearTimeout(long);
    this.letGo();
    if (drags || (offered && e.pointerType === 'touch')) return;
    const now = performance.now();
    const twice = now - this.clicked < DOUBLE;
    this.clicked = twice ? -Infinity : now;
    if (!twice) return this.toggle();
    this.shutAll();
    this.does(this.page.on ? 'stop' : 'start');
  }
  private letGo(): void {
    const { drags } = this.held!;
    if (drags) {
      const { left, top } = this.ball.getBoundingClientRect();
      this.side = left + SIZE / 2 < document.documentElement.clientWidth / 2 ? 'left' : 'right';
      this.height = (top + SIZE / 2) / innerHeight;
      this.world.act('place', { side: this.side, height: this.height });
    }
    this.held = undefined;
    this.wake();
  }

  private toggle(): void {
    const open = !this.open;
    this.shutAll();
    this.panel.element.hidden = !open;
    this.wake();
    this.draw();
    if (open) void this.look();
  }
  private shutAll(): void {
    if (!this.open && this.note.hidden) return;
    if (this.closed) return this.remove();
    this.panel.element.hidden = this.note.hidden = true;
    clearTimeout(this.quiet);
    this.wake();
  }
  private does(name: string, value?: unknown): void {
    void Promise.resolve(this.world.act(name, value)).then(() => this.look());
  }

  // A line beside the ball that goes by itself. offers: names of texts, and what these buttons do
  private say(text: string, offers: Record<string, () => void> = {}, ms = SAYS): void {
    const buttons = Object.entries(offers).map(([name, act]) => Object.assign(make('button', '', say(this.language, name)), { onclick: act }));
    this.note.classList.toggle('menu', !text);
    this.note.classList.toggle('passes', !buttons.length);
    this.note.replaceChildren(...(text ? [make('span', '', text)] : []), ...buttons);
    this.panel.element.hidden = true;
    this.note.hidden = false;
    this.note.style.animation = 'none'; // begins anew
    void this.note.offsetWidth;
    this.note.style.animation = '';
    clearTimeout(this.quiet);
    const end = () => {
      if (this.note.matches(':hover, :focus-within')) this.quiet = setTimeout(end, 1000);
      else this.shutAll();
    };
    this.quiet = setTimeout(end, ms);
    this.lay();
  }
  private menu(e: Event): void {
    e.preventDefault();
    if (this.held?.long) return; // a finger that stays: `offer`
    this.held = undefined;
    this.say('', { hideHere: () => this.shut(), never: () => this.never() }, 2 * CLOSED);
  }
  private offer(): void {
    this.ball.classList.add('offers');
    setTimeout(() => this.ball.classList.remove('offers'), CLOSED);
  }
  // The new frames go on
  private shut(): void {
    this.closed = true;
    this.world.gone();
    this.say(say(this.language, 'hidden'), { never: () => this.never() }, CLOSED);
  }
  private never(): void {
    this.world.act('ball', false);
    this.remove();
  }

  // Keys for the ball do nothing in the page. What the browser does with them, going on to the next button and pressing it, needs no listener
  private readonly key = (e: KeyboardEvent): void => {
    const ours = !!this.root.activeElement;
    const closes = e.key === 'Escape' && (this.open || !this.note.classList.contains('passes')) && (this.open || !this.note.hidden);
    if (!ours && !closes) return;
    e.stopImmediatePropagation();
    if (!closes || e.type !== 'keydown') return;
    this.shutAll();
    if (ours) this.main.focus();
  };
}
