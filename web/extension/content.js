// In every frame of the page that the extension may enter, but in a world of its own. Whether new frames are on is known here and nowhere else. In the page itself, not its frames, there is the ball too
import { measured } from './engine/choice.js';
import { chosen, readable, visibleArea } from './engine/page.js';
import { record } from './engine/record.js';
import { address, change, kept, onChange, times } from './settings.js';

let on = false;
let cover;
let quiet = false; // turned off by hand: until the page is loaded again nothing starts by itself
let late = 0; // s that the sound stays late by after switching off
let ball;
let hidden = false; // the ball was closed: until the page is loaded again
const written = record(); // for a report
const file = (name) => fetch(new URL(name, import.meta.url));
const ask = (name, value) => chrome.runtime.sendMessage({ ask: name, value }).catch(() => undefined);
const extension = {
  model: () => file('files/model.gguf').then((r) => r.arrayBuffer()),
  plan: () => WebAssembly.compileStreaming(file('engine/plan.wasm')),
  kept,
  known: times,
  above: () => ball?.raise(),
  seen: (...all) => written.seen(...all),
  others: async () => (await ask('busy')) ?? 0,
};
onChange((now, before) => {
  void cover?.choose();
  void ball?.choose();
  if (now.ball === false) removeBall();
  else if (before.ball === false) void show();
});

// What there is to see here: the video, what is made of it, and the frames of other sites, which the extension may not enter unasked
export function look() {
  const video = cover?.video ?? chosen(document);
  const frames = [...document.querySelectorAll('iframe')]
    .filter((f) => !f.contentDocument && /^https?:/.test(f.src))
    .map((f) => ({ address: address(f.src), area: visibleArea(f) }));
  const problem = video && !on ? readable(video) : undefined;
  const lines = video && Math.min(video.videoWidth, video.videoHeight);
  const large = !!video && video.clientWidth >= 200 && video.clientHeight >= 150; // enough for the ball
  return { on, late, frames, problem, lines, large, area: video ? visibleArea(video) : 0, address: address(location.href), ...cover?.state };
}

// From now on the largest video of this frame has new frames, also when the page goes on to another one, or shows one only later
export async function start() {
  on = true;
  const { Cover } = await import('./engine/cover.js');
  if (on) cover ??= new Cover(extension, (runs) => ask('button', runs));
}
export function stop() {
  on = false;
  quiet = true;
  late = cover?.stop() ?? late;
  if (cover) void ask('button', false);
  cover = undefined;
}
export const allow = () => void (quiet = false);

// The ball. It sees a video of the page itself without asking; one in a frame, and what else its open panel shows, background.js knows
const REST = 5000; // ms between two questions for frames
let asked = -Infinity;
let framed;
async function lookAround(whole) {
  if (!chrome.runtime?.id) return (removeBall(), {}); // the extension was updated, and this part of the old one is left
  const here = look();
  const inFrame = [...document.querySelectorAll('iframe')].some((f) => visibleArea(f) > Math.max(here.area, 200 * 150));
  if (whole || (inFrame && !on && (framed?.on || performance.now() - asked > REST))) {
    asked = performance.now();
    framed = await ask('look');
    if (framed && (whole || inFrame)) return { ...framed, video: isThere(framed) };
  }
  const page = inFrame && !on && framed ? framed : here;
  return { ...page, video: isThere(page) };
}
let was = false;
const isThere = (page) => (was = !!(page.on || page.large || (was && document.querySelector('video, iframe'))));
export async function show() {
  if (self !== top || hidden || ball || (await kept()).ball === false) return;
  const { Ball } = await import('./engine/ball.js');
  if (hidden) return;
  const act = (name, value) => ask(name, value);
  ball ??= new Ball({ look: lookAround, kept, act, gone: () => ((hidden = true), (ball = undefined)) });
}
function removeBall() {
  ball?.remove();
  ball = undefined;
}

// Starts by itself with the first video that plays, if the site of the page is one of those that the user has chosen. A frame of another site that such a page needs is on other pages too
export function watch() {
  const page = new URL([...location.ancestorOrigins].at(-1) ?? location.href).hostname;
  void show();
  const look = setInterval(async () => {
    if (on || quiet) return clearInterval(look);
    const video = chosen(document);
    if (!video || video.paused) return;
    const all = await kept();
    if (!all.sites?.[page]?.includes(address(location.href)) || !measured(all)) return;
    if ((await ask('quiet')) || on || quiet) return;
    void start();
  }, 500);
}

chrome.runtime.onMessage.addListener(({ name, value }, _, answer) => {
  if (name === 'look' && cover?.video) answer(look());
  if (name === 'stop') stop();
  if (name === 'record' && written.used) answer(written.text());
  if (self !== top) return;
  if (name === 'quiet') answer(quiet);
  if (name === 'busy' && cover?.busy) answer(cover.busy);
  if (name === 'top') answer({ host: location.protocol === 'https:' ? location.hostname : undefined, address: address(location.href), hidden });
  if (name === 'show') {
    hidden &&= !value; // asked for by hand
    void show();
  }
});
addEventListener('pagehide', () => {
  if (cover) void ask('button', false);
  if (written.used) void ask('keep', written.text());
});
