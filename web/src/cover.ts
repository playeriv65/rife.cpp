// New frames over the video of a page that knows nothing of them: an element that lies on the <video> and goes where it goes. The page may replace the video, load another
// one or another size, scroll to the next, or put it on full screen
import { Bar, type Choice } from './bar.js';
import { wanted, type Kept } from './choice.js';
import { chosen, depth, place, readable } from './page.js';
import { play, type Player, type Status } from './player.js';
import { shortfall, ShortfallWatch } from './shortfall.js';
import { remains } from './sound.js';
import { languageOf, manual, now as seenNow, presets, type Language, type Now } from './words.js';

export interface State {
  now: Now;
  choice: Choice;
}
// What the cover needs of the extension
export interface Extension {
  model: () => Promise<ArrayBuffer>;
  plan: () => Promise<WebAssembly.Module>;
  kept: () => Promise<Kept>;
  choose: (level: string) => void; // keeps it; `choose` of the cover is called then
  off: () => void;
  open: () => void; // the home page
  others: () => Promise<number>; // `busy` of the covers in other windows
}

const LOOK = 500; // ms between two looks at which video is meant
const CONTROLS = 96; // CSS pixels at the bottom for the browser's own controls and their shade
const SHOWN = 3500; // ms that these stay after the last movement
// What the page does to its video holds for the cover too. Its size and place are measured
const SAME = [
  ...['transform', 'transform-origin', 'translate', 'rotate', 'scale', 'opacity', 'filter', 'clip-path', 'mix-blend-mode'],
  ...['border-top-left-radius', 'border-top-right-radius', 'border-bottom-left-radius', 'border-bottom-right-radius'],
  ...['padding-top', 'padding-right', 'padding-bottom', 'padding-left'],
  ...['border-top-width', 'border-right-width', 'border-bottom-width', 'border-left-width'],
];

export class Cover {
  // No name that rules of the page are likely to mean, and the canvas is out of their reach
  private readonly host = document.createElement('rife-frames');
  private readonly inside = this.host.attachShadow({ mode: 'closed' });
  private canvas?: HTMLCanvasElement;
  private readonly words = document.createElement('div');
  video?: HTMLVideoElement;
  private player?: Player;
  private turn = 0; // of `begin`: only the last one counts
  private tried?: string; // the video that was begun with: another source or size is another one
  private looked = 0;
  private moved = -Infinity;
  private box = '';
  private on = true;
  private kept: Kept = {};
  state: State = { now: { is: 'waiting' }, choice: { chosen: 'balanced', of: {}, halves: false } };
  private readonly missing = new ShortfallWatch();
  private counted = 0;
  busy = 0; // share of its time that the GPU needs for our new frames
  private next?: Now['is']; // seen once: a moment of waiting is no change
  private readonly bar = new Bar({
    choose: (level) => this.files.choose(level),
    compare: (on) => this.compare(on),
    off: () => this.files.off(),
    open: () => this.files.open(),
  });

  constructor(
    private readonly files: Extension,
    private readonly told: (runs: boolean) => void, // new frames are made, or could be with another video
  ) {
    this.words.style.cssText = 'position:absolute;left:5%;right:5%;text-align:center;color:#fff;font-family:sans-serif;white-space:pre-line';
    for (const event of ['pointermove', 'pointerdown', 'keydown']) addEventListener(event, this.touched, { capture: true, passive: true });
    void this.choose();
    this.watch(performance.now());
  }

  // Returns the seconds that the sound of the video stays late by
  stop(): number {
    this.on = false;
    for (const event of ['pointermove', 'pointerdown', 'keydown']) removeEventListener(event, this.touched, { capture: true });
    this.leave();
    this.bar.remove();
    return this.video ? remains(this.video) : 0;
  }

  // The original in the right half
  compare(on: boolean): void {
    void this.player?.compare(on ? 'film' : undefined).then(() => this.look());
  }

  // `files.kept` may say something else now
  async choose(): Promise<void> {
    this.kept = await this.files.kept();
    this.missing.disturbed();
    if (this.player) this.player.wanted = this.wanted(this.player);
    this.look();
  }
  private wanted(player: Player, level = this.kept.level): string {
    return wanted({ ...this.kept, level }, this.lines, (items) => player.presetsBy(items));
  }
  private get lines(): number {
    return Math.min(this.video!.videoWidth, this.video!.videoHeight);
  }
  private get language(): Language {
    return languageOf(this.kept.language ?? navigator.language);
  }

