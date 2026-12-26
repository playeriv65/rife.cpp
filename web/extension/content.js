// In every frame of the page that the extension may enter, but in a world of its own. Whether new frames are on is known here and nowhere else
import { measured } from './engine/choice.js';
import { chosen, readable, visibleArea } from './engine/page.js';
import { address, change, kept, onChange } from './settings.js';

let on = false;
let cover;
let quiet = false; // turned off by hand: until the page is loaded again nothing starts by itself
let late = 0; // s that the sound stays late by after switching off
const file = (name) => fetch(new URL(name, import.meta.url));
const ask = (what) => chrome.runtime.sendMessage(what).catch(() => undefined);
const extension = {
  model: () => file('files/model.gguf').then((r) => r.arrayBuffer()),
  plan: () => WebAssembly.compileStreaming(file('engine/plan.wasm')),
  kept,
  choose: (level) => change({ level }),
  // A page cannot do these itself
  off: () => ask({ ask: 'off' }),
  open: () => ask({ ask: 'open' }),
  others: async () => (await ask({ ask: 'busy' })) ?? 0,
};
onChange(() => cover?.choose());

// What there is to see here: the video, what is made of it, and the frames of other sites, which the extension may not enter unasked
export function look() {
  const video = cover?.video ?? chosen(document);
  const frames = [...document.querySelectorAll('iframe')]
    .filter((f) => !f.contentDocument && /^https?:/.test(f.src))
    .map((f) => ({ address: address(f.src), area: visibleArea(f) }));
  const problem = video && !on ? readable(video) : undefined;
  const lines = video && Math.min(video.videoWidth, video.videoHeight);
  return { on, late, frames, problem, lines, area: video ? visibleArea(video) : 0, address: address(location.href), ...cover?.state };
}

// From now on the largest video of this frame has new frames, also when the page goes on to another one, or shows one only later
export async function start() {
  on = true;
  const { Cover } = await import('./engine/cover.js');
  if (on) cover ??= new Cover(extension, (runs) => ask({ on: runs }));
}
export function stop() {
  on = false;
  quiet = true;
  late = cover?.stop() ?? late;
  if (cover) void ask({ on: false });
  cover = undefined;
}
export const allow = () => void (quiet = false);

// Starts by itself with the first video that plays, if the site of the page is one of those that the user has chosen. A frame of another site that such a page needs is on other pages too
export function watch() {
  const page = new URL([...location.ancestorOrigins].at(-1) ?? location.href).hostname;
  const look = setInterval(async () => {
    if (on || quiet) return clearInterval(look);
    const video = chosen(document);
    if (!video || video.paused) return;
    const all = await kept();
    if (!all.sites?.[page]?.includes(address(location.href)) || !measured(all)) return;
    if ((await ask({ ask: 'quiet' })) || on || quiet) return;
    void start();
  }, 500);
}

chrome.runtime.onMessage.addListener(({ name, value }, _, answer) => {
  if (name === 'look' && cover?.video) answer(look());
  if (name === 'compare') cover?.compare(value);
  if (name === 'stop') stop();
  if (name === 'quiet') answer(quiet);
  if (name === 'busy' && cover?.busy) answer(cover.busy);
});
addEventListener('pagehide', () => cover && ask({ on: false }));
