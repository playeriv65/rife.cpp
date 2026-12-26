// Over a video of another page: that new frames are on, with which level, and why not if they are not; a click on it opens the choice. It lies in the browser's top layer,
// so that nothing of the page covers it, and takes the mouse only where it is seen. Top right, where players of web pages have the least: their controls are at the bottom, titles at the top left
import { icon } from './labels.js';
import type { Shortfall } from './shortfall.js';
import { line, manual, missing, nameOf, presets, say, type Language, type Now } from './words.js';

export interface Acts {
  choose(level: string): void; // `balanced`, or a level by name
  compare(on: boolean): void;
  off(): void;
  open(): void; // the home page
}
export interface Choice {
  chosen: string;
  of: Record<string, string>; // the level of each preset, if known
  halves: boolean; // the right half shows the original
}

const STAYS = 3000; // ms: when new frames start or cannot, and after the mouse has moved over the video, as the controls of players
const SAID = 12000; // ms: why frames are missing
const NARROW = 480; // CSS pixels
const MOUSE = ['click', 'dblclick', 'auxclick', 'contextmenu', 'pointerdown', 'pointerup', 'mousedown', 'mouseup'];
const KEYS = ['keydown', 'keypress', 'keyup'] as const;

const sheet = new CSSStyleSheet();
sheet.replaceSync(`
  * { box-sizing: border-box; }
  :host { --text: #f2f5f6; --soft: #a9b4b8; --card: #121719d9; --edge: #ffffff1f; --raised: #ffffff1a; --accent: #86d2e9; }
  .at { position: absolute; top: calc(var(--top) + var(--down, 12px)); right: calc(var(--right) + 12px); max-width: calc(100% - 24px); display: flex; flex-direction: column;
    align-items: flex-end; gap: 6px; font: 12px/16px system-ui, 'Microsoft YaHei UI', 'PingFang SC', sans-serif; color: var(--text); opacity: 0; }
  .at.seen { opacity: 1; }
  .at.seen > * { pointer-events: auto; }
  button { font: inherit; color: inherit; background: none; border: 0; border-radius: 6px; margin: 0; text-align: start; cursor: pointer; }
  button:focus-visible { outline: 2px solid var(--accent); outline-offset: -2px; }
  .bar { display: flex; align-items: center; gap: 8px; max-width: 100%; padding: 4px 8px 4px 6px; background: var(--card); border: 1px solid var(--edge); border-radius: 8px;
    font-variant-numeric: tabular-nums; }
  .bar:hover { background: #121719; }
  .bar b { font-weight: 600; }
  svg { width: 14px; height: 14px; flex: none; }
  .panel { width: 220px; max-width: 100%; max-height: calc(var(--room) - var(--down, 12px)); overflow-y: auto; overscroll-behavior: contain; padding: 6px; background: var(--card);
    border: 1px solid var(--edge); border-radius: 10px; }
  .panel button { display: flex; justify-content: space-between; gap: 8px; width: 100%; padding: 6px 10px; }
  .panel button:hover { background: var(--raised); }
  .panel button[aria-pressed='true'] { background: #86d2e92e; color: var(--accent); }
  .panel small { font: inherit; color: var(--soft); }
  .panel p { margin: 6px 10px; color: var(--accent); }
  .panel hr { border: 0; border-top: 1px solid var(--edge); margin: 6px 4px; }
  .note { width: 260px; max-width: 100%; padding: 10px 12px; background: var(--card); border: 1px solid var(--edge); border-radius: 10px; line-height: 18px; }
  .note button { display: block; margin: 6px 0 0 auto; padding: 4px 8px; color: var(--accent); }
  .note button:hover { background: var(--raised); }
  .half { position: absolute; top: calc(var(--top) + 46px); padding: 3px 8px; border-radius: 6px; background: var(--card); color: var(--text); font: 12px/16px system-ui, sans-serif; }
  .half.left { right: calc(50% + 8px); }
  .half.right { left: calc(50% + 8px); }
  [hidden] { display: none !important; }
`);

function make<K extends keyof HTMLElementTagNameMap>(tag: K, name = '', text = ''): HTMLElementTagNameMap[K] {
  return Object.assign(document.createElement(tag), { className: name, textContent: text });
}

export class Bar {
  private readonly host = document.createElement('rife-bar');
  private readonly root = this.host.attachShadow({ mode: 'closed' });
  private readonly at = make('div', 'at');
  private readonly bar = make('button', 'bar');
  private readonly text = make('span');
  private readonly panel = make('div', 'panel');
  private readonly note = make('div', 'note');
  private noted = 0; // until when it is seen
  private readonly halves = [make('span', 'half left'), make('span', 'half right')];
  private now: Now = { is: 'waiting' };
  private choice: Choice = { chosen: '', of: {}, halves: false };
  private language: Language = 'en';
  private last?: Now['is'];
  private until = 0;
  private narrow = false;
  private mouse = { x: -1, y: -1, at: -Infinity };
  private down = 12; // CSS pixels from the top of the video
  private place = '';
  private drawn = ''; // what the panel was made of
  private full: Element | null = null;

