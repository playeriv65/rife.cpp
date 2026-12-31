// The plan of the network: src/engine/webgpu/plan.cpp in WebAssembly. It says what buffers, images and launches there are, and which of them a new frame takes.

import { SpeedTest } from './speed.js';

export interface Host {
  buffer(id: number, bytes: number): void;
  image(id: number, width: number, height: number, format: number, memory: number, at: number): void; // plan.cpp
  write(buffer: number, data: Uint8Array): void;
  launch(id: number, kernel: string, constants: number[], binds: Binding[], role: string): void;
}
export interface Binding {
  kind: number; // VkDescriptorType
  id: number;
  at: number;
}
export interface Video {
  width: number;
  height: number;
  rgb: boolean; // the planes are R, G, B; else Y and, with half the width and height, U and V
  bits?: number; // 8 if not said; more: samples of 16 bits, of which the lowest ones count
}
export interface Settings {
  realtime: boolean; // for playback
  networkHeight: number; // rife_options: the network sees at most so many lines; 0: as the levels say
  off: number; // rife_part of include/rife.h
  nvidia: boolean; // the kernels per pixel sum up in fp32, and tiles of outputs share a group
  fp16: boolean; // 16-bit arithmetic
  busy: number; // groups of 64 lanes that keep the GPU busy
  groupMemory: number;
  sharedInBuffer: boolean; // sharing.ts
  mapsInImages: boolean; // the large maps of the encoder and the last block, and their filters in uniform buffers (planes.slang)
  chromaLocation: number; // rife_frame of include/rife.h
}
export interface Plane {
  width: number;
  height: number;
  at: number; // in the output buffer: first word, words per row
  words: number;
}
export interface Level {
  name: string; // 720-5, as rife_level_name of include/rife.h
  automatic: boolean; // worth its time: `pick` may choose it
  height: number; // of the network's picture
  width: number;
  blocks: number; // how many run
}
export interface Wish {
  level: number;
  stays: boolean; // also when the GPU is too slow for it
}
export interface Found {
  presets: { fps: number; smooth?: number; balanced?: number; quality?: number; keepsUp: boolean }[]; // levels; none as long as another one can take its place
  place: number; // a hint for the search with another size of video
}
export interface Layout {
  slots: number[][]; // images of the planes of every frame that is kept
  output: number;
  motion: number;
  cells: number;
  cellBytes: number;
  planes: Plane[];
  levels: Level[];
}
export interface Area {
  x: number;
  y: number;
  width: number;
  height: number;
}
export type Change = 'follows' | 'cut' | 'same'; // from a frame to the next one: by motion, another scene, the same picture again
export type Step = { slot: number; which: number } | { launch: number; args: Uint8Array; groups: [number, number, number] };

export interface Exports {
  memory: WebAssembly.Memory;
  _initialize?(): void;
  rife_web_memory(bytes: number): number;
  rife_web_release(at: number): void;
  rife_web_error(): number;
  rife_web_open(model: number, bytes: number, settings: number): number;
  rife_web_layout(): number;
  rife_web_list(list: number): number;
  rife_web_sees_rgb(): number;
  rife_web_prepare(level: number): number;
  rife_web_forget(): void;
  rife_web_interpolate(a: number, b: number, t: number, level: number, outputs: number, fullRange: number, steps: number): number;
  rife_web_ahead(a: number, b: number, level: number, fullRange: number, steps: number): number;
  rife_web_begun(): number;
  rife_web_take(id: number, level: number, fullRange: number, steps: number): number;
  rife_web_seen(id: number, cells: number): void;
  rife_web_change(a: number, b: number): number;
  rife_web_choose(ms: number, used: number, now: number): void;
  rife_web_level_name(level: number): number;
  rife_web_find_level(name: number, stays: number): number;
  rife_web_automatic(level: number): number;
  rife_web_levels(model: number, bytes: number): number;
  rife_web_search(hint: number): void;
  rife_web_search_in(model: number, bytes: number, lines: number): number;
  rife_web_search_next(): number;
  rife_web_search_took(level: number, ms: number): number;
  rife_web_search_close(ms: number): number;
  rife_web_search_settled(preset: number, fps: number): number;
  rife_web_search_found(preset: number, fps: number): number;
  rife_web_search_keeps_up(fps: number): number;
  rife_web_search_place(): number;
  rife_web_warm_up(first: number, tick: number, brief: number): void;
  rife_web_warm_up_begin(now: number, span: number): void;
  rife_web_warm_up_add(ms: number, now: number): number;
  rife_web_warm_up_settled(): number;
  rife_web_took(level: number, a: number, b: number, ms: number, now: number): void;
  rife_web_turn(late: number, now: number): void;
  rife_web_pick(most: number, best: number, now: number): number;
  rife_web_beside(method: number, x: number, y: number, width: number, height: number): void;
  rife_web_prepare_beside(method: number, x: number, y: number, width: number, height: number): number;
  rife_web_shared(t: number): number;
  rife_web_moved(a: number, b: number, pixels: number): number;
  rife_web_look(id: number, luma: number): void;
  rife_web_rate(text: number, own: number, grid: number, rate: number): number;
  rife_web_file(fps: number, grid: number, tick: number, rate: number, slowdown: number): void;
  rife_web_file_expected(seconds: number): number;
  rife_web_file_add(time: number): void;
  rife_web_file_end(): void;
  rife_web_file_wants(n: number): number;
  rife_web_file_at(n: number): number;
  rife_web_file_shown(t: number): number;
  rife_web_file_beside(n: number): number;
}

