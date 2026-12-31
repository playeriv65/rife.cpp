// What the tests and measurements do inside of the browser
import { begin } from '../dist/drawing.js';
import { describe } from '../dist/facts.js';
import { rates } from '../dist/actions.js';
import { kernels } from '../dist/kernels.js';
import { kernels as rgb } from '../dist/rgb.js';
import { kernels as opponents } from '../dist/opponents.js';
import { play } from '../dist/player.js';
import { convert as converted } from '../dist/convert.js';
import { Film } from '../dist/film.js';
import { NewRate } from '../dist/new_rate.js';
import { compare, compared, Frames, growing, interpolate, probe, release } from '../dist/tools.js';
import { needs, Rife, texels } from '../dist/rife.js';
import { Screen } from '../dist/screen.js';

const bytes = async (url) => (await fetch(url)).arrayBuffer();

export async function device() {
  const adapter = await navigator.gpu.requestAdapter();
  if (!adapter) throw new Error('no WebGPU adapter');
  const made = await adapter.requestDevice(needs(adapter));
  made.onuncapturederror = ({ error }) => console.log(`WebGPU: ${error.message}`);
  void made.lost.then(({ reason, message }) => reason === 'destroyed' || console.log(`device lost: ${message}`));
  return made;
}

export async function open(folder, options, gpu) {
  gpu ??= await device();
  const [model, plan] = await Promise.all([bytes(`${folder}/model.gguf`), WebAssembly.compileStreaming(fetch('/dist/plan.wasm'))]);
  return Rife.open(gpu, { model, plan, ...options });
}

// Starts of new frames, each with what the one before has kept: whether they measured where a group shares its sums, and what they kept. The third has a record without it
export async function starts(folder) {
  const { know } = await import('../dist/sharing.js');
  const [model, plan] = await Promise.all([bytes(`${folder}/model.gguf`), WebAssembly.compileStreaming(fetch('/dist/plan.wasm'))]);
  const { createShaderModule } = GPUDevice.prototype;
  let measured;
  GPUDevice.prototype.createShaderModule = function (d) {
    measured ||= !!d.label?.startsWith('sharing');
    return createShaderModule.call(this, d);
  };
  const place = { seen() {}, wants() {}, behind() {}, failed: (e) => console.log(`WebGPU: ${e.message}`) };
  const all = [];
  let kept;
  for (const without of [false, false, true, false]) {
    if (without) delete kept.sharing;
    know(); // as in a page that has just been opened
    measured = false;
    const known = { get: async () => kept, keep: (_, times) => (kept = structuredClone(times)) };
    const before = kept;
    const canvas = document.createElement('canvas');
    const drawing = await begin({ model, plan, width: 128, height: 128, first: false, phone: false }, canvas, place, known);
    while (kept === before) await new Promise((done) => setTimeout(done, 50));
    drawing.stop();
    all.push([measured, kept.sharing?.shared_in]);
  }
  return all;
}

// A GPU that does single frames in `alone` ms, and in `busy` ms after it has worked for a while: what `begin` says to it
export async function verdict(folder, { alone, busy }) {
  const [model, plan] = await Promise.all([bytes(`${folder}/model.gguf`), WebAssembly.compileStreaming(fetch('/dist/plan.wasm'))]);
  Rife.prototype.time = async () => alone;
  Rife.prototype.timeBusy = async () => busy;
  const place = { seen() {}, wants() {}, behind() {}, failed: (e) => console.log(`WebGPU: ${e.message}`) };
  try {
    (await begin({ model, plan, width: 128, height: 128, first: true, phone: false }, document.createElement('canvas'), place)).stop();
    return 'plays';
  } catch (e) {
    return e.cause?.is ?? e.message;
  }
}

// Every kernel on its own, with the values of its constants that stand in the source: what the compiler of this browser says to it
export async function compile() {
  const gpu = await device();
  const failed = {};
  const took = {};
  const half = gpu.features.has('shader-f16');
  const wide = !gpu.features.has('texture-formats-tier1');
  for (const [name, { wgsl: source, constants, textures }] of Object.entries({ ...(await kernels()), ...(await rgb()) })) {
    if (!half && !name.endsWith('_fp32_only')) continue;
    const wgsl = texels(source, wide);
    const start = performance.now();
    const module = gpu.createShaderModule({ code: wgsl });
    const sizes = Object.fromEntries(constants.filter((c) => wgsl.includes(`SIZE_${c}`)).map((c) => [c, c === 6 ? 1024 : c === 2 ? 8 : 128]));
    for (const t of textures) sizes[`WIDTH_${t}`] = sizes[`HEIGHT_${t}`] = 64;
    await gpu.createComputePipelineAsync({ layout: 'auto', compute: { module, constants: sizes } }).catch((e) => (failed[name] = e.message));
    const { messages } = await module.getCompilationInfo();
    if (messages.length) failed[name] = messages.map((m) => `${m.lineNum}: ${m.message}`).join('\n');
    took[name] = Math.round(performance.now() - start);
  }
  return { failed, took };
}

