// New frames over the video of a page that knows nothing of them: an element that lies on the <video> and goes where it goes. The page may replace the video, load another
// one or another size, scroll to the next, or put it on full screen
import { chosen, depth, place, readable } from './page.js';
import { play, type Player } from './player.js';
import { remains } from './sound.js';

export interface State {
  on: 'yes' | 'waiting' | 'no'; // waiting: for a video that can be seen
  problem?: string; // why not
}
export interface Files {
  model: () => Promise<ArrayBuffer>;
  plan: () => Promise<WebAssembly.Module>;
  level: (lines: number) => Promise<string>; // for a video with so many, as Player.wanted takes it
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
  private video?: HTMLVideoElement;
  private player?: Player;
  private turn = 0; // of `begin`: only the last one counts
  private tried?: string; // the video that was begun with: another source or size is another one
  private looked = 0;
  private moved = -Infinity;
  private box = '';
  private on = true;

  constructor(
    private readonly files: Files,
    private readonly told: (state: State) => void,
  ) {
    this.words.style.cssText = 'position:absolute;left:5%;right:5%;text-align:center;color:#fff;font-family:sans-serif;white-space:pre-line';
    for (const event of ['pointermove', 'pointerdown', 'keydown']) addEventListener(event, this.touched, { capture: true, passive: true });
    if (!chosen(document)) told({ on: 'waiting' }); // it may still be loading, or an advertisement comes first
    this.watch(performance.now());
  }

  // Returns the seconds that the sound of the video stays late by
  stop(): number {
    this.on = false;
    for (const event of ['pointermove', 'pointerdown', 'keydown']) removeEventListener(event, this.touched, { capture: true });
    this.leave();
    return this.video ? remains(this.video) : 0;
  }

  // `files.level` may say something else now
  async choose(): Promise<void> {
    const { player, video } = this;
    if (!player || !video) return;
    const level = await this.files.level(Math.min(video.videoWidth, video.videoHeight));
    if (player === this.player) player.wanted = level;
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
        else this.told({ on: 'waiting' });
      } else if (this.player && !this.host.isConnected) this.box = ''; // the page has cleared its surroundings
      this.box &&= `${this.box} `; // styles can change without the size
    }
    if (this.player && this.video) this.follow(this.video, now);
  };

  private async begin(video: HTMLVideoElement): Promise<void> {
    const turn = ++this.turn;
    const canvas = document.createElement('canvas');
    canvas.style.cssText = 'display:block;width:100%;height:100%';
    try {
      const problem = readable(video);
      if (problem) throw new Error(problem);
      const [model, plan] = await Promise.all([this.files.model(), this.files.plan()]);
      if (turn !== this.turn) return;
      const player = await play({ video, canvas, model, plan });
      if (turn !== this.turn) return player.stop();
      [this.player, this.canvas] = [player, canvas];
      this.inside.replaceChildren(canvas, this.words);
      player.onerror = (e) => {
        if (turn === this.turn) this.leave();
        this.told({ on: 'no', problem: String((e as Error).message ?? e) });
      };
      await this.choose();
      if (turn === this.turn) this.told({ on: 'yes' });
    } catch (e) {
      if (turn === this.turn) this.told({ on: 'no', problem: (e as Error).message });
    }
  }

  private leave(): void {
    ++this.turn;
    this.player?.stop();
    this.player = this.canvas = undefined;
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