// An instance of plan.wasm; without a host it makes no network
export async function start(module: WebAssembly.Module, host?: Host): Promise<Exports> {
  let wasm: Exports;
  const ints = (at: number, n: number) => new Uint32Array(wasm.memory.buffer, at, n);
  const calls: WebAssembly.ModuleImports = {
    buffer: (id: number, bytes: number) => host!.buffer(id, bytes),
    image: (...all: [number, number, number, number, number, number]) => host!.image(...all),
    write: (id: number, at: number, bytes: number) => host!.write(id, new Uint8Array(wasm.memory.buffer, at, bytes)),
    launch: (id: number, kernel: number, constants: number, constantCount: number, binds: number, bindCount: number, role: number) => {
      const list: Binding[] = [];
      const b = ints(binds, 3 * bindCount);
      for (let i = 0; i < b.length; i += 3) list.push({ kind: b[i], id: b[i + 1], at: b[i + 2] });
      const numbers = [...new Int32Array(wasm.memory.buffer, constants, constantCount)];
      host!.launch(id, text(wasm.memory, kernel), numbers, list, text(wasm.memory, role));
    },
  };
  // What the C library would ask an operating system for: nothing that is needed here
  const imports: WebAssembly.Imports = { host: calls };
  for (const i of WebAssembly.Module.imports(module)) if (i.module !== 'host') (imports[i.module] ??= {})[i.name] = () => 52;
  wasm = (await WebAssembly.instantiate(module, imports)).exports as unknown as Exports;
  wasm._initialize?.();
  return wasm;
}

// What `model.list` says of the levels of a model, as JSON
export async function levels(module: WebAssembly.Module, model: ArrayBuffer): Promise<string> {
  const wasm = await start(module);
  const at = wasm.rife_web_memory(model.byteLength);
  new Uint8Array(wasm.memory.buffer, at, model.byteLength).set(new Uint8Array(model));
  const said = wasm.rife_web_levels(at, model.byteLength);
  if (!said) throw new DOMException(text(wasm.memory, wasm.rife_web_error()), 'DataError');
  return text(wasm.memory, said);
}

// What the search that is open knows. over: nothing else will be timed, so every preset is what it is by now
const foundIn = (wasm: Exports, over: boolean): Found => ({
  presets: [60, 120].map((fps) => {
    const [smooth, balanced, quality] = [0, 1, 2].map((p) => (over || wasm.rife_web_search_settled(p, fps) ? wasm.rife_web_search_found(p, fps) : undefined));
    return { fps, smooth, balanced, quality, keepsUp: !!wasm.rife_web_search_keeps_up(fps) };
  }),
  place: wasm.rife_web_search_place(),
});

// An item of `sizes` of `device.presets` (docs/cli.md)
export interface Timed {
  level: string;
  gpu_p99_ms: number;
}
export interface Size<Item extends Timed = Timed> {
  lines: number;
  items: Item[];
  presets: { fps: number; smooth?: string; balanced?: string; quality?: string; keeps_up: boolean }[];
}
export const sizeOf = <Item extends Timed>(lines: number, items: Item[], names: string[], { presets }: Found): Size<Item> => {
  const name = (level?: number) => (level === undefined ? undefined : names[level]);
  return {
    lines,
    items,
    presets: presets.map((p) => ({ fps: p.fps, smooth: name(p.smooth), balanced: name(p.balanced), quality: name(p.quality), keeps_up: p.keepsUp })),
  };
};

// The presets by times of before: the rule may have changed since
export async function renewed(module: WebAssembly.Module, model: ArrayBuffer, sizes: Size[]): Promise<Size[]> {
  const known: { lines: number; all: string[]; automatic: string[] }[] = JSON.parse(await levels(module, model));
  const wasm = await start(module);
  const at = wasm.rife_web_memory(model.byteLength);
  new Uint8Array(wasm.memory.buffer, at, model.byteLength).set(new Uint8Array(model));
  return sizes.map(({ lines, items: timed }) => {
    const items = timed.map((item) => ({ ...item, level: item.level.replace(/^full-/, `${lines}-`) }));
    const { all, automatic } = known.find((size) => size.lines === lines)!;
    if (wasm.rife_web_search_in(at, model.byteLength, lines)) throw new DOMException(text(wasm.memory, wasm.rife_web_error()), 'DataError');
    for (const { level, gpu_p99_ms } of items) if (automatic.includes(level)) wasm.rife_web_search_took(all.indexOf(level), gpu_p99_ms);
    return sizeOf(lines, items, all, foundIn(wasm, true));
  });
}