// A level by its number or its name, 720-4
const numberOf = (rife, level) => (typeof level === 'string' ? rife.levels.findIndex((l) => l.name === level) : level);

export function planes(rife, data) {
  let at = 0;
  const parts = rife.planes.map(({ width, height }) => data.subarray(at, (at += width * height)));
  return (_, textures) =>
    textures.forEach((texture, i) => {
      const { width, height } = rife.planes[i];
      rife.device.queue.writeTexture({ texture }, parts[i], { bytesPerRow: width * data.BYTES_PER_ELEMENT }, [width, height]);
    });
}

// The same from textures on the GPU, as a video's frames come: an upload takes longer than the network
function stored(rife, data) {
  const textures = rife.planes.map(({ width, height }) =>
    rife.device.createTexture({ size: [width, height], format: 'r8unorm', usage: GPUTextureUsage.COPY_DST | GPUTextureUsage.COPY_SRC }),
  );
  planes(rife, data)(undefined, textures);
  return (encoder, to) => textures.forEach((texture, i) => encoder.copyTextureToTexture({ texture }, { texture: to[i] }, [texture.width, texture.height]));
}

async function read(rife, call, sample = 1) {
  const { size } = rife.output;
  const host = rife.device.createBuffer({ size, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ });
  await call((encoder) => encoder.copyBufferToBuffer(rife.output, 0, host, 0, size));
  await host.mapAsync(GPUMapMode.READ);
  const all = new Uint8Array(host.getMappedRange());
  const made = new Uint8Array(sample * rife.planes.reduce((n, p) => n + p.width * p.height, 0));
  let to = 0;
  for (const { width, height, at, words } of rife.planes)
    for (let y = 0; y < height; ++y, to += width * sample) made.set(all.subarray(4 * (at + y * words), 4 * (at + y * words) + width * sample), to);
  host.destroy();
  return made;
}

// case.json: { options: Options, frames: number, calls: [{ a, b, t, level, beside, ahead }] }, ahead: the frame after b comes before the call, true: and what it needs is begun, frames in I.bin; the results go to out/N.
// options may be a list: the calls with each of them, one after the other
const kept = []; // a browser compiles a kernel once for all networks of a device as long as one is there that has it
export async function frames(folder, shared) {
  const { options, frames: count, calls } = await (await fetch(`${folder}/case.json`)).json();
  const gpu = shared ?? (await device());
  let n = 0;
  for (const one of [options].flat()) n = await answer(folder, kept[kept.push(await open(folder, one, gpu)) - 1], count, calls, n);
  if (!shared) gpu.destroy();
  return n;
}
// The same for the folders 0 to `count` - 1 in this one, on one device. Returns what failed, by folder
export async function many(folder, count) {
  const gpu = await device();
  const failed = {};
  for (let i = 0; i < count; ++i) await frames(`${folder}/${i}`, gpu).catch((e) => (failed[i] = e.message));
  gpu.destroy();
  return failed;
}
async function answer(folder, rife, count, calls, first) {
  const start = performance.now();
  for (let l = 0; l < rife.levels.length; ++l) if (calls.some((c) => c.level === l)) await rife.prepare(l);
  console.log(`compiled in ${Math.round(performance.now() - start)} ms; levels ${JSON.stringify(rife.levels)}`);
  const sources = [];
  for (let i = 0; i < count; ++i) sources.push({ id: i, source: planes(rife, new Uint8Array(await bytes(`${folder}/${i}.bin`))) });
  for (const [i, { a, b, t, level, beside, ahead }] of calls.entries()) {
    if (beside) await rife.beside(beside.method, beside.area, await opponents());
    if (ahead !== undefined) {
      rife.take(sources[b + 1], level);
      if (ahead && !rife.ahead(b, b + 1, level)) throw new Error('nothing was begun');
      if (ahead) await rife.goOn();
    }
    const made = await read(rife, (record) => rife.interpolate(sources[a], sources[b], t, level, record));
    await fetch(`${folder}/out/${first + i}`, { method: 'PUT', body: made });
  }
  return first + calls.length;
}

