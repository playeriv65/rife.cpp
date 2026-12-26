// What RIFE Kit asks of the engine in a browser (app/lib/src/web/engine.dart), beside the player: the actions `device.*` of docs/cli.md, and from tools.ts those `video.*`
import { describe as facts, rates as measured, type Facts, type Rates } from './device.js';
import { play as start, type Player } from './player.js';
import { causeOf, open, PIPELINE } from './gpu.js';
import { needs, Rife, type Source } from './rife.js';
import { levels as levelsOf, renewed as renew, sizeOf, type Found, type Timed } from './plan.js';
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

export async function play(video: HTMLVideoElement, canvas: HTMLCanvasElement, model: File, less: number): Promise<Player> {
  await adapter(); // before the model is fetched
  return start({ video, canvas, less, model: await load(model), plan: await plan() });
}

// What `model.list` says of the levels of a model that is in the browser
export const levels = async (file: File): Promise<string> => levelsOf(await plan(), await load(file));

// `device.presets` with `known`
export const renewed = async (file: File, sizes: string): Promise<string> => JSON.stringify(await renew(await plan(), await load(file), JSON.parse(sizes)));

const RISES = 200; // ms at the start of a level, in which the clock rises
const LOOK = 250; // ms
const TOO_LONG = 1000; // ms
const AHEAD = 6; // frames on their way: with few the GPU waits for the browser and lowers its clock

// One of the `sizes` of `device.presets`, as JSON, for one size of video: times levels with grey frames that lie on the GPU, only as many as it needs. hint: `place` of the size before, else -1.
// told: gets the fields of the progress as JSON: `kernels`, only without a hint, `timing`, and in `sizes` this size alone
export async function presets(
  file: File,
  { width, height, hint }: { width: number; height: number; hint: number },
  signal: AbortSignal,
  told: (json: string) => void,
): Promise<{ json: string; place: number }> {
  const [options, own] = [{ model: await load(file), plan: await plan(), video: { width, height, rgb: false }, fullRange: true }, await adapter()];
  let device = await open(own, needs(own));
  let failures = 0;
  // After the GPU gave up: a new device, if that was the reason for `e`
  const reopen = async (e: unknown, doing: string) => {
    const cause = await causeOf(device, e);
    if (signal.aborted || (cause as Error).name !== 'device_failed' || ++failures > 3) throw cause;
    console.warn(`${height} lines, ${doing}: ${(cause as Error).message}`);
    device.destroy();
    const again = await adapter();
    device = await open(again, needs(again));
    rife = await Rife.open(device, options);
  };
  let rife: Rife;
  try {
    rife = await Rife.open(device, options);
    if (hint < 0) {
      const counts: Record<string, [number, number]> = {};
      const levels = new Set(['smooth', 'balanced', 'quality'].map((preset) => rife.find(preset).level));
      const compiled = (level: number, count: [number, number]) => {
        counts[rife.levels[level].name] = count;
        told(JSON.stringify({ kernels: counts }));
      };
      // One that this browser cannot compile fails again when its turn has come. Without room for all of them they are compiled when they are timed
      await Promise.all([...levels].map((level) => rife.prepare(level, (...count) => compiled(level, count)))).catch(
        async (e) => void (e.name === PIPELINE || (await reopen(e, 'kernels'))),
      );
    }
    const grey: Source = () => {};
    const items = new Map<number, Timed & { gpu_mean_ms: number }>();
    let last: (Timed & { gpu_mean_ms: number }) | undefined;
    let id = 0;
    let refused: unknown; // a level that this browser cannot compile: the others are for it to use
    const time = async (level: number, longer: boolean): Promise<number> => {
      try {
        return await timed(level, longer);
      } catch (e) {
        last = undefined;
        const cause = await causeOf(device, e);
        if ((cause as Error).name === PIPELINE) refused = cause;
        else await reopen(e, `level ${rife.levels[level].name}`);
        return TOO_LONG; // so the search goes on with faster ones
      }
    };
    const timed = async (level: number, longer: boolean) => {
      told(JSON.stringify({ timing: { lines: height, level: rife.levels[level].name } }));
      await rife.prepare(level);
      const begin = performance.now();
      const times: number[] = [];
      const waiting: Promise<unknown>[] = [];
      const one = async () => {
        const start = performance.now();
        const [a, b] = [id++, id].map((i) => ({ id: i, source: grey }));
        const ms = await rife.interpolate(a, b, 0.5, level);
        const now = performance.now();
        if (now - begin > RISES) times.push(ms || (now - start) / AHEAD);
      };
      while (performance.now() - begin < RISES + (longer ? 3 : 1) * LOOK || times.length < 8) {
        signal.throwIfAborted();
        waiting.push(one());
        if (waiting.length >= AHEAD) await waiting.shift();
      }
      await Promise.all(waiting);
      times.sort((x, y) => x - y);
      const p99 = times[Math.ceil(0.99 * times.length) - 1];
      last = { level: rife.levels[level].name, gpu_mean_ms: times.reduce((x, y) => x + y, 0) / times.length, gpu_p99_ms: p99 };
      return p99;
    };
    const names = rife.levels.map((level) => level.name);
    const size = (found: Found) => sizeOf(height, [...items.values()], names, found);
    const searches = rife; // its plan remembers, also when its device is gone
    const found = await searches.search(hint, time, (known, level, counts) => {
      if (counts && last) items.set(level, last);
      told(JSON.stringify({ sizes: [size(known)] }));
    });
    if (!items.size && refused) throw refused;
    return { json: JSON.stringify(size(found)), place: found.place };
  } catch (e) {
    throw signal.aborted ? e : await causeOf(device, e);
  } finally {
    device.destroy();
  }
}
