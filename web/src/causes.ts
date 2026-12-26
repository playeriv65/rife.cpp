// Why a new frame takes as long as it does in this browser: the clock of the GPU, what a launch and a pass cost, what is not the GPU's time, arithmetic with 32 bits, the
// size of a work-group, and the kernels one by one. For /kit/?log (log.ts) and tests/webkit.mjs. Every figure is ms per new frame by the clock of the page, with
// calls on their way so that the GPU never waits: not every browser has timestamps, and some round them.
import { open, pipeline } from './gpu.js';
import { needs, Rife, type Source } from './rife.js';

const VIDEO = { width: 1920, height: 1080, rgb: false };
const LEVEL = 0; // the first level, which every GPU gets
const AHEAD = 6; // as speed.ts
const grey: Source = () => {};
const p99 = (all: number[]) => [...all].sort((x, y) => x - y)[Math.ceil(0.99 * all.length) - 1];
const text = (ms: number) => (Number.isNaN(ms) ? '?' : ms.toFixed(ms < 1 ? 3 : 2)); // ?: too few frames in this time
const mean = (all: number[]) => all.reduce((x, y) => x + y, 0) / all.length;

// Frames one after the other for some ms. rest: ms that the GPU has nothing to do after each. Returns when each one was done, and its timestamps if there are any
async function frames(rife: Rife, span: number, ahead = AHEAD, rest = 0): Promise<{ at: number; gpu: number }[]> {
  const made: { at: number; gpu: number }[] = [];
  const waiting: Promise<unknown>[] = [];
  const begin = performance.now();
  for (let id = 0; performance.now() - begin < span; ++id) {
    const one = rife.interpolate({ id, source: grey }, { id: id + 1, source: grey }, 0.5, LEVEL);
    waiting.push(one.then((gpu) => made.push({ at: performance.now() - begin, gpu })));
    if (waiting.length >= ahead) await waiting.shift();
    if (rest) await new Promise((done) => setTimeout(done, rest));
  }
  await Promise.all(waiting);
  rife.forget();
  return made;
}
// ms per frame of those that were done from `from` on
function rate(made: { at: number }[], from: number, to = Infinity): number {
  const all = made.filter(({ at }) => at >= from && at < to);
  return all.length < 2 ? NaN : (all[all.length - 1].at - all[0].at) / (all.length - 1);
}

async function opened(model: ArrayBuffer, plan: WebAssembly.Module, change: (wanted: GPUDeviceDescriptor) => void = () => {}): Promise<Rife> {
  const adapter = (await navigator.gpu.requestAdapter({ powerPreference: 'high-performance' }))!;
  const wanted = needs(adapter);
  change(wanted);
  const rife = await Rife.open(await open(adapter, wanted), { model, plan, video: VIDEO, fullRange: true });
  await rife.prepare(LEVEL);
  return rife;
}

const NOTHING = /* wgsl */ `
@group(0) @binding(0) var<storage, read_write> o : array<u32>;
@compute @workgroup_size(64) fn main(@builtin(global_invocation_id) id : vec3<u32>) { o[id.x] = o[id.x] + 1u; }`;