// Each width needs a plan of its own. Keep one device and release each network after its picture.
export async function widths(folder, sizes, bits, rgb, off) {
  const gpu = await device();
  const model = await bytes(`${folder}/model.gguf`),
    plan = await WebAssembly.compileStreaming(fetch('/dist/plan.wasm'));
  for (const width of sizes) {
    const video = { width, height: 16, bits, rgb };
    const rife = await Rife.open(gpu, { video, model, plan, fullRange: true, chromaLocation: 0, sharedInBuffer: true, realtime: false, off });
    await rife.prepare(0);
    const frames = [];
    for (const id of [0, 1]) {
      const data = await bytes(`${folder}/${width}-${id}`);
      frames.push({ id, source: planes(rife, bits === 8 ? new Uint8Array(data) : new Float16Array(data)) });
    }
    const made = await read(rife, (record) => rife.interpolate(frames[0], frames[1], 0.5, 0, record), bits === 8 ? 1 : 2);
    await fetch(`${folder}/out/${width}`, { method: 'PUT', body: made });
    rife.destroy();
  }
  gpu.destroy();
  return sizes.length;
}

export async function gpu() {
  return describe(await navigator.gpu.requestAdapter());
}

export async function facts() {
  const adapter = await navigator.gpu.requestAdapter();
  return { ...describe(adapter), rates: await rates() };
}

const tail = (v) => {
  const s = [...v].sort((x, y) => x - y);
  const at = (q) => s[Math.min(s.length - 1, Math.floor(q * s.length))];
  return Object.fromEntries(
    Object.entries({ mean: v.reduce((x, y) => x + y, 0) / v.length, p90: at(0.9), p95: at(0.95), p99: at(0.99), max: at(1) }).map(([k, x]) => [
      k,
      +x.toFixed(3),
    ]),
  );
};

// The two first frames of a case in turn, every one of them new to the engine: `one`, a new frame and one output in the middle; `film`, 24 to 60 fps, the mean of the
// GPU's time per interval with two or one outputs. ms on the GPU; `wall`: per interval, with `ahead`
// of them on their way: with few the GPU waits for the browser and lowers its clock. `alone`: end to end, one frame after the other. levels: numbers or names, 720-4
export async function bench(folder, { levels, count = 200, kernels: profile = false, ahead = 2, ...more }) {
  const { options } = await (await fetch(`${folder}/case.json`)).json();
  const rife = await open(folder, { ...options, ...more });
  const data = [0, 1].map(async (i) => stored(rife, new Uint8Array(await bytes(`${folder}/${i}.bin`))));
  const sources = await Promise.all(data);
  const made = {};
  const speed = rife.speedTest(true);
  for (const wanted of levels) {
    const level = numberOf(rife, wanted);
    await rife.prepare(level);
    const { name } = rife.levels[level];
    let id = 0;
    const frame = (i) => ({ id: i, source: sources[i & 1] });
    const series = async (n, times) => {
      const ms = [];
      const waiting = [];
      for (let i = 0; i < n; ++i, ++id) {
        const all = times(i).map((t) => rife.interpolate(frame(id), frame(id + 1), t, level));
        waiting.push(Promise.all(all).then((v) => ms.push(v.reduce((x, y) => x + y, 0))));
        if (waiting.length >= ahead) await waiting.shift();
      }
      await Promise.all(waiting);
      id += 2;
      return ms;
    };
    const one = () => [0.5];
    const film = (i) => (i % 2 ? [0.2, 0.6] : [0.4, 0.8]);
    await speed.times(() => rife.interpolate(frame(id), frame(++id), 0.5, level), 0);
    const start = performance.now();
    const ms = await series(count, one);
    const wall = (performance.now() - start) / count;
    const result = (made[name] = { one: tail(ms), wall: +wall.toFixed(3) });
    const alone = [];
    for (let i = 0; i < count; ++i) {
      const start = performance.now();
      await rife.interpolate(frame(id), frame(++id), 0.5, level);
      alone.push(performance.now() - start);
    }
    result.alone = tail(alone);
    await series(10, film);
    result.film = tail(await series(count, film));
    if (!profile) continue;
    console.log(`${name}: ${JSON.stringify(result)}`);
    const sums = new Map();
    for (let i = 0; i < 30; ++i, ++id) {
      const timings = [];
      await rife.interpolate(frame(id), frame(id + 1), 0.5, level, undefined, timings);
      for (const { role, kernel, ms } of timings) sums.set(`${role} | ${kernel}`, (sums.get(`${role} | ${kernel}`) ?? 0) + ms / 30);
    }
    result.kernels = Object.fromEntries([...sums].map(([k, v]) => [k, +v.toFixed(3)]));
  }
  rife.device.destroy();
  return made;
}

