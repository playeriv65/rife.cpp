import { play } from '../dist/player.js';
import { Shared } from '../dist/shared.js';

const at = (id) => document.getElementById(id);
const [stage, tab, frame, status] = ['stage', 'tab', 'frame', 'status'].map(at);
const plan = WebAssembly.compileStreaming(fetch('../dist/plan.wasm'));
const model = fetch(new URLSearchParams(location.search).get('model') ?? 'model.gguf').then((r) => r.arrayBuffer());
let shared;
let player;
let canvas;
let turn = 0;

const say = (text) => (status.textContent = text);

// For every size of the film a network of its own. Until it is ready the film is shown as it comes
async function begin() {
  const { video } = shared;
  if (!video.videoWidth || (player && canvas.width === video.videoWidth && canvas.height === video.videoHeight)) return;
  const mine = ++turn;
  player?.stop();
  canvas?.remove();
  player = undefined;
  canvas = document.createElement('canvas');
  stage.append(canvas);
  try {
    const made = await play({ video, canvas, model: await model, plan: await plan });
    if (mine !== turn) return made.stop();
    player = made;
    player.onerror = (e) => say(e.message);
  } catch (e) {
    if (mine === turn) say(e.message);
  }
}

function end() {
  ++turn;
  player?.stop();
  shared?.stop();
  shared?.video.remove();
  canvas?.remove();
  shared = player = canvas = undefined;
  stage.dataset.view = '';
  for (const id of ['area', 'again', 'full']) at(id).hidden = true;
}

at('share').onclick = async () => {
  end();
  try {
    shared = await Shared.ask();
  } catch (e) {
    return say(e.name === 'NotAllowedError' ? '' : e.message);
  }
  tab.srcObject = shared.whole;
  stage.prepend(shared.video);
  shared.video.addEventListener('resize', begin);
  shared.onbox = draw;
  shared.onend = end;
  stage.dataset.view = 'tab';
  for (const id of ['area', 'again', 'full']) at(id).hidden = false;
};
at('full').onclick = () => stage.requestFullscreen();
at('again').onclick = () => shared.place();
at('area').onclick = () => ((stage.dataset.view = stage.dataset.view ? '' : 'tab'), draw());

// Where the picture of the tab lies on the page
function scale() {
  const { width, height } = shared.size;
  const k = Math.min(stage.clientWidth / width, stage.clientHeight / height);
  return { k, x: (stage.clientWidth - width * k) / 2, y: (stage.clientHeight - height * k) / 2 };
}
let first = true;
function draw() {
  const { box } = shared;
  frame.hidden = !box;
  if (!box) return;
  if (first) stage.dataset.view = ''; // found: from now on only the film is seen
  first = false;
  const { k, x, y } = scale();
  Object.assign(frame.style, { left: `${x + box.x * k}px`, top: `${y + box.y * k}px`, width: `${box.width * k}px`, height: `${box.height * k}px` });
}
addEventListener('resize', () => shared && draw());

// The frame: near an edge or corner that one moves, in the middle all of it. The cut follows when the button is let go
frame.onpointerdown = (down) => {
  frame.setPointerCapture(down.pointerId);
  const { left, top, right, bottom } = frame.getBoundingClientRect();
  const { k } = scale();
  const old = shared.box;
  const NEAR = 16;
  const west = down.clientX < left + NEAR;
  const east = down.clientX > right - NEAR;
  const north = down.clientY < top + NEAR;
  const south = down.clientY > bottom - NEAR;
  const all = !(west || east || north || south);
  frame.onpointermove = (e) => {
    const [dx, dy] = [(e.clientX - down.clientX) / k, (e.clientY - down.clientY) / k];
    const [x, y] = [old.x + (all || west ? dx : 0), old.y + (all || north ? dy : 0)];
    const [r, b] = [old.x + old.width + (all || east ? dx : 0), old.y + old.height + (all || south ? dy : 0)];
    shared.box = { x, y, width: Math.max(64, r - x), height: Math.max(64, b - y) };
    draw();
  };
  frame.onpointerup = () => {
    frame.onpointermove = frame.onpointerup = null;
    const wanted = shared.box;
    shared.box = old;
    shared.place(wanted);
  };
};

setInterval(() => {
  if (!shared) return;
  if (!shared.box) return say('Looking for the film. It has to play');
  if (!player) return say('Preparing …');
  const s = player.status();
  shared.wait(s.rate ? 0.0015 * shared.beat.gap : 0);
  const { width, height } = shared.box;
  say(
    `${(s.shown + s.given).toFixed(0)} frames/s, ${s.shown.toFixed(0)} of them new · film ${(1000 / shared.beat.gap).toFixed(2)} · ${width} × ${height} · level ${s.level + 1} · ${s.ms.toFixed(1)} ms per new frame`,
  );
}, 500);
export const current = () => shared;
export const state = () => ({
  box: shared?.box,
  size: shared?.size,
  ...player?.status(),
  film: 1000 / shared?.beat.gap,
  behind: shared?.sound?.behind,
  late: shared?.sound?.late,
  lag: shared?.lag,
  found: shared?.found.map((b) => Object.values(b).join()),
});
