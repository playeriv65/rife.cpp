// In the page, but in a world of its own: finds the video and lays a canvas over it.
import { play } from './dist/player.js';
import { largest, readable } from './dist/page.js';

let running;

const file = (name) => new URL(name, import.meta.url);

export async function toggle() {
  if (running) {
    running.stop();
    running = undefined;
    return { on: false };
  }
  const video = largest(document);
  if (!video) return undefined;
  const problem = !navigator.gpu ? 'WebGPU is not available on this page' : readable(video);
  if (problem) return { problem };
  const cover = new Cover(video);
  running = cover;
  try {
    await cover.start();
    return { on: true };
  } catch (e) {
    cover.stop();
    running = undefined;
    return { problem: e.message };
  }
}

// The canvas beside the video in the page, always as large and where the video is; the page's own controls lie over both as before
class Cover {
  constructor(video) {
    this.video = video;
    this.canvas = document.createElement('canvas');
    this.watch = new ResizeObserver(() => this.place());
    this.resized = () => void this.start().catch(() => this.stop()); // another video, or the same in another size
  }

  async start() {
    const { video, canvas } = this;
    this.player?.stop();
    this.player = undefined;
    const turn = (this.turn = (this.turn ?? 0) + 1);
    const [model, plan] = await Promise.all([
      fetch(file('model.gguf')).then((r) => r.arrayBuffer()),
      WebAssembly.compileStreaming(fetch(file('dist/plan.wasm'))),
    ]);
    if (!canvas.isConnected) {
      video.after(canvas);
      this.watch.observe(video);
      video.addEventListener('resize', this.resized);
    }
    this.place();
    const player = await play({ video, canvas, model, plan });
    if (turn !== this.turn) return player.stop();
    this.player = player;
    player.onerror = () => this.stop();
  }

  place() {
    const { video, canvas } = this;
    const style = getComputedStyle(video);
    Object.assign(canvas.style, {
      position: 'absolute',
      left: `${video.offsetLeft}px`,
      top: `${video.offsetTop}px`,
      width: `${video.offsetWidth}px`,
      height: `${video.offsetHeight}px`,
      objectFit: style.objectFit === 'fill' ? 'contain' : style.objectFit,
      objectPosition: style.objectPosition,
      zIndex: style.zIndex,
      transform: style.transform,
      pointerEvents: 'none',
    });
  }

  stop() {
    this.turn = (this.turn ?? 0) + 1;
    this.player?.stop();
    this.watch.disconnect();
    this.video.removeEventListener('resize', this.resized);
    this.canvas.remove();
  }
}
