// What RIFE Kit asks of the engine in a browser (app/lib/src/web/engine.dart), beside the player: the actions `device.*` of docs/cli.md, and from tools.ts those `video.*`
import { describe as facts, rates as measured, type Facts, type Rates } from './device.js';
import { faster, half, type Forms, type Kept } from './choice.js';
import { play as start, type Player } from './player.js';
import { causeOf, open, PIPELINE } from './gpu.js';
import { needs, Rife, type Source } from './rife.js';
import { levels as levelsOf, renewed as renew, sizeOf, start as instance, type Found, type Timed } from './plan.js';
import { SpeedTest } from './speed.js';
import { load, type File } from './store.js';
import { interpolate as convert } from './tools.js';

export { has, load, remove } from './store.js';
export { Frames, probe, release, save } from './tools.js';

const plan = () => (compiled ??= WebAssembly.compileStreaming(fetch(new URL('plan.wasm', import.meta.url))));
let compiled: Promise<WebAssembly.Module> | undefined;

async function adapter(): Promise<GPUAdapter> {
  const found = await navigator.gpu?.requestAdapter({ powerPreference: 'high-performance' });
  if (!found) throw new DOMException('This browser has no WebGPU', 'NotSupportedError');
  return found;
}

// What RIFE Kit keeps, on the site or in the extension (app/lib/src/web/web_store.dart)
async function kept(): Promise<Kept> {
  const NAME = 'rife-kit';
  const { chrome } = globalThis as { chrome?: { storage?: { local: { get(name: string): Promise<Record<string, string>> } } } };
  return JSON.parse((chrome?.storage ? (await chrome.storage.local.get(NAME))[NAME] : localStorage.getItem(NAME)) ?? '{}');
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

export const rates = async (): Promise<Rates> => measured(await adapter(), new SpeedTest(await instance(await plan()), false));

export async function play(video: HTMLVideoElement, canvas: HTMLCanvasElement, model: File, less: number): Promise<Player> {
  await adapter(); // before the model is fetched
  return start({ video, canvas, less, model: await load(model), plan: await plan(), half: half(await kept()) });
}

export const interpolate = async (...[input, name, model, job, ...rest]: Parameters<typeof convert>): ReturnType<typeof convert> =>
  convert(input, name, model, { ...job, half: half(await kept()) }, ...rest);

// What `model.list` says of the levels of a model that is in the browser
export const levels = async (file: File): Promise<string> => levelsOf(await plan(), await load(file));

// `device.presets` with `known`
export const renewed = async (file: File, sizes: string): Promise<string> => JSON.stringify(await renew(await plan(), await load(file), JSON.parse(sizes)));

const LOOK = 250; // ms at a level at least, and three times as long near a limit
const TOO_LONG = 1000; // ms
const mean = (all: number[]) => all.reduce((x, y) => x + y, 0) / all.length;
let forms: Forms | undefined; // of the last whole test on this page

// One of the `sizes` of `device.presets`, as JSON, for one size of video: times levels with grey frames that lie on the GPU, only as many as it needs. hint: `place` of the size before, else -1.
// brief: a look at whether the GPU is as fast as in the last whole test, which has found out which form of the kernels is the faster one. settled: other programs did not disturb it. told: gets the fields of the progress as JSON: `kernels`, only without a hint, `timing`, and in `sizes` this size alone
export async function presets(
  file: File,
  { width, height, hint, brief }: { width: number; height: number; hint: number; brief: boolean },
  signal: AbortSignal,
  told: (json: string) => void,
): Promise<{ json: string; place: number; settled: boolean; forms?: string }> {
  const [options, own] = [{ model: await load(file), plan: await plan(), video: { width, height, rgb: false }, fullRange: true }, await adapter()];
  const first = hint < 0 && !brief; // of a whole test
  if (first) forms = undefined;
  let fp16 = first || (forms ? faster(forms) : half(await kept()));
  let device = await open(own, needs(own, fp16));
  let failures = 0;
  // After the GPU gave up: a new device, if that was the reason for `e`
  const reopen = async (e: unknown, doing: string) => {
    const cause = await causeOf(device, e);
    if (signal.aborted || (cause as Error).name !== 'device_failed' || ++failures > 3) throw cause;
    console.warn(`${height} lines, ${doing}: ${(cause as Error).message}`);
    await use(fp16);
  };
  const use = async (form: boolean) => {
    fp16 = form;
    device.destroy();
    const again = await adapter();
    device = await open(again, needs(again, fp16));
    rife = await Rife.open(device, options);
  };
  const grey: Source = () => {};
  let id = 0;
  const speed = new SpeedTest(await instance(options.plan), first, brief);
  const times = (level: number, span: number) =>
    speed.times(() => rife.interpolate({ id: id++, source: grey }, { id, source: grey }, 0.5, level), span, signal);
  // Both forms make frames at the first level, that with 16 bits last: mostly it is the one that stays
  const timeForms = async (): Promise<Forms> => {
    const ms = { fp16: 0, fp32: 0 };
    for (const form of ['fp32', 'fp16'] as const) {
      await use(form === 'fp16');
      await rife.prepare(0, (...count) => told(JSON.stringify({ kernels: { [rife.levels[0].name]: count } })));
      ms[form] = mean(await times(0, LOOK));
    }
    return ms;
  };
  let rife: Rife;
  try {
    rife = await Rife.open(device, options);
    if (first && own.features.has('shader-f16')) {
      forms = await timeForms().catch(async (e) => void (await reopen(e, 'the two forms of the kernels')));
      if (!faster(forms)) await use(false);
    }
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
    const items = new Map<number, Timed & { gpu_mean_ms: number }>();
    let last: (Timed & { gpu_mean_ms: number }) | undefined;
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
      const all = await times(level, (longer ? 3 : 1) * LOOK);
      all.sort((x, y) => x - y);
      const p99 = all[Math.ceil(0.99 * all.length) - 1];
      last = { level: rife.levels[level].name, gpu_mean_ms: mean(all), gpu_p99_ms: p99 };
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
    return { json: JSON.stringify(size(found)), place: found.place, settled: speed.settled, forms: forms && JSON.stringify(forms) };
  } catch (e) {
    throw signal.aborted ? e : await causeOf(device, e);
  } finally {
    device.destroy();
  }
}
