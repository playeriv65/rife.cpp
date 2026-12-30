// The actions of the program `rife` in a browser: `device.*` of docs/cli.md, and from tools.ts those `video.*`. An entry of the package for npm (npm/README.md), which RIFE Kit works with
import { rates as measured, type Rates } from './device.js';
import { describe as facts, type Facts } from './facts.js';
import { play as start, type Player } from './player.js';
import { causeOf, open, PIPELINE } from './gpu.js';
import { hdrOf } from './hdr.js';
import { needs, Rife, type Source } from './rife.js';
import { levels as levelsOf, renewed as renew, sizeOf, start as instance, type Found, type Timed } from './plan.js';
import { know, sharing, type Sharing } from './sharing.js';
import { SpeedTest } from './speed.js';
import { load, type File } from './store.js';

export { has, load, remove } from './store.js';
export { compare, compared, Frames, growing, interpolate, probe, release, save } from './tools.js';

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

// Where a group shares its sums (sharing.ts), for the next visit: by version, browser and GPU
const SHARING = 'rife-kit.sharing';
const placeOf = ({ info }: GPUAdapter) => {
  const { chrome } = globalThis as { chrome?: { runtime?: { getManifest?(): { version: string } } } }; // the page of the extension; that of the site has another address with every version
  return [chrome?.runtime?.getManifest?.().version, import.meta.url, navigator.userAgent, info.vendor, info.architecture, info.description].join(' ');
};
const remembered = (gpu: GPUAdapter): Sharing | undefined => JSON.parse(localStorage.getItem(SHARING) ?? '{}')[placeOf(gpu)];
const remember = (gpu: GPUAdapter, found: Sharing) => localStorage.setItem(SHARING, JSON.stringify({ [placeOf(gpu)]: found }));

export async function describe(): Promise<Facts & Partial<Sharing> & { browser: string; missing?: string }> {
  const gpu = await adapter();
  const all = { ...facts(gpu), browser: browser() };
  try {
    const descriptor = needs(gpu);
    const before = remembered(gpu);
    if (before) {
      know(before);
      return { ...all, ...before };
    }
    const device = await open(gpu, descriptor);
    try {
      const found = await sharing(device);
      remember(gpu, found);
      return { ...all, ...found };
    } finally {
      device.destroy();
    }
  } catch (e) {
    return { ...all, missing: (e as Error).message };
  }
}

export const rates = async (): Promise<Rates> => measured(await adapter(), new SpeedTest(await instance(await plan()), false));

// What a film is in that a video shows, if it can be shown so here: '' is SDR, or as SDR
export const hdr = async (video: HTMLVideoElement): Promise<string> => (await hdrOf(video))?.transfer ?? '';

export async function play(video: HTMLVideoElement, canvas: HTMLCanvasElement, model: File, less: number): Promise<Player> {
  await adapter(); // before the model is fetched
  return start({ video, canvas, less, model: await load(model), plan: await plan() });
}

// What `model.list` says of the levels of a model that is in the browser
export const levels = async (file: File): Promise<string> => levelsOf(await plan(), await load(file));

// `device.presets` with `known`
export const renewed = async (file: File, sizes: string): Promise<string> => JSON.stringify(await renew(await plan(), await load(file), JSON.parse(sizes)));

const LOOK = 250; // ms at a level at least, and three times as long near a limit
const TOO_LONG = 1000; // ms

// One of the `sizes` of `device.presets`, as JSON, for one size of video: times levels with grey frames that lie on the GPU, only as many as it needs. hint: `place` of the size before, else -1.
// brief: a look at whether the GPU is as fast as in the last whole test. settled: other programs did not disturb it. told: gets the fields of the progress as JSON: `kernels`, only without a hint, `timing`, and in `sizes` this size alone
export async function presets(
  file: File,
  { width, height, hint, brief }: { width: number; height: number; hint: number; brief: boolean },
  signal: AbortSignal,
  told: (json: string) => void,
): Promise<{ json: string; place: number; settled: boolean }> {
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
    const whole = hint < 0 && !brief;
    if (whole) know();
    rife = await Rife.open(device, options);
    if (whole) remember(own, await sharing(device));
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
    const speed = new SpeedTest(await instance(options.plan), whole, brief);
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
      const work = () => rife.interpolate({ id: id++, source: grey }, { id, source: grey }, 0.5, level);
      const times = await speed.times(work, (longer ? 3 : 1) * LOOK, signal);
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
    return { json: JSON.stringify(size(found)), place: found.place, settled: speed.settled };
  } catch (e) {
    throw signal.aborted ? e : await causeOf(device, e);
  } finally {
    device.destroy();
  }
}