export async function causes(model: ArrayBuffer, plan: WebAssembly.Module, told: (line: string) => void): Promise<void> {
  const rife = await opened(model, plan);
  const { device } = rife;
  const features = [...device.features].filter((f) => /f16|timestamp|tier1/.test(f)).join(' ') || 'none';
  told(`why ${VIDEO.height} lines at ${rife.levels[LEVEL].name} take as long: ms per new frame. Features: ${features}`);

  // 1: the first frames find a GPU with a low clock
  await new Promise((done) => setTimeout(done, 1000));
  const long = await frames(rife, 3000);
  const steady = rate(long, 2000);
  told(`1 clock: after a rest of 1 s ${text(rate(long, 0, 200))} in the first 0.2 s, ${text(rate(long, 200, 450))} until 0.45 s, ${text(steady)} after 2 s`);
  await new Promise((done) => setTimeout(done, 1000));
  let id = 0;
  const speed = rife.speedTest(true);
  const tested = await speed.times(() => rife.interpolate({ id: id++, source: grey }, { id, source: grey }, 0.5, LEVEL), 250);
  told(
    `  the speed test after such a rest: mean ${text(mean(tested))}, P99 ${text(p99(tested))} of ${tested.length} frames${speed.settled ? '' : ', the times never stayed the same'}`,
  );
  rife.forget();
  const paused = await frames(rife, 1500, 1, 25);
  const gpu = long.filter(({ at }) => at >= 2000).map((f) => f.gpu);
  if (gpu[0]) {
    const rounded = gpu.every((ms) => Math.abs(ms * 10 - Math.round(ms * 10)) < 1e-6);
    told(
      `  timestamps: mean ${text(mean(gpu))}, P99 ${text(p99(gpu))}, ${rounded ? 'rounded to 0.1 ms' : 'exact'}; with 25 ms of rest after every frame ${text(mean(paused.map((f) => f.gpu)))}`,
    );
  }

  // 2: launches that do nothing, as many as a frame has; each waits for the one before
  const { launches, kernels } = await rife.each(LEVEL);
  const buffer = device.createBuffer({ size: 256, usage: GPUBufferUsage.STORAGE | GPUBufferUsage.COPY_SRC });
  const nothing = await pipeline(device, 'nothing', NOTHING, { layout: 'auto' });
  const group = device.createBindGroup({ layout: nothing.getBindGroupLayout(0), entries: [{ binding: 0, resource: { buffer } }] });
  const empty = async (passes: number, each: number) => {
    const all: number[] = [];
    for (let i = 0; i < 30; ++i) {
      const start = performance.now();
      const encoder = device.createCommandEncoder();
      for (let p = 0; p < passes; ++p) {
        const pass = encoder.beginComputePass();
        pass.setPipeline(nothing);
        pass.setBindGroup(0, group);
        for (let n = 0; n < each; ++n) pass.dispatchWorkgroups(1);
        pass.end();
      }
      device.queue.submit([encoder.finish()]);
      await device.queue.onSubmittedWorkDone();
      if (i > 9) all.push(performance.now() - start);
    }
    return mean(all);
  };
  const [none, one, many, more] = [await empty(1, 1), await empty(1, 10 * launches), await empty(10 * launches, 1), await empty(1, 100 * launches)];
  told(`2 launches: ${launches} empty ones ${text((more - one) / 90)} in one pass, ${text((many - none) / 10)} with a pass for each`);

  // 3: what the page and the browser take
  const host = device.createBuffer({ size: 256, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ });
  const reads: number[] = [];
  for (let i = 0; i < 30; ++i) {
    const start = performance.now();
    const encoder = device.createCommandEncoder();
    encoder.copyBufferToBuffer(buffer, 0, host, 0, 256);
    device.queue.submit([encoder.finish()]);
    await host.mapAsync(GPUMapMode.READ);
    host.unmap();
    reads.push(performance.now() - start);
  }
  const alone = await frames(rife, 1500, 1);
  const begin = performance.now();
  for (let i = 0; i < 100; ++i) rife.recordOnly(LEVEL);
  const recorded = (performance.now() - begin) / 100;
  told(
    `3 not the GPU: recording a frame ${text(recorded)}, an empty submit and its answer ${text(mean(reads))}; one frame at a time ${text(rate(alone, 500))}, ${AHEAD} on their way ${text(steady)}`,
  );

  // The kernels, each many times in a row
  const sum = kernels.reduce((ms, k) => ms + k.ms, 0);
  told(`  kernels, each many times in a row: together ${text(sum)}`);
  for (const { role, kernel, ms } of [...kernels].sort((x, y) => y.ms - x.ms).slice(0, 16)) told(`  ${text(ms)}  ${role} | ${kernel}`);
  device.destroy();

  // 4 and 5: the same frames on another device
  const other = async (what: string, change: (wanted: GPUDeviceDescriptor) => void) => {
    try {
      const rife = await opened(model, plan, change);
      told(`${what}: ${text(rate(await frames(rife, 2000), 1000))}`);
      rife.device.destroy();
    } catch (e) {
      told(`${what}: ${(e as Error).message}`);
    }
  };
  const without = (feature: string) => (wanted: GPUDeviceDescriptor) => {
    wanted.requiredFeatures = [...wanted.requiredFeatures!].filter((f) => f !== feature);
  };
  if (device.features.has('shader-f16')) await other('4 arithmetic with 32 bits', without('shader-f16'));
  if (device.features.has('texture-formats-tier1')) await other('  images of 32 bits', without('texture-formats-tier1'));
  await other('5 work-groups with 16 KB', (wanted) => (wanted.requiredLimits!.maxComputeWorkgroupStorageSize = 16384));
  await other('  the first again', () => {});
}