export class Plan {
  private constructor(
    private readonly wasm: Exports,
    private readonly cell: number,
  ) {}

  static async open(module: WebAssembly.Module, model: ArrayBuffer, video: Video, settings: Settings, host: Host): Promise<Plan> {
    const wasm = await start(module, host);
    const ints = (at: number, n: number) => new Uint32Array(wasm.memory.buffer, at, n);
    const plan = new Plan(wasm, wasm.rife_web_memory(4));
    const at = wasm.rife_web_memory(model.byteLength);
    new Uint8Array(wasm.memory.buffer, at, model.byteLength).set(new Uint8Array(model));
    const sub = video.rgb ? 0 : 1;
    const values = [
      video.width,
      video.height,
      video.bits ?? 8,
      sub,
      sub,
      Number(video.rgb),
      0,
      0,
      0,
      Number(settings.realtime),
      settings.networkHeight,
      settings.off,
      Number(settings.nvidia),
      Number(settings.fp16),
      settings.busy,
      settings.groupMemory,
      Number(settings.sharedInBuffer),
      Number(settings.mapsInImages),
      settings.chromaLocation,
    ];
    const list = wasm.rife_web_memory(4 * values.length);
    ints(list, values.length).set(values);
    const failed = wasm.rife_web_open(at, model.byteLength, list);
    wasm.rife_web_release(at);
    wasm.rife_web_release(list);
    if (failed) throw plan.error();
    return plan;
  }

  layout(): Layout {
    const from = this.wasm.rife_web_list(this.wasm.rife_web_layout());
    const v = new Uint32Array(this.wasm.memory.buffer, from, 26 + 3 * new Uint32Array(this.wasm.memory.buffer, from, 1)[0]);
    const planes = [0, 1, 2].map((i) => ({ width: v[14 + 4 * i], height: v[15 + 4 * i], at: v[16 + 4 * i], words: v[17 + 4 * i] }));
    const levels: Level[] = [];
    for (let i = 26; i < v.length; i += 3) {
      const n = levels.length;
      const name = text(this.wasm.memory, this.wasm.rife_web_level_name(n));
      levels.push({ name, automatic: !!this.wasm.rife_web_automatic(n), height: v[i], width: v[i + 1], blocks: v[i + 2] + 1 });
    }
    return { slots: [0, 1, 2].map((s) => [...v.slice(1 + 3 * s, 4 + 3 * s)]), output: v[10], motion: v[11], cells: v[12], cellBytes: v[13], planes, levels };
  }

  // Whether the network sees colours: then it needs the kernels of rgb.js
  get seesRgb(): boolean {
    return !!this.wasm.rife_web_sees_rgb();
  }

  prepare(level: number): void {
    if (this.wasm.rife_web_prepare(level)) throw this.error();
  }

  forget(): void {
    this.wasm.rife_web_forget();
  }

  // The arguments of the launches are only there until the next call of the plan
  interpolate(a: number, b: number, t: number, level: number, outputs: number, fullRange: boolean): Step[] {
    return this.steps(this.wasm.rife_web_interpolate(a, b, t, level, outputs, Number(fullRange), this.cell));
  }
  ahead(a: number, b: number, level: number, fullRange: boolean): Step[] {
    return this.steps(this.wasm.rife_web_ahead(a, b, level, Number(fullRange), this.cell));
  }
  get begun(): boolean {
    return !!this.wasm.rife_web_begun();
  }
  take(id: number, level: number, fullRange: boolean): Step[] {
    return this.steps(this.wasm.rife_web_take(id, level, Number(fullRange), this.cell));
  }

  seen(id: number, cells: Float32Array): void {
    const at = this.copied(cells);
    this.wasm.rife_web_seen(id, at);
    this.wasm.rife_web_release(at);
  }
  // Instead of `take`, for `change`: the first plane of a frame, in rows without gaps
  look(id: number, luma: Uint8Array): void {
    const at = this.copied(luma);
    this.wasm.rife_web_look(id, at);
    this.wasm.rife_web_release(at);
  }
  change(a: number, b: number): Change {
    const kind = this.wasm.rife_web_change(a, b);
    if (kind < 0) throw this.error();
    return (['follows', 'cut', 'same'] as const)[kind];
  }

