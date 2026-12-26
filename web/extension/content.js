// In every frame of the page that the extension may enter, but in a world of its own
import { Cover } from './engine/cover.js';
import { chosen, visibleArea } from './engine/page.js';

let cover;
const file = (name) => fetch(new URL(name, import.meta.url));
const NAME = 'rife-kit'; // under which the home page keeps its settings, as JSON (app/lib/start_web.dart)
const kept = async () => JSON.parse((await chrome.storage.local.get(NAME))[NAME] ?? '{}');
const tell = (state) => chrome.runtime.sendMessage(state).catch(() => {});
const extension = {
  model: () => file('files/model.gguf').then((r) => r.arrayBuffer()),
  plan: () => WebAssembly.compileStreaming(file('engine/plan.wasm')),
  kept,
  choose: async (level) => chrome.storage.local.set({ [NAME]: JSON.stringify({ ...(await kept()), level }) }),
  // A page cannot do these itself
  off: () => tell({ ask: 'off' }),
  open: () => tell({ ask: 'open' }),
};
chrome.storage.onChanged.addListener(() => void cover?.choose());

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
  cover ??= new Cover(extension, tell);
}

export function stop() {
  const late = cover?.stop() ?? 0;
  cover = undefined;
  return { late };
}

addEventListener('pagehide', () => cover && tell({ on: 'no' }));