  constructor(private readonly acts: Acts) {
    this.root.adoptedStyleSheets = [sheet];
    this.bar.innerHTML = icon;
    this.bar.append(make('b', '', 'RIFE'), this.text);
    this.bar.onclick = () => this.toggle(this.panel.hidden);
    this.panel.hidden = this.note.hidden = true;
    this.note.role = 'status';
    this.toggle(false);
    this.at.append(this.bar, this.note, this.panel);
    this.root.append(...this.halves, this.at);
    this.host.popover = 'manual';
    for (const event of [...MOUSE, 'touchstart', 'touchend', 'wheel']) this.host.addEventListener(event, (e) => e.stopPropagation(), { passive: true });
    this.host.addEventListener('mousedown', (e) => e.preventDefault()); // the keys stay with the page
    for (const event of MOUSE) addEventListener(event, this.through as EventListener, { capture: true });
    for (const event of KEYS) addEventListener(event, this.key, { capture: true });
    for (const event of ['pointermove', 'pointerdown']) addEventListener(event, this.moved as EventListener, { capture: true, passive: true });
  }

  remove(): void {
    for (const event of MOUSE) removeEventListener(event, this.through as EventListener, { capture: true });
    for (const event of KEYS) removeEventListener(event, this.key, { capture: true });
    for (const event of ['pointermove', 'pointerdown']) removeEventListener(event, this.moved as EventListener, { capture: true });
    this.host.remove();
  }

  tell(now: Now, choice: Choice, language: Language): void {
    [this.now, this.choice, this.language] = [now, choice, language];
    const { is } = now;
    if (is !== 'paused' && is !== 'loading') {
      if (is !== this.last && is !== 'preparing') this.until = performance.now() + STAYS;
      this.last = is;
    }
    this.write();
  }

  // Why new frames are missing, for some seconds. smooth: another preset would help
  missing(why: Shortfall, smooth: boolean): void {
    this.note.replaceChildren(missing(this.language, why));
    if (smooth) {
      const button = make('button', '', say(this.language, 'useSmooth'));
      button.onclick = () => {
        this.noted = 0;
        this.acts.choose('smooth');
      };
      this.note.append(button);
    }
    this.noted = performance.now() + SAID;
  }

  // For every picture of the page. video: where it is; none: in the corner of the window. halves: the right half shows the original at this moment
  follow(video: DOMRect | undefined, now: number, halves: boolean): void {
    const { left, top, width, height } = video ?? new DOMRect(0, 0, innerWidth, innerHeight);
    const { x, y, at } = this.mouse;
    const over = x >= left && x < left + width && y >= top && y < top + height;
    const noted = now < this.noted && this.panel.hidden;
    if (this.note.hidden === noted) this.note.hidden = !noted;
    const seen = !this.panel.hidden || noted || now < this.until || (over && now - at < STAYS) || this.at.matches(':hover, :focus-within');
    if (!this.host.isConnected || document.fullscreenElement !== this.full) this.raise();
    const place = `${left} ${top} ${width} ${height} ${innerWidth} ${innerHeight}`;
    if (place !== this.place) {
      this.place = place;
      this.narrow = width < NARROW;
      const [hidden, right] = [Math.max(0, -top), Math.max(0, left + width - innerWidth)];
      const style = { all: 'initial', display: 'block', position: 'fixed', overflow: 'visible', 'pointer-events': 'none' };
      const box = { left: `${left}px`, top: `${top}px`, width: `${width}px`, height: `${height}px` };
      const room = `${Math.max(120, innerHeight - Math.max(0, top) - 54)}px`;
      const all = { ...style, ...box, '--top': `${hidden}px`, '--right': `${right}px`, '--room': room };
      for (const [k, v] of Object.entries(all)) this.host.style.setProperty(k, v, 'important');
      this.write();
    }
    if (seen !== this.at.classList.contains('seen')) {
      this.at.classList.toggle('seen', seen);
      if (!seen) this.lower(12);
      this.write();
    }
    for (const half of this.halves) if (half.hidden === halves) half.hidden = !halves;
  }

