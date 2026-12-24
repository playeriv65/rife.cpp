// What RIFE Kit asks of the engine in a browser (app/lib/src/web/engine.dart), beside the player: the actions `device.*` of docs/cli.md, and from tools.ts those `video.*`
import { describe as facts, rates as measured, type Facts, type Rates } from './device.js';
import { play as start, type Player } from './player.js';
import { needs, Rife, type Source } from './rife.js';
import { load, type File } from './store.js';

export { has, load, remove } from './store.js';
export { Frames, interpolate, probe, release, save } from './tools.js';

const plan = () => (compiled ??= WebAssembly.compileStreaming(fetch(new URL('plan.wasm', import.meta.url))));
let compiled: Promise<WebAssembly.Module> | undefined;

async function adapter(): Promise<GPUAdapter> {
  const found = await navigator.gpu?.requestAdapter({ powerPreference: 'high-performance' });
  if (!found) throw new DOMException('This browser has no WebGPU', 'NotSupportedError');
  return found;
}

// `Chrome 159`
function browser(): string {
  const { userAgentData } = navigator as { userAgentData?: { brands: { brand: string; version: string }[] } };
  const known = userAgentData?.brands.filter(({ brand }) => !/not.?a.?brand/i.test(brand)) ?? [];
  const best = known.find(({ brand }) => brand !== 'Chromium') ?? known[0];
  if (best) return `${best.brand} ${best.version}`;
  const [, name, version] = /(Firefox|Version)\/(\d+)/.exec(navigator.userAgent) ?? [];
  return name ? `${name === 'Version' ? 'Safari' : name} ${version}` : '';
}

export async function describe(): Promise<Facts & { browser: string; missing?: string }> {
  const gpu = await adapter();
  const all = { ...facts(gpu), browser: browser() };
  try {
    needs(gpu);
    return all;
  } catch (e) {
    return { ...all, missing: (e as Error).message };
  }
}

export const rates = async (): Promise<Rates> => measured(await adapter());

export async function play(video: HTMLVideoElement, canvas: HTMLCanvasElement, model: File): Promise<Player> {
  await adapter(); // before the model is fetched
  return start({ video, canvas, model: await load(model), plan: await plan() });
}

const AHEAD = 6; // frames on their way: with few the GPU waits for the browser and lowers its clock

// Times every level for videos of a size, with grey frames that lie on the GPU: ms per new frame, the lowest level first. `seconds` for each
export async function benchmark(
  file: File,
  { width, height, seconds }: { width: number; height: number; seconds: number },
  progress: (share: number) => void,
  signal: AbortSignal,
): Promise<{ mean: number; p95: number }[]> {
  const device = await (await adapter()).requestDevice(needs(await adapter()));
  try {
    const rife = await Rife.open(device, { model: await load(file), plan: await plan(), video: { width, height, rgb: false }, fullRange: true });
    const grey: Source = () => {};
    const made = [];
    let id = 0;
    for (const level of rife.levels.keys()) {
      await rife.prepare(level);
      const begin = performance.now();
      const times: number[] = [];
      const waiting: Promise<unknown>[] = [];
      const one = async () => {
        const start = performance.now();
        const [a, b] = [id++, id].map((i) => ({ id: i, source: grey }));
        const ms = await rife.interpolate(a, b, 0.5, level);
        const now = performance.now();
        if (now - begin > 300 * seconds) times.push(ms || (now - start) / AHEAD); // the clock rises first
      };
      while (performance.now() - begin < 1000 * seconds || times.length < 8) {
        signal.throwIfAborted();
        waiting.push(one());
        if (waiting.length >= AHEAD) await waiting.shift();
      }
      await Promise.all(waiting);
      times.sort((x, y) => x - y);
      made.push({ mean: times.reduce((x, y) => x + y, 0) / times.length, p95: times[Math.floor(0.95 * times.length)] });
      progress((level + 1) / rife.levels.length);
    }
    return made;
  } finally {
    device.destroy();
  }
}