  // What the bar says of this moment
  private look(): void {
    const { player, video, kept } = this;
    const { level = 'balanced' } = kept;
    const choice: Choice = { chosen: level, of: {}, halves: player?.halves === 'film' };
    if (player && video && !player.stopped) {
      choice.of = Object.fromEntries(presets.map((preset) => [preset, player.levelOf(this.wanted(player, preset))]));
      const status = player.status();
      if (performance.now() - this.counted >= 1000) void this.second(player, status, level);
      const now = seenNow(status, video, level);
      if (now && ([this.state.now.is, this.next].includes(now.is) || (this.state.now.is === 'preparing' && now.is === 'new'))) this.state.now = now;
      this.next = now?.is;
    }
    this.state = { now: this.state.now, choice };
    this.bar.tell(this.state.now, choice, this.language);
  }
  // Says once why new frames are missing, if they are for some seconds
  private async second(player: Player, status: Status, chosen: string): Promise<void> {
    const { visible, settled, rate, source, late, ms, level, lowest } = status;
    this.counted = performance.now();
    const plays = visible && settled && rate > 0;
    this.busy = plays ? (ms / 1000) * Math.max(0, rate - source / 2) : 0;
    if (!plays) return this.missing.disturbed();
    if (!this.missing.second(lowest ? late : 0)) return;
    const { busy } = this;
    const others = await this.files.others();
    const why = shortfall({ missed: late, busy, others, compares: false, tooSlow: false }); // the original in a half takes nothing
    if (player !== this.player || !why || !this.missing.says(why)) return;
    const percent = (share: number) => `${Math.round(100 * share)}%`;
    console.info(
      `RIFE: new frames are missing (${why}): ${percent(late)} late, ${level}, ${ms.toFixed(1)} ms per new frame, GPU ${percent(busy)}, other videos ${percent(others)}`,
    );
    this.bar.missing(why, why !== 'late' && manual(this.language, chosen) !== undefined && player.levelOf(this.wanted(player, 'smooth')) !== level);
  }
  private say(now: Now): void {
    this.state = { ...this.state, now };
    this.look();
  }
  private refuse(now: Now): void {
    this.say(now);
    this.told(false);
  }

  private readonly touched = (e: Event): void => {
    this.moved = this.video && (e.type === 'keydown' || e.composedPath().includes(this.video)) ? e.timeStamp : -Infinity;
  };

  private readonly watch = (now: number): void => {
    if (!this.on) return;
    requestAnimationFrame(this.watch);
    if (now - this.looked >= LOOK || (this.video && !this.video.isConnected)) {
      this.looked = now;
      const video = chosen(document, this.video);
      const what = video && `${video.currentSrc} ${video.videoWidth}x${video.videoHeight} ${!!video.mediaKeys}`;
      if (video !== this.video || (video && what !== this.tried)) {
        this.leave();
        this.video = video;
        this.tried = what;
        if (video) void this.begin(video);
        else {
          this.say({ is: 'waiting' });
          this.told(false);
        }
      } else if (this.player && !this.host.isConnected) this.box = ''; // the page has cleared its surroundings
      this.box &&= `${this.box} `; // styles can change without the size
      this.look();
    }
    if (this.player && this.video) this.follow(this.video, now);
    const halves = this.player?.halves === 'film' && this.canvas!.style.visibility === 'visible';
    // Without a video only the page itself says that it waits, not its frames too
    if (this.video || self === top) this.bar.follow(this.video?.getBoundingClientRect(), now, halves);
  };

  private async begin(video: HTMLVideoElement): Promise<void> {
    const turn = ++this.turn;
    const canvas = document.createElement('canvas');
    canvas.style.cssText = 'display:block;width:100%;height:100%';
    this.missing.begin();
    this.say({ is: 'preparing' });
    const told = (done: number, needed: number) => turn === this.turn && this.say({ is: 'preparing', done, needed });
    const failed = (e: Error) => this.refuse((e.cause as Now | undefined) ?? { is: 'failed', message: e.message ?? `${e}` });
    try {
      const problem = navigator.gpu ? readable(video) : isSecureContext ? 'no_webgpu' : 'insecure';
      if (problem) return this.refuse({ is: problem });
      const [model, plan] = await Promise.all([this.files.model(), this.files.plan()]);
      if (turn !== this.turn) return;
      const player = await play({ video, canvas, model, plan, told });
      if (turn !== this.turn) return player.stop();
      [this.player, this.canvas] = [player, canvas];
      this.inside.replaceChildren(canvas, this.words);
      player.onerror = (e) => {
        if (turn !== this.turn) return;
        this.leave();
        failed(e as Error);
      };
      await this.choose();
      if (turn === this.turn) this.told(true);
    } catch (e) {
      if (turn === this.turn) failed(e as Error);
    }
  }