// A film of `fps` frames per second at `rate`, computed when each frame comes, as bench --play does: per interval ms of the GPU, and until all is done.
// draw: every output goes on a canvas too, in the `same` commands or `apart`
export async function paced(folder, { level: name, fps = 24, rate = 60, seconds = 10, draw, ...more }) {
  const { options } = await (await fetch(`${folder}/case.json`)).json();
  const rife = await open(folder, { ...options, ...more });
  const sources = await Promise.all([0, 1].map(async (i) => stored(rife, new Uint8Array(await bytes(`${folder}/${i}.bin`)))));
  const level = numberOf(rife, name);
  await rife.prepare(level);
  const { width, height } = rife.planes[0];
  const canvas = Object.assign(document.createElement('canvas'), { width, height, style: 'width: 100vw' });
  document.body.append(canvas);
  const screen = draw && new Screen(rife, canvas, (e) => console.log(`${e}`));
  const show = (encoder) => screen.showOutput(encoder);
  const made = async (a, b, t) => {
    const one = rife.interpolate(a, b, t, level, draw === 'same' ? show : undefined);
    if (draw === 'apart') {
      const encoder = rife.device.createCommandEncoder();
      show(encoder);
      rife.device.queue.submit([encoder.finish()]);
    }
    return one;
  };
  const [first, second, all, wall] = [[], [], [], []];
  const begin = performance.now();
  const warm = 3 * fps;
  for (let i = 0; i < seconds * fps + warm; ++i) {
    const due = begin + (i * 1000) / fps;
    while (performance.now() < due) await new Promise((done) => setTimeout(done, Math.max(0, due - performance.now() - 1)));
    const frame = (id) => ({ id, source: sources[id & 1] });
    const times = [];
    for (let n = Math.ceil((i * rate) / fps + 1e-6); n < ((i + 1) * rate) / fps - 1e-6; ++n) times.push((n * fps) / rate - i);
    const start = performance.now();
    const ms = await Promise.all(times.map((t) => made(frame(i), frame(i + 1), t)));
    if (i < warm) continue;
    wall.push(performance.now() - start);
    all.push(ms.reduce((x, y) => x + y, 0));
    first.push(ms[0]);
    second.push(...ms.slice(1));
  }
  rife.device.destroy();
  return { [`paced ${name}`]: { interval: tail(all), run: tail(first), output: tail(second), wall: tail(wall) } };
}

// Every texture of a call, as fp32 numbers in out/NAME-WIDTHxHEIGHT-FORMAT: to find the first map that is wrong
export async function textures(folder, level = 0) {
  const all = [];
  const create = GPUDevice.prototype.createTexture;
  GPUDevice.prototype.createTexture = function (d) {
    const texture = create.call(this, { ...d, usage: d.usage | GPUTextureUsage.COPY_SRC });
    all.push(texture);
    return texture;
  };
  const { options } = await (await fetch(`${folder}/case.json`)).json();
  const rife = await open(folder, options);
  await rife.prepare(level);
  const [a, b] = await Promise.all([0, 1].map(async (id) => ({ id, source: stored(rife, new Uint8Array(await bytes(`${folder}/${id}.bin`))) })));
  await rife.interpolate(a, b, 0.5, level);
  for (const [i, texture] of all.entries()) {
    const { width, height, format } = texture;
    const channels = format.startsWith('rgba') ? 4 : format.startsWith('rg') ? 2 : 1;
    const size = channels * (format.includes('16') ? 2 : format.includes('32') ? 4 : 1);
    const bytesPerRow = Math.ceil((width * size) / 256) * 256;
    const buffer = rife.device.createBuffer({ size: bytesPerRow * height, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ });
    const encoder = rife.device.createCommandEncoder();
    encoder.copyTextureToBuffer({ texture }, { buffer, bytesPerRow }, [width, height]);
    rife.device.queue.submit([encoder.finish()]);
    await buffer.mapAsync(GPUMapMode.READ);
    await fetch(`${folder}/out/${i}-${width}x${height}-${format}`, { method: 'PUT', body: buffer.getMappedRange().slice(0) });
    buffer.destroy();
  }
  return all.length;
}

