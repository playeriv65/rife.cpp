// Over a video of another page: that new frames are on, with which level, and why not if they are not; a click on it opens the choice. It lies in the browser's top layer,
// so that nothing of the page covers it, and takes the mouse only where it is seen. Top right, where players of web pages have the least: their controls are at the bottom, titles at the top left
import { icon } from './labels.js';
import { line, nameOf, presets, say, type Language, type Now } from './words.js';

export interface Acts {
  choose(level: string): void; // `balanced`, or a level by name
  compare(on: boolean): void;
  off(): void;
  open(): void; // the home page
}
export interface Choice {
  chosen: string;
  levels: string[]; // by hand; none while the network is not there
  of: Record<string, string>; // the level of each preset, if known
  halves: boolean; // the right half shows the original
}

const [SHORTLY, LONGER, RESTS] = [4000, 12000, 2500]; // ms that it stays: after a change, with a problem, after the mouse has moved over the video
const NARROW = 480; // CSS pixels
const STEPS: Now['is'][] = ['new', 'preparing', 'paused', 'loading']; // all others are problems
const MOUSE = ['click', 'dblclick', 'auxclick', 'contextmenu', 'pointerdown', 'pointerup', 'mousedown', 'mouseup'];
const KEYS = ['keydown', 'keypress', 'keyup'] as const;

const sheet = new CSSStyleSheet();
sheet.replaceSync(`
  * { box-sizing: border-box; }
  :host { --text: #f2f5f6; --soft: #a9b4b8; --card: #121719f0; --edge: #ffffff1f; --raised: #ffffff1a; --accent: #86d2e9; }
  .at { position: absolute; top: calc(var(--top) + 12px); right: calc(var(--right) + 12px); max-width: calc(100% - 24px); display: flex; flex-direction: column;
    align-items: flex-end; gap: 6px; font: 13px/18px system-ui, 'Microsoft YaHei UI', 'PingFang SC', sans-serif; color: var(--text); opacity: 0; }
  .at.seen { opacity: 1; }
  .at.seen > * { pointer-events: auto; }
  button { font: inherit; color: inherit; background: none; border: 0; margin: 0; text-align: start; cursor: pointer; }
  button:focus-visible { outline: 2px solid var(--accent); outline-offset: -2px; }
  .bar { display: flex; align-items: center; gap: 8px; max-width: 100%; padding: 6px 10px 6px 8px; border-radius: 8px; background: var(--card); border: 1px solid var(--edge);
    font-variant-numeric: tabular-nums; }
  .bar:hover { background: #1f282b; }
  .bar b { font-weight: 600; }
  svg { width: 16px; height: 16px; flex: none; }
  .panel { width: 250px; max-width: 100%; max-height: var(--room); overflow-y: auto; overscroll-behavior: contain; padding: 6px; border-radius: 12px; background: var(--card);
    border: 1px solid var(--edge); }
  .panel button { display: flex; justify-content: space-between; gap: 8px; width: 100%; padding: 6px 10px; border-radius: 6px; }
  .panel button:hover { background: var(--raised); }
  .panel button[aria-pressed='true'] { background: #86d2e92e; color: var(--accent); }
  .panel small { font: inherit; color: var(--soft); }
  .panel h2 { font: inherit; color: var(--soft); margin: 6px 10px 2px; }
  .panel hr { border: 0; border-top: 1px solid var(--edge); margin: 6px 4px; }
  .half { position: absolute; top: calc(var(--top) + 54px); padding: 3px 8px; border-radius: 6px; background: var(--card); color: var(--text); font: 12px/16px system-ui, sans-serif; }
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
  private readonly halves = [make('span', 'half left'), make('span', 'half right')];
  private now: Now = { is: 'waiting' };
  private choice: Choice = { chosen: '', levels: [], of: {}, halves: false };
  private language: Language = 'en';
  private state = '';
  private until = 0;
  private narrow = false;
  private mouse = { x: -1, y: -1, at: -Infinity };
  private place = '';
  private drawn = ''; // what the panel was made of
  private full: Element | null = null;

  constructor(private readonly acts: Acts) {
    this.root.adoptedStyleSheets = [sheet];
    this.bar.innerHTML = icon;
    this.bar.append(make('b', '', 'RIFE'), this.text);
    this.bar.onclick = () => this.toggle(this.panel.hidden);
    this.panel.hidden = true;
    this.toggle(false);
    this.at.append(this.bar, this.panel);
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
    const state = `${now.is} ${now.is === 'new' && now.level} ${choice.chosen}`;
    if (state !== this.state) this.until = performance.now() + (STEPS.includes(now.is) ? SHORTLY : LONGER);
    this.state = state;
    this.write();
  }

  // For every picture of the page. video: where it is; none: in the corner of the window. halves: the right half shows the original at this moment
  follow(video: DOMRect | undefined, now: number, halves: boolean): void {
    const { left, top, width, height } = video ?? new DOMRect(0, 0, innerWidth, innerHeight);
    const { x, y, at } = this.mouse;
    const over = x >= left && x < left + width && y >= top && y < top + height;
    const seen =
      !this.panel.hidden || this.now.is === 'preparing' || now < this.until || (over && now - at < RESTS) || this.at.matches(':hover, :focus-within');
    if (!this.host.isConnected || document.fullscreenElement !== this.full) this.raise();
    const place = `${left} ${top} ${width} ${height} ${innerWidth} ${innerHeight}`;
    if (place !== this.place) {
      this.place = place;
      this.narrow = width < NARROW;
      const [hidden, right] = [Math.max(0, -top), Math.max(0, left + width - innerWidth)];
      const style = { all: 'initial', display: 'block', position: 'fixed', overflow: 'visible', 'pointer-events': 'none' };
      const box = { left: `${left}px`, top: `${top}px`, width: `${width}px`, height: `${height}px` };
      const room = `${Math.max(120, innerHeight - Math.max(0, top) - 66)}px`;
      const all = { ...style, ...box, '--top': `${hidden}px`, '--right': `${right}px`, '--room': room };
      for (const [k, v] of Object.entries(all)) this.host.style.setProperty(k, v, 'important');
      this.write();
    }
    if (seen !== this.at.classList.contains('seen')) {
      this.at.classList.toggle('seen', seen);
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

  private toggle(open: boolean): void {
    this.panel.hidden = !open;
    this.bar.ariaExpanded = `${open}`;
    this.write();
  }

  // Only what is seen is drawn anew
  private write(): void {
    if (!this.at.classList.contains('seen')) return;
    const { language } = this;
    const put = (e: HTMLElement, text: string) => e.textContent === text || (e.textContent = text);
    put(this.text, line(this.now, language, this.narrow));
    put(this.halves[0], say(language, 'newFrames'));
    put(this.halves[1], say(language, 'filmAsItIs'));
    const { chosen, levels, of, halves } = this.choice;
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
    const byHand = levels.length || presets.includes(chosen) ? levels : [chosen];
    this.panel.replaceChildren(
      ...presets.map(level),
      ...(byHand.length ? [make('h2', '', say(language, 'byHand')), ...byHand.map(level)] : []),
      make('hr'),
      ...(this.now.is === 'new' || halves ? [button('halves', say(language, 'halves'), () => this.acts.compare(!halves), { pressed: halves })] : []),
      button('off', say(language, 'turnOff'), () => this.acts.off()),
      button('open', say(language, 'open'), () => this.acts.open()),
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
