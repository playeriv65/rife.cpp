// The package for npm (npm/README.md). What is exported here is all that other programs may use. Comments with two stars get into its declarations
import { Interpolator as Network, type InterpolatorOptions } from './between.js';
import { describe, type Facts } from './facts.js';
import { play as start } from './player.js';
import { needs as wanted } from './rife.js';

export type { FilmTimes, InterpolatorOptions, Picture, Target } from './between.js';
export type { Facts } from './facts.js';
export { load, remove, type File as ModelFile } from './store.js';

let compiled: Promise<WebAssembly.Module> | undefined;
async function compile(): Promise<WebAssembly.Module> {
  const answer = await fetch(new URL('./plan.wasm', import.meta.url));
  if (!answer.ok) throw new DOMException(`${answer.url}: ${answer.status}`, 'NetworkError');
  return WebAssembly.compile(await answer.arrayBuffer()); // not every server says what type it is
}
const plan = () =>
  (compiled ??= compile().catch((e) => {
    compiled = undefined;
    throw e;
  }));

export interface Support {
  ok: boolean;
  /** why not */
  missing?: string;
  /** what the GPU is, as far as the browser tells; none without WebGPU */
  gpu?: Facts;
}
/** Whether the network runs in this browser, on this GPU. It says nothing of the speed */
export async function supported(): Promise<Support> {
  const adapter = await navigator.gpu?.requestAdapter({ powerPreference: 'high-performance' });
  if (!adapter) return { ok: false, missing: 'This browser has no WebGPU' };
  const gpu = describe(adapter);
  try {
    needs(adapter);
    return { ok: true, gpu };
  } catch (e) {
    return { ok: false, missing: (e as Error).message, gpu };
  }
}
/** What a device of your own has to be asked for: `adapter.requestDevice(needs(adapter))`. Throws if the adapter does not have it */
export const needs = (adapter: GPUAdapter): GPUDeviceDescriptor => wanted(adapter);

/** The network for pictures of one size */
export type Interpolator = Network;
export const Interpolator = {
  /** Compiles the network, which takes some seconds the first time */
  open: async (options: InterpolatorOptions): Promise<Interpolator> => Network.open({ ...options, plan: await plan() }),
};

export interface PlayOptions {
  video: HTMLVideoElement;
  /** lies over the video; one that nothing was drawn on, and a new one for every call */
  canvas: HTMLCanvasElement;
  /** a file rife-*.gguf, see `load` */
  model: ArrayBuffer;
  /** `smooth`, `balanced` or `quality`, or a level by its name: `max-720-5` is the best one that is used, `720-5` is always used. If not said, the best one that the GPU can do in time */
  level?: string;
  /** kernels that are compiled, until the first new frame can be made */
  progress?: (done: number, needed: number) => void;
}
export interface PlaybackStatus {
  /** the canvas is seen, not the element */
  visible: boolean;
  /** frames per second of the video; 0 while unknown */
  source: number;
  /** pictures per second that are to come; 0 while no new frames are made */
  rate: number;
  /** pictures per second that came in time */
  served: number;
  level: string;
  /** of the GPU per new frame */
  ms: number;
  /** the video has so many frames that new ones would not be seen */
  enough: boolean;
}
export interface Playback {
  status(): PlaybackStatus;
  /** false shows the video as it is, and everything stays ready */
  set on(on: boolean);
  /** as `level` of the options */
  set wanted(level: string);
  /** the GPU has given up; the video goes on without new frames */
  onerror: (e: unknown) => void;
  readonly stopped: boolean;
  stop(): void;
}
/** New frames between those of a video, on a canvas over it, for as long as its source keeps its size */
export async function play({ video, canvas, model, level, progress }: PlayOptions): Promise<Playback> {
  if (!video.videoWidth)
    await new Promise<void>((done, failed) => {
      video.addEventListener('loadedmetadata', () => done(), { once: true });
      video.addEventListener('error', () => failed(video.error), { once: true });
    });
  const player = await start({ video, canvas, model, plan: await plan(), told: progress, apart: true });
  if (level) player.wanted = level;
  return player;
}