  private leave(): void {
    ++this.turn;
    this.player?.stop();
    this.player = this.canvas = undefined;
    this.busy = 0;
    this.box = '';
    this.host.remove();
  }

  private follow(video: HTMLVideoElement, now: number): void {
    // Only what is in the browser's top layer lies over a video that is itself on full screen: a popover gets there. If a container is on full screen, nothing changes
    const full = video.matches(':fullscreen');
    const { left, top, width, height } = video.getBoundingClientRect();
    const box = `${full} ${left} ${top} ${width} ${height}`;
    if (box !== this.box) {
      this.lay(video, full);
      this.box = box;
    }
    const controls = video.controls && now - this.moved < SHOWN ? CONTROLS : 0;
    const clip = controls ? `inset(0 0 ${controls}px 0)` : 'none';
    if (this.canvas!.style.clipPath !== clip) this.canvas!.style.clipPath = clip;
    this.subtitles(video, controls, height);
  }

  private lay(video: HTMLVideoElement, full: boolean): void {
    const { host } = this;
    const from = getComputedStyle(video);
    const set = (all: Record<string, string>) => Object.entries(all).forEach(([k, v]) => host.style.setProperty(k, v, 'important'));
    this.canvas!.style.objectFit = from.objectFit;
    this.canvas!.style.objectPosition = from.objectPosition;
    if (full) {
      if (!host.matches(':popover-open')) {
        host.style.cssText = '';
        host.popover = 'manual';
        document.body.append(host); // the place in the page has no meaning there, but styles of ancestors would
        host.showPopover();
        this.bar.raise();
      }
      set({ all: 'initial', position: 'fixed', inset: '0', width: '100%', height: '100%', display: 'block', overflow: 'visible', 'pointer-events': 'none' });
      return;
    }
    if (host.popover) {
      if (host.matches(':popover-open')) host.hidePopover();
      host.popover = null;
      host.remove();
    }
    if (!host.isConnected || host.getRootNode() !== video.getRootNode()) {
      const { parent, before } = place(video);
      parent.insertBefore(host, before);
      host.slot = video.slot; // of a component that takes the video in
    }
    const size = { width: `${video.offsetWidth}px`, height: `${video.offsetHeight}px`, 'box-sizing': 'border-box', border: '0 solid transparent' };
    set({ all: 'initial', position: 'absolute', display: 'block', 'pointer-events': 'none', ...size, 'z-index': depth(video) });
    set(Object.fromEntries(SAME.map((k) => [k, from.getPropertyValue(k)])));
    // Where it is and where it ought to be: whatever the two are positioned by
    let [x, y] = [video.offsetLeft, video.offsetTop];
    set({ left: `${x}px`, top: `${y}px` });
    const [is, ought] = [host.getBoundingClientRect(), video.getBoundingClientRect()];
    const scale = ought.width / video.offsetWidth || 1;
    [x, y] = [x + (ought.left - is.left) / scale, y + (ought.top - is.top) / scale];
    set({ left: `${x}px`, top: `${y}px` });
  }

  // The browser draws the subtitles of a <track> into the video itself, below the cover
  private subtitles(video: HTMLVideoElement, controls: number, height: number): void {
    const cues = [...video.textTracks].filter((t) => t.mode === 'showing').flatMap((t) => [...(t.activeCues ?? [])] as VTTCue[]);
    const text = cues.map((c) => c.getCueAsHTML().textContent).join('\n');
    if (text !== this.words.textContent) {
      this.words.replaceChildren();
      if (text) this.words.append(Object.assign(document.createElement('span'), { textContent: text, style: 'background:rgba(0,0,0,0.8)' }));
    }
    if (!text) return;
    Object.assign(this.words.style, { bottom: `${controls || height * 0.05}px`, fontSize: `${height * 0.05}px`, visibility: this.canvas!.style.visibility });
  }
}
