// The performance monitor (web/src/monitor.ts) over a video that the app shows: numbers of the filter of mpv in the place of those of our WebGPU player
import { Monitor } from '../../dist/monitor.js';
import { languageOf } from '../../dist/words.js';
import { app } from '../app.js';

// left: frames left out in the last second
export function numbersOf(filter, left) {
  const rate = Number(filter.fps);
  return { source: Number(filter['source-fps']), rate, late: rate ? Math.min(1, left / rate) : 0, level: filter.level, ms: Number(filter['frame-mean-ms']) };
}

class FilmMonitor {
  #host = document.createElement('rife-frames');
  #monitor = new Monitor();
  #video;
  #left = 0;

  constructor() {
    this.#host.popover = 'manual'; // above a video on full screen too
    this.#host.attachShadow({ mode: 'closed' }).append(this.#monitor.element);
  }

  // Once a second
  draw(video, filter, language) {
    const left = Number(filter['left-out']);
    if (video !== this.#video) {
      this.#monitor.begin();
      [this.#video, this.#left] = [video, left];
    }
    const numbers = numbersOf(filter, Math.max(0, left - this.#left));
    this.#left = left;
    // What is seen of the video
    const box = video.getBoundingClientRect();
    const [x, y] = [box.left, box.top].map((at) => Math.max(0, at));
    const [width, height] = [Math.min(innerWidth, box.right) - x, Math.min(innerHeight, box.bottom) - y];
    const px = { all: 'initial', position: 'fixed', left: `${x}px`, top: `${y}px`, width: `${width}px`, height: `${height}px`, 'pointer-events': 'none' };
    for (const [k, v] of Object.entries(px)) this.#host.style.setProperty(k, v, 'important');
    // What came to the top last lies above: a video on full screen, or this
    const full = document.fullscreenElement;
    if (!this.#host.matches(':popover-open') || full !== this.full) {
      this.hide();
      document.body.append(this.#host);
      this.#host.showPopover();
      this.full = full;
    }
    this.#host.style.setProperty('display', 'block', 'important');
    const is = filter.state === 'working' && filter.level ? 'new' : 'preparing';
    this.#monitor.draw({ is }, numbers, { width: video.videoWidth, height: video.videoHeight }, languageOf(language ?? navigator.language), true);
  }
  hide() {
    this.#host.remove(); // which also closes it
  }
}
app.monitor = new FilmMonitor();