// Where the host's time goes, ms per call: recording and submitting, until the GPU is done, and the same for a submission of nothing
export async function host(folder, { level: wanted = 1, count = 100 } = {}) {
  const { options } = await (await fetch(`${folder}/case.json`)).json();
  const rife = await open(folder, options);
  const data = await Promise.all([0, 1].map(async (i) => stored(rife, new Uint8Array(await bytes(`${folder}/${i}.bin`)))));
  const level = numberOf(rife, wanted);
  await rife.prepare(level);
  const made = { record: [], done: [], gpu: [], uploads: [], nothing: [], map: [] };
  const small = rife.device.createBuffer({ size: 16, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ });
  for (let i = 0; i < count; ++i) {
    let upload = 0;
    const frame = (id) => ({
      id,
      source: (...all) => {
        const start = performance.now();
        data[id & 1](...all);
        upload += performance.now() - start;
      },
    });
    const start = performance.now();
    const call = rife.interpolate(frame(i), frame(i + 1), 0.5, level);
    const recorded = performance.now();
    const gpu = await call;
    const end = performance.now();
    rife.device.queue.submit([]);
    await rife.device.queue.onSubmittedWorkDone();
    const empty = performance.now();
    rife.device.queue.writeBuffer(small, 0, new Uint32Array(4));
    await small.mapAsync(GPUMapMode.READ);
    small.unmap();
    const mapped = performance.now();
    const all = { record: recorded - start, done: end - start, gpu, uploads: upload, nothing: empty - end, map: mapped - empty };
    if (i > 20) for (const k in all) made[k].push(all[k]);
  }
  return Object.fromEntries(Object.entries(made).map(([k, v]) => [k, tail(v)]));
}

// What a program draws into canvases, one row in the middle, read on the GPU: Chrome without a window shows no WebGPU canvas on Linux and reads none back
function drawn() {
  const { configure, getCurrentTexture } = GPUCanvasContext.prototype;
  let gpu;
  let texture;
  GPUCanvasContext.prototype.configure = function (c) {
    gpu = c.device;
    return configure.call(this, { ...c, usage: GPUTextureUsage.RENDER_ATTACHMENT | GPUTextureUsage.COPY_SRC });
  };
  GPUCanvasContext.prototype.getCurrentTexture = function () {
    return (texture = getCurrentTexture.call(this));
  };
  return async () => {
    if (!texture) return undefined;
    const { width, height } = texture;
    const row = Math.ceil((4 * width) / 256) * 256;
    const host = gpu.createBuffer({ size: row, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ });
    const encoder = gpu.createCommandEncoder();
    encoder.copyTextureToBuffer({ texture, origin: [0, height >> 1] }, { buffer: host, bytesPerRow: row }, [width, 1]);
    texture = undefined;
    gpu.queue.submit([encoder.finish()]);
    await host.mapAsync(GPUMapMode.READ);
    const data = new Uint8Array(host.getMappedRange()).slice(0, 4 * width);
    host.destroy();
    return data;
  };
}

// Two frames of FOLDER/FILE and a new one between them, as the canvas gets them: `points` of each as RGB, as the canvas has them. hdr: as in hdr.ts; way: how the frames are read, else as the player does.
// With `whole` the pictures go to out/given and out/new, as fp32 RGBA or 8 bits per channel
export async function shown(folder, { file, hdr, way, points = [], whole }) {
  const { configure } = GPUCanvasContext.prototype;
  GPUCanvasContext.prototype.configure = function (c) {
    return configure.call(this, { ...c, usage: GPUTextureUsage.RENDER_ATTACHMENT | GPUTextureUsage.COPY_SRC });
  };
  const video = Object.assign(document.createElement('video'), { src: `${folder}/${file}`, muted: true });
  document.body.append(video);
  const event = (name) => new Promise((done, failed) => ((video[`on${name}`] = done), (video.onerror = () => failed(new Error(video.error.message)))));
  await event('loadeddata');
  const [width, height] = [video.videoWidth, video.videoHeight];
  const rife = await open(folder, { video: { width, height, rgb: false, bits: hdr ? 10 : 8 }, fullRange: true });
  await rife.prepare(0);
  const canvas = document.createElement('canvas');
  const screen = new Screen(rife, canvas, (e) => console.log(`WebGPU: ${e.message}`), hdr);
  const context = canvas.getContext('webgpu');
  const colors = [];
  for (const [id, time] of [0, 0.25].entries()) {
    video.currentTime = time;
    await event('seeked');
    const frame = new VideoFrame(video);
    colors.push({ format: frame.format, ...frame.colorSpace.toJSON() });
    const source = hdr
      ? (await (way ? screen.reader.read(frame, way === 'texture') : screen.load(frame))).source
      : (encoder, planes) => screen.read(encoder, frame, planes);
    await rife.take({ id, source }, 0);
    frame.close();
  }
  const read = async (texture, name) => {
    const [half, blue] = [texture.format === 'rgba16float', texture.format === 'bgra8unorm'];
    const row = Math.ceil((width * (half ? 8 : 4)) / 256) * 256;
    const host = rife.device.createBuffer({ size: row * height, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ });
    const encoder = rife.device.createCommandEncoder();
    encoder.copyTextureToBuffer({ texture }, { buffer: host, bytesPerRow: row }, [width, height]);
    rife.device.queue.submit([encoder.finish()]);
    await host.mapAsync(GPUMapMode.READ);
    const data = host.getMappedRange().slice(0);
    host.destroy();
    if (whole) await fetch(`${folder}/out/${name}`, { method: 'PUT', body: data });
    const value = (bits) => (bits >> 15 ? -1 : 1) * (bits & 0x7c00 ? 2 ** (((bits >> 10) & 31) - 15) * (1 + (bits & 1023) / 1024) : (bits & 1023) * 2 ** -24);
    const [halves, codes] = [new Uint16Array(data), new Uint8Array(data)];
    const at = (x, y, c) => (half ? value(halves[(y * row) / 2 + 4 * x + c]) : codes[y * row + 4 * x + (blue ? 2 - c : c)] / 255);
    return points.map(([x, y]) => [0, 1, 2].map((c) => at(x, y, c)));
  };
  screen.showFrame(rife.planesOf(1));
  const given = await read(context.getCurrentTexture(), 'given');
  let texture;
  const held = (id) => ({ id, source: () => {} });
  const making = rife.interpolate(held(0), held(1), 0.5, 0, (encoder) => {
    screen.showOutput(encoder);
    texture = context.getCurrentTexture();
  });
  const made = await read(texture, 'new');
  await making;
  rife.device.destroy();
  return { colors, given, new: made, canvas: context.getConfiguration()?.toneMapping?.mode };
}

