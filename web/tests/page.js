// What the tests and measurements do inside of the browser
import { kernels } from '../dist/kernels.js';
import { needs, Rife, texels } from '../dist/rife.js';

const bytes = async (url) => (await fetch(url)).arrayBuffer();

export async function device() {
  const adapter = await navigator.gpu.requestAdapter();
  if (!adapter) throw new Error('no WebGPU adapter');
  const made = await adapter.requestDevice(needs(adapter));
  made.onuncapturederror = ({ error }) => console.log(`WebGPU: ${error.message}`);
  void made.lost.then(({ reason, message }) => reason === 'destroyed' || console.log(`device lost: ${message}`));
  return made;
}

export async function open(folder, options) {
  const gpu = await device();
  const [model, plan] = await Promise.all([bytes(`${folder}/model.gguf`), WebAssembly.compileStreaming(fetch('/dist/plan.wasm'))]);
  return Rife.open(gpu, { model, plan, ...options });
}

// Every kernel on its own, with the values of its constants that stand in the source: what the compiler of this browser says to it
export async function compile() {
  const gpu = await device();
  const failed = {};
  const took = {};
  const half = gpu.features.has('shader-f16');
  const wide = !gpu.features.has('texture-formats-tier1');
  for (const [name, { wgsl: source, constants }] of Object.entries(kernels)) {
    if (!half && !name.endsWith('_fp32_only')) continue;
    const wgsl = texels(source, wide);
    const start = performance.now();
    const module = gpu.createShaderModule({ code: wgsl });
    const sizes = Object.fromEntries(constants.filter((c) => wgsl.includes(`SIZE_${c}`)).map((c) => [c, c === 6 ? 1024 : 128]));
    await gpu.createComputePipelineAsync({ layout: 'auto', compute: { module, constants: sizes } }).catch((e) => (failed[name] = e.message));
    const { messages } = await module.getCompilationInfo();
    if (messages.length) failed[name] = messages.map((m) => `${m.lineNum}: ${m.message}`).join('\n');
    took[name] = Math.round(performance.now() - start);
  }
  return { failed, took };
}

export function planes(rife, data) {
  let at = 0;
  const parts = rife.planes.map(({ width, height }) => data.subarray(at, (at += width * height)));
  return (_, textures) =>
    textures.forEach((texture, i) => {
      const { width, height } = rife.planes[i];
      rife.device.queue.writeTexture({ texture }, parts[i], { bytesPerRow: width }, [width, height]);
    });
}

async function read(rife, call) {
  const { size } = rife.output;
  const host = rife.device.createBuffer({ size, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ });
  await call((encoder) => encoder.copyBufferToBuffer(rife.output, 0, host, 0, size));
  await host.mapAsync(GPUMapMode.READ);
  const all = new Uint8Array(host.getMappedRange());
  const made = new Uint8Array(rife.planes.reduce((n, p) => n + p.width * p.height, 0));
  let to = 0;
  for (const { width, height, at, words } of rife.planes)
    for (let y = 0; y < height; ++y, to += width) made.set(all.subarray(4 * (at + y * words), 4 * (at + y * words) + width), to);
  host.destroy();
  return made;
}

// case.json: { options: Options, frames: number, calls: [{ a, b, t, level }] }, frames in I.bin; the results go to out/N
export async function frames(folder) {
  const { options, frames: count, calls } = await (await fetch(`${folder}/case.json`)).json();
  const rife = await open(folder, options);
  const start = performance.now();
  for (let l = 0; l < rife.levels.length; ++l) if (calls.some((c) => c.level === l)) await rife.prepare(l);
  console.log(`compiled in ${Math.round(performance.now() - start)} ms; levels ${JSON.stringify(rife.levels)}`);
  const sources = [];
  for (let i = 0; i < count; ++i) sources.push({ id: i, source: planes(rife, new Uint8Array(await bytes(`${folder}/${i}.bin`))) });
  for (const [i, { a, b, t, level }] of calls.entries()) {
    const made = await read(rife, (record) => rife.interpolate(sources[a], sources[b], t, level, record));
    await fetch(`${folder}/out/${i}`, { method: 'PUT', body: made });
  }
  rife.device.destroy();
  return calls.length;
}

export async function adapter() {
  const a = await navigator.gpu.requestAdapter();
  return a && { vendor: a.info.vendor, architecture: a.info.architecture, description: a.info.description, features: [...a.features].sort().join(' ') };
}

const tail = (v) => {
  const s = [...v].sort((x, y) => x - y);
  const at = (q) => s[Math.min(s.length - 1, Math.floor(q * s.length))];
  return Object.fromEntries(Object.entries({ mean: v.reduce((x, y) => x + y, 0) / v.length, p90: at(0.9), p95: at(0.95), p99: at(0.99), max: at(1) }).map(([k, x]) => [k, +x.toFixed(3)]));
};

// The two first frames of a case in turn, every one of them new to the engine: `one`, a new frame and one output in the middle; `film`, 24 to 60 fps, the mean of the
// GPU's time per interval with two or one outputs. ms on the GPU; `wall`: per output, with two calls on their way
export async function bench(folder, { levels, count = 200, kernels: profile = false, warm = 60, ...more }) {
  const { options } = await (await fetch(`${folder}/case.json`)).json();
  const rife = await open(folder, { ...options, ...more });
  const data = [0, 1].map(async (i) => planes(rife, new Uint8Array(await bytes(`${folder}/${i}.bin`))));
  const sources = await Promise.all(data);
  const made = {};
  for (const level of levels) {
    await rife.prepare(level);
    const { height, block } = rife.levels[level];
    let id = 0;
    const frame = (i) => ({ id: i, source: sources[i & 1] });
    const series = async (n, times) => {
      const ms = [];
      const waiting = [];
      for (let i = 0; i < n; ++i, ++id) {
        const all = times(i).map((t) => rife.interpolate(frame(id), frame(id + 1), t, level));
        waiting.push(Promise.all(all).then((v) => ms.push(v.reduce((x, y) => x + y, 0))));
        if (waiting.length > 1) await waiting.shift();
      }
      await Promise.all(waiting);
      id += 2;
      return ms;
    };
    const one = () => [0.5];
    const film = (i) => (i % 2 ? [0.2, 0.6] : [0.4, 0.8]);
    await series(warm, one);
    const start = performance.now();
    const ms = await series(count, one);
    const wall = (performance.now() - start) / count;
    const result = (made[`${height} lines, block ${block}`] = { one: tail(ms), wall: +wall.toFixed(3) });
    await series(10, film);
    result.film = tail(await series(count, film));
    if (!profile) continue;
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
  const [a, b] = await Promise.all([0, 1].map(async (id) => ({ id, source: planes(rife, new Uint8Array(await bytes(`${folder}/${id}.bin`))) })));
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