  // The level that a person or a program asks for: a preset, `720-5`, or `max-720-5` (rife_find_level of include/rife.h)
  find(name: string): Wish {
    const at = this.copied(new TextEncoder().encode(`${name}\0`));
    const level = this.wasm.rife_web_find_level(at, this.cell);
    const stays = !!new Uint32Array(this.wasm.memory.buffer, this.cell, 1)[0];
    this.wasm.rife_web_release(at);
    if (level < 0) throw this.error();
    return { level, stays };
  }
  // Times levels until it is known what the presets are here (PresetSearch of src/core/levels.h). Without a hint the fastest level too, because people want to know
  // how fast it is; it is the last one, as the first times have the start of the page in them, and by this one it would look as if nothing keeps up.
  // time: ms of a new frame, for a short or a longer look. told: gets what is known after every level, and whether the last time of this one counts
  async search(
    hint: number,
    time: (level: number, longer: boolean) => Promise<number>,
    told?: (found: Found, level: number, counts: boolean) => void,
  ): Promise<Found> {
    const { wasm } = this;
    const timed = new Set<number>();
    const look = async (level: number) => {
      const ms = await time(level, false);
      const counts = !!wasm.rife_web_search_took(level, wasm.rife_web_search_close(ms) ? await time(level, true) : ms);
      timed.add(level);
      told?.(foundIn(wasm, false), level, counts);
    };
    const all = async () => {
      for (let level = wasm.rife_web_search_next(); level >= 0; level = wasm.rife_web_search_next()) await look(level);
    };
    wasm.rife_web_search(hint);
    await all();
    const fastest = this.find('smooth').level;
    if (hint < 0 && !timed.has(fastest)) {
      await look(fastest);
      await all();
    }
    return foundIn(wasm, true);
  }
  speedTest(first: boolean, brief = false): SpeedTest {
    return new SpeedTest(this.wasm, first, brief);
  }
  // The presets by times of before, by the number of a level: the rule may have changed since
  presetsBy(times: Map<number, number>): Found {
    this.wasm.rife_web_search(-1);
    for (const [level, ms] of times) this.wasm.rife_web_search_took(level, ms);
    return foundIn(this.wasm, true);
  }

  // 0 for levels that are not ready. used: the level to begin with, -1: any
  choose(ms: number[], used: number, now: number): void {
    const at = this.copied(new Float64Array(ms));
    this.wasm.rife_web_choose(at, used, now);
    this.wasm.rife_web_release(at);
  }
  took(level: number, a: number, b: number, ms: number, now: number): void {
    this.wasm.rife_web_took(level, a, b, ms, now);
  }
  turn(late: boolean, now: number): void {
    this.wasm.rife_web_turn(Number(late), now);
  }
  pick(most: number, best: number, now: number): number {
    return this.wasm.rife_web_pick(most, best, now);
  }

  // method: rife_method of include/rife.h, 0: none
  beside(method: number, { x, y, width, height }: Area): void {
    this.wasm.rife_web_beside(method, x, y, width, height);
  }
  prepareBeside(method: number, { x, y, width, height }: Area): void {
    if (this.wasm.rife_web_prepare_beside(method, x, y, width, height)) throw this.error();
  }

  // Whether the output that was planned last, of the time t, shares a run in a file; it is made again when `moved` finds the motion fast
  shared(t: number): boolean {
    return this.wasm.rife_web_shared(t) !== 0;
  }
  moved(a: number, b: number, pixels: number): boolean {
    return this.wasm.rife_web_moved(a, b, pixels) !== 0;
  }

  private copied(data: Float32Array | Float64Array | Uint8Array): number {
    const at = this.wasm.rife_web_memory(data.byteLength);
    new Uint8Array(this.wasm.memory.buffer, at, data.byteLength).set(new Uint8Array(data.buffer, data.byteOffset, data.byteLength));
    return at;
  }

  private steps(n: number): Step[] {
    if (n < 0) throw this.error();
    const memory = this.wasm.memory.buffer;
    const v = new Uint32Array(memory, new Uint32Array(memory, this.cell, 1)[0], 6 * n);
    const steps: Step[] = [];
    for (let i = 0; i < v.length; i += 6)
      steps.push(
        v[i] ? { launch: v[i], args: new Uint8Array(memory, v[i + 1], v[i + 2]), groups: [v[i + 3], v[i + 4], v[i + 5]] } : { which: v[i + 1], slot: v[i + 2] },
      );
    return steps;
  }

  private error(): Error {
    return new Error(text(this.wasm.memory, this.wasm.rife_web_error()));
  }
}

export function text(memory: WebAssembly.Memory, at: number): string {
  const bytes = new Uint8Array(memory.buffer, at);
  return new TextDecoder().decode(bytes.slice(0, bytes.indexOf(0)));
}