// Plays a film in a page whose screen has HDR or not, in the page and in a worker: what the canvas is in the end, and whether new frames came
export async function ranges(folder, file) {
  const media = window.matchMedia;
  const { configure } = GPUCanvasContext.prototype;
  const made = {};
  for (const high of [true, false])
    for (const apart of [false, true]) {
      window.matchMedia = (query) => (query === '(dynamic-range: high)' ? { matches: high } : media.call(window, query));
      let format;
      GPUCanvasContext.prototype.configure = function (c) {
        if (this.canvas instanceof HTMLCanvasElement) format = c.format;
        return configure.call(this, c);
      };
      const video = Object.assign(document.createElement('video'), { src: `${folder}/${file}`, muted: true, loop: true });
      const canvas = document.createElement('canvas');
      for (const e of [video, canvas]) e.style = 'position:absolute;left:0;top:0;width:640px';
      document.body.append(video, canvas);
      await new Promise((done) => (video.onloadedmetadata = done));
      const [model, plan] = await Promise.all([bytes(`${folder}/model.gguf`), WebAssembly.compileStreaming(fetch('/dist/plan.wasm'))]);
      const player = await play({ video, canvas, model, plan, apart });
      let failed;
      player.onerror = (e) => (failed = e.message);
      player.wanted = player.status().presets.smooth;
      await video.play();
      let new_ = 0;
      for (const until = performance.now() + 6000; performance.now() < until && new_ < 5 && !failed;) {
        await new Promise((done) => setTimeout(done, 250));
        if (player.status().ms > 0) ++new_;
      }
      made[`${high ? 'high' : 'standard'} ${apart ? 'worker' : 'page'}`] = { format, failed, frames: new_ > 0, apart: player.status().apart };
      player.stop();
      video.remove();
      canvas.remove();
    }
  window.matchMedia = media;
  GPUCanvasContext.prototype.configure = configure;
  return made;
}

