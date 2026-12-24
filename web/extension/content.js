// In every frame of the page that the extension may enter, but in a world of its own
import { Cover } from './dist/cover.js';
import { chosen, visibleArea } from './dist/page.js';

let cover;
const file = (name) => fetch(new URL(name, import.meta.url));
const files = { model: () => file('model.gguf').then((r) => r.arrayBuffer()), plan: () => WebAssembly.compileStreaming(file('dist/plan.wasm')) };
const tell = (state) => chrome.runtime.sendMessage(state).catch(() => {});

// What there is to see here: the size of the video, and the frames of other sites, which the extension may not enter unasked
export function look() {
  const video = chosen(document);
  const frames = [...document.querySelectorAll('iframe')]
    .filter((f) => !f.contentDocument && /^https?:/.test(f.src))
    .map((f) => ({ site: `${new URL(f.src).origin}/*`, area: visibleArea(f) }));
  return { on: !!cover, area: video ? visibleArea(video) : 0, frames };
}

// From now on the largest video of this frame has new frames, also when the page goes on to another one, or shows one only later
export function start() {
  if (navigator.gpu) cover ??= new Cover(files, tell);
  else tell({ on: 'no', problem: isSecureContext ? 'WebGPU is not available in this browser' : 'Browsers have WebGPU only on pages with https' });
}

export function stop() {
  const late = cover?.stop() ?? 0;
  cover = undefined;
  return { late };
}

addEventListener('pagehide', () => cover && tell({ on: 'no' }));