  // Over a <video> on full screen the mouse goes through the bar to the video: what is meant for a button is brought there
  private readonly through = (e: MouseEvent): void => {
    if (!(this.full instanceof HTMLVideoElement)) return;
    const meant = this.under(e);
    if (!meant) return;
    e.stopImmediatePropagation();
    e.preventDefault();
    if (e.type === 'click') meant.click();
  };
  private under({ clientX: x, clientY: y }: MouseEvent): HTMLElement | undefined {
    if (!this.at.classList.contains('seen')) return undefined;
    return [...this.root.querySelectorAll('button'), this.panel].find((e) => {
      const { left, right, top, bottom } = e.getBoundingClientRect();
      return x >= left && x < right && y >= top && y < bottom;
    });
  }

  // The last thing that comes into the top layer is above all others in it
  raise(): void {
    let full = (this.full = document.fullscreenElement);
    while (full?.shadowRoot?.fullscreenElement) full = full.shadowRoot.fullscreenElement;
    // What is not inside of the element on full screen gets no input; a <video> shows nothing that is inside of it
    const parent = !full || full instanceof HTMLVideoElement ? document.documentElement : (full.shadowRoot ?? full);
    if (this.host.parentNode !== parent) parent.append(this.host);
    if (this.host.matches(':popover-open')) this.host.hidePopover();
    this.host.showPopover();
  }

  private lower(down: number): void {
    if (down === this.down) return;
    this.down = down;
    this.at.style.setProperty('--down', `${down}px`);
  }
  // Below what the page has to press in this corner. It may come with the mouse, a moment after the bar
  private avoid(): void {
    if (!this.panel.hidden || this.bar.matches(':hover')) return;
    const { left, right, top, bottom } = this.bar.getBoundingClientRect();
    let down = this.down;
    for (let x = left; x < right; x += 12)
      for (const y of [top + 4, bottom - 4])
        for (const e of document.elementsFromPoint(x, y)) {
          const { height, bottom: end } = e.getBoundingClientRect();
          if (e === this.host || height > 60 || !(e.matches('button, a, [role=button]') || getComputedStyle(e).cursor === 'pointer')) continue;
          down = Math.max(down, this.down + end - top + 6);
        }
    this.lower(down);
  }

  private toggle(open: boolean): void {
    this.panel.hidden = !open;
    this.bar.ariaExpanded = `${open}`;
    this.write();
  }

  // Only what is seen is drawn anew
  private write(): void {
    if (!this.at.classList.contains('seen')) return;
    this.avoid();
    const { language } = this;
    const put = (e: HTMLElement, text: string) => e.textContent === text || (e.textContent = text);
    put(this.text, line(this.now, language, this.narrow ? 'rates' : undefined));
    put(this.halves[0], say(language, 'newFrames'));
    put(this.halves[1], say(language, 'filmAsItIs'));
    const { chosen, of, halves } = this.choice;
    const wanted = JSON.stringify([this.choice, language, this.now.is === 'new']);
    if (this.panel.hidden || wanted === this.drawn) return;
    this.drawn = wanted;
    const focus = (this.root.activeElement as HTMLElement | null)?.dataset.of;
    const button = (name: string, text: string, act: () => void, more: { pressed?: boolean; note?: string; disabled?: boolean } = {}) => {
      const made = make('button', '', text);
      made.dataset.of = name;
      if (more.pressed !== undefined) made.ariaPressed = `${more.pressed}`;
      if (more.note) made.append(make('small', '', more.note));
      made.onclick = act;
      return made;
    };
    const level = (name: string) =>
      button(name, nameOf(language, name), () => this.acts.choose(name), { pressed: name === chosen, note: of[name] && nameOf(language, of[name]) });
    const byHand = manual(language, chosen);
    this.panel.replaceChildren(
      ...(byHand ? [make('p', '', byHand)] : []),
      ...presets.map(level),
      make('hr'),
      ...(this.now.is === 'new' || halves ? [button('halves', say(language, 'halves'), () => this.acts.compare(!halves), { pressed: halves })] : []),
      button('off', say(language, 'turnOff'), () => this.acts.off()),
      button('open', say(language, 'settings'), () => this.acts.open()),
    );
    if (focus) this.panel.querySelector<HTMLElement>(`[data-of="${focus}"]`)?.focus();
  }

  private readonly moved = (e: PointerEvent): void => {
    this.mouse = { x: e.clientX, y: e.clientY, at: e.timeStamp };
    if (e.type === 'pointerdown' && !this.panel.hidden && !this.under(e)) this.toggle(false);
  };

  // Keys for the bar do nothing in the page. What the browser does with them, going on to the next button and pressing it, needs no listener
  private readonly key = (e: KeyboardEvent): void => {
    const ours = !!this.root.activeElement;
    const closes = e.key === 'Escape' && !this.panel.hidden;
    if (!ours && !closes) return;
    e.stopImmediatePropagation();
    if (!closes || e.type !== 'keydown') return;
    this.toggle(false);
    if (ours) this.bar.focus();
  };
}