// Plays a video of the folder in which a white disc moves by `speed` pixels a second over something darker, and looks where it is in every picture that is drawn: how
// evenly it moves, and how far (s) it is behind the time of the video
export async function playback(folder, { file = 'video.webm', seconds = 6, speed = 200 } = {}) {
  const row = drawn();
  const video = Object.assign(document.createElement('video'), { src: `${folder}/${file}`, muted: true });
  const canvas = document.createElement('canvas');
  // Over the video, as in use: Chrome draws a whole page only 30 times a second while it shows a video with 30 frames
  for (const e of [video, canvas]) e.style = 'position:absolute;left:0;top:0;width:640px';
  document.body.append(video, canvas);
  await new Promise((done, failed) => ((video.onloadedmetadata = done), (video.onerror = () => failed(new Error(video.error.message)))));
  const [model, plan] = await Promise.all([bytes(`${folder}/model.gguf`), WebAssembly.compileStreaming(fetch('/dist/plan.wasm'))]);
  const start = performance.now();
  const player = await play({ video, canvas, model, plan });
  const prepared = Math.round(performance.now() - start);
  const errors = [];
  player.onerror = (e) => errors.push(e.stack ?? e.message);
  const reads = [];
  let ticks = 0;
  let status;
  await video.play();
  await new Promise((done) => {
    const look = (now) => {
      if (video.ended || video.currentTime > seconds || errors.length) return done();
      requestAnimationFrame(look);
      ++ticks;
      const time = video.currentTime;
      reads.push(row().then((data) => data && { now, time, data }));
      if (ticks % 60 === 0) status = player.status();
    };
    requestAnimationFrame(look);
  });
  const seen = (await Promise.all(reads)).filter(Boolean).map(({ now, time, data }) => {
    let [sum, at] = [0, 0];
    for (let x = 0; x < data.length / 4; ++x) {
      const light = Math.max(0, data[4 * x + 1] - 160);
      [sum, at] = [sum + light, at + light * x];
    }
    return { now, time, x: at / sum, light: Math.max(...data.filter((_, i) => i % 4 === 1)) };
  });
  player.stop();
  const steady = seen.filter((s, i) => i > 30 && s.x > video.videoHeight / 5); // all of the disc has come in, its radius is a sixth
  // The place of the disc against the clock of the screen, less its mean: what the eye sees of uneven motion
  const off = steady.map((s) => s.x - (speed * s.now) / 1000);
  const mean = off.reduce((x, y) => x + y, 0) / off.length;
  const gaps = steady.slice(1).map((s, i) => s.now - steady[i].now);
  return {
    prepared,
    errors,
    status,
    ticks,
    pictures: seen.length,
    light: seen.at(-1)?.light,
    uneven: off.length && tail(off.map((x) => Math.abs(x - mean))), // pixels
    behind: steady.length && tail(steady.map((s) => s.time - s.x / speed)),
    gap: gaps.length && tail(gaps), // ms between pictures
    missed: seen
      .slice(1)
      .flatMap((s, i) => (s.now - seen[i].now > 25 ? [`${Math.round(s.now - seen[0].now)}+${Math.round(s.now - seen[i].now)}`] : []))
      .join(' '), // ms after the first picture, and how long
    steps: steady.slice(1, 25).map((s, i) => +(s.x - steady[i].x).toFixed(1)),
  };
}

// Converts FOLDER/NAME here in the page, for the frames as the encoder gets them: out/raw, planes behind each other, with their times. The file is thrown away
export async function encoded(folder, name, job) {
  const [model, plan] = await Promise.all([bytes(`${folder}/model.gguf`), WebAssembly.compileStreaming(fetch('/dist/plan.wasm'))]);
  const rates = await NewRate.open(plan);
  const film = await Film.open(`${folder}/${name}`, rates);
  const given = [];
  const encode = VideoEncoder.prototype.encode;
  VideoEncoder.prototype.encode = function (frame, options) {
    given.push({ time: frame.timestamp / 1e6, format: frame.format, frame: frame.clone() });
    return encode.call(this, frame, options);
  };
  const seen = [];
  const save = async () => {
    for (let one; (one = given.shift());) {
      const data = new Uint8Array(one.frame.allocationSize());
      await one.frame.copyTo(data);
      one.frame.close();
      seen.push(one.time);
      await fetch(`${folder}/out/${encodeURIComponent(name)}-${String(seen.length - 1).padStart(5, '0')}`, { method: 'PUT', body: data });
    }
  };
  const made = await converted(
    film,
    job,
    { model, plan, rates },
    name,
    new WritableStream({ write: save }),
    () => {},
    () => {},
    new AbortController().signal,
  );
  await save();
  VideoEncoder.prototype.encode = encode;
  return { ...made, times: seen, facts: film.facts };
}

