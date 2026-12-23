import { play } from '../dist/player.js';

const at = (id) => document.getElementById(id);
const [video, canvas, stage, status] = ['video', 'canvas', 'stage', 'status'].map(at);
let model;
let player;
let turn = 0;

const plan = WebAssembly.compileStreaming(fetch('../dist/plan.wasm'));
const say = (text) => (status.textContent = text);

async function start() {
  const mine = ++turn;
  player?.stop();
  player = undefined;
  if (!video.videoWidth) return say('Choose a video');
  if (!model) return say('Choose a model file (rife-*.gguf)');
  say('Preparing …');
  try {
    const made = await play({ video, canvas, model: await model, plan: await plan });
    if (mine !== turn) return made.stop();
    player = made;
    player.onerror = (e) => say(e.message);
  } catch (e) {
    say(e.message);
  }
}

at('file').addEventListener('change', ({ target }) => {
  if (!target.files[0]) return;
  URL.revokeObjectURL(video.src);
  video.src = URL.createObjectURL(target.files[0]);
});
at('model').addEventListener('change', ({ target }) => {
  model = target.files[0]?.arrayBuffer();
  void start();
});
video.addEventListener('loadedmetadata', () => void start());
for (const radio of document.querySelectorAll('[name=view]')) radio.addEventListener('change', () => (stage.dataset.view = radio.value));

// Beside the new frames the video is drawn on a canvas too: while Chrome shows a video with 30 frames per second itself, it draws the whole page only 30 times
const original = at('original');
const copy = () => {
  if (stage.dataset.view === 'beside') {
    if (original.width !== video.videoWidth) [original.width, original.height] = [video.videoWidth, video.videoHeight];
    original.getContext('2d', { alpha: false }).drawImage(video, 0, 0);
  }
  video.requestVideoFrameCallback(copy);
};
video.requestVideoFrameCallback(copy);

setInterval(() => {
  if (!player || video.paused) return;
  const s = player.status();
  say(`${(s.shown + s.given).toFixed(0)} frames/s, ${s.shown.toFixed(0)} of them new · level ${s.level + 1} · ${s.ms.toFixed(1)} ms per new frame`);
}, 500);

// ?video=URL&model=URL opens both at once
const query = new URLSearchParams(location.search);
if (query.has('model')) model = fetch(query.get('model')).then((r) => (r.ok ? r.arrayBuffer() : Promise.reject(new Error(`${r.url}: ${r.status}`))));
if (query.has('video')) video.src = query.get('video');
export const state = () => player?.status();