// The tool as RIFE Kit uses it; the result goes to out/NAME
// Several calls of these functions in one page, which compiles the kernels once: [[FUNCTION, ...ARGUMENTS]...]
export async function each(folder, calls) {
  const made = [];
  for (const [f, ...rest] of calls) made.push(await { comparison, encoded, shots, tool }[f](folder, ...rest));
  return made;
}
async function modelOf(folder) {
  const url = `${folder}/model.gguf`;
  const hash = new Uint8Array(await crypto.subtle.digest('SHA-256', await bytes(url)));
  return { url, sha256: [...hash].map((b) => b.toString(16).padStart(2, '0')).join('') };
}
export async function tool(folder, name, job, { cancelAt } = {}) {
  const url = new URL(`${folder}/${name}`, location.href).href;
  const model = await modelOf(folder);
  // As a file that somebody has chosen
  const input = URL.createObjectURL(await (await fetch(url)).blob());
  const facts = await probe(input);
  const cancel = new AbortController();
  const told = [];
  const start = performance.now();
  let first;
  const files = async () => {
    const names = [];
    const root = await navigator.storage.getDirectory();
    for await (const [folder, handle] of (await root.getDirectoryHandle('rife-kit', { create: true })).entries())
      for await (const file of handle.keys()) names.push(`${folder}/${file}`);
    return names.length;
  };
  try {
    const progress = (fraction, remaining) => {
      first ??= performance.now();
      told.push({ fraction, remaining });
      if (fraction >= cancelAt) cancel.abort();
    };
    let toldFirst = null; // what is not kept, if it is told before everything else
    const notKept = (what) => (toldFirst = told.length ? 'too late' : what);
    const made = await interpolate(input, name, model, job, progress, notKept, cancel.signal);
    const end = performance.now();
    await fetch(`${folder}/out/${encodeURIComponent(made.name)}`, { method: 'PUT', body: await (await fetch(made.output)).blob() });
    const kept = await files();
    await release(made.output);
    return {
      ...made,
      told_first: toldFirst,
      facts,
      ready_s: (first - start) / 1000,
      seconds: (end - first) / 1000,
      told: told.length,
      last: told.at(-1),
      kept,
      left: await files(),
    };
  } catch (e) {
    return { failed: e.name, message: e.message, facts, told: told.length, left: await files() };
  }
}

// A comparison as RIFE Kit keeps it: is it there before and after it was made, can it be played from the first pieces on, do the oldest ones make room, and once more for other films?
export async function comparison(folder, name, job) {
  const input = new URL(`${folder}/${name}`, location.href).href;
  const model = await modelOf(folder);
  const [set, file] = ['one', 'film.mp4'];
  const bytesOf = async (url) => (await (await fetch(url)).blob()).size;
  const before = !!(await compared(set, file));
  const cancel = new AbortController();
  const cancelled = await compare(input, model, job, set, file, (fraction) => fraction >= 0.2 && cancel.abort(), cancel.signal).catch((e) => e.name);
  const directory = await (await navigator.storage.getDirectory()).getDirectoryHandle('rife-kit-comparisons');
  const parts = await Array.fromAsync((await directory.getDirectoryHandle(set)).keys());
  const video = Object.assign(document.createElement('video'), { muted: true });
  const ended = new Promise((done, failed) => {
    video.onended = done;
    video.onerror = () => failed(new Error(video.error.message));
  });
  let whole = false;
  const early = new Promise((told) => (video.onloadeddata = () => told(!whole)));
  const play = () => {
    const url = video.src ? undefined : growing(set, file);
    if (!url) return;
    video.src = url;
    void video.play();
  };
  const made = await compare(input, model, job, set, file, play, new AbortController().signal);
  whole = true;
  const grown = { early: await early, another: growing(set, 'another.mp4') ?? null };
  await ended;
  grown.length = video.currentTime;
  const kept = await compared(set, file);
  const same = !!kept && (await bytesOf(kept)) === (await bytesOf(made));
  // Three of 100 MB, and one more is wanted
  const own = await directory.getDirectoryHandle(set);
  const names = async () => (await Array.fromAsync(own.keys())).sort();
  for (const name of ['a.mp4', 'b.mp4', 'c.mp4']) {
    const to = await (await own.getFileHandle(name, { create: true })).createWritable();
    await to.truncate(100e6);
    await to.close();
    await new Promise((done) => setTimeout(done, 20));
  }
  await compared(set, 'b.mp4'); // it is there: nothing goes
  const full = await names();
  await compared(set, 'd.mp4');
  const room = await names();
  const other = !!(await compared('other', file));
  return { before, cancelled, parts, after: !!kept, same, grown, full, room, other, sets: await Array.fromAsync(directory.keys()) };
}

// Pictures as the comparison of two files takes them: the mean of every one, and how long they took
export async function shots(folder, name, { count = 1e9, ...more }) {
  const frames = new Frames(new URL(`${folder}/${name}`, location.href).href, more);
  const means = [];
  const start = performance.now();
  for (let one; means.length < count && (one = await frames.next());) {
    let sum = 0;
    for (let i = 1; i < one.length; i += 4) sum += one[i];
    means.push((4 * sum) / one.length);
  }
  frames.stop();
  return { means, ms: (performance.now() - start) / means.length };
}
