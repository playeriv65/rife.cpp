// The plan of the network: src/engine/webgpu/plan.cpp in WebAssembly. It says what buffers, images and launches there are, and which of them a new frame takes.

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
  realtime: boolean; // for playback: without the levels that only files use
  networkHeight: number; // rife_options: the network sees at most so many lines; 0: as the levels say
  off: number; // rife_part of include/rife.h
  nvidia: boolean; // the kernels per pixel sum up in fp32, and tiles of outputs share a group
  busy: number; // groups of 64 lanes that keep the GPU busy
  groupMemory: number;
  chromaLocation: number; // rife_frame of include/rife.h
}
export interface Plane {
  width: number;
  height: number;
  at: number; // in the output buffer: first word, words per row
  words: number;
}
export interface Level {
  height: number; // of the network's picture
  width: number;
  block: number; // the last one that runs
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
  rife_web_prepare(level: number): number;
  rife_web_forget(): void;
  rife_web_interpolate(a: number, b: number, t: number, level: number, fullRange: number, steps: number): number;
  rife_web_take(id: number, level: number, fullRange: number, steps: number): number;
  rife_web_seen(id: number, cells: number): void;
  rife_web_change(a: number, b: number): number;
  rife_web_choose(ms: number, levels: number): void;
  rife_web_took(level: number, a: number, b: number, ms: number, now: number): void;
  rife_web_pick(most: number, best: number, now: number): number;
  rife_web_beside(method: number, x: number, y: number, width: number, height: number): void;
  rife_web_prepare_beside(method: number, x: number, y: number, width: number, height: number): number;
  rife_web_shared(t: number): number;
  rife_web_moved(a: number, b: number, pixels: number): number;
  rife_web_look(id: number, luma: number): void;
  rife_web_level(quality: number, levels: number): number;
  rife_web_rate(text: number, own: number, grid: number, rate: number): number;
  rife_web_file(fps: number, grid: number, tick: number, rate: number, slowdown: number): void;
  rife_web_file_expected(seconds: number): number;
  rife_web_file_add(time: number): void;
  rife_web_file_end(): void;
  rife_web_file_wants(n: number): number;
  rife_web_file_at(n: number): number;
  rife_web_file_shown(t: number, follows: number): number;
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
      settings.busy,
      settings.groupMemory,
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
    for (let i = 26; i < v.length; i += 3) levels.push({ height: v[i], width: v[i + 1], block: v[i + 2] });
    return { slots: [0, 1, 2].map((s) => [...v.slice(1 + 3 * s, 4 + 3 * s)]), output: v[10], motion: v[11], cells: v[12], cellBytes: v[13], planes, levels };
  }

  prepare(level: number): void {
    if (this.wasm.rife_web_prepare(level)) throw this.error();
  }

  forget(): void {
    this.wasm.rife_web_forget();
  }

  // The arguments of the launches are only there until the next call of the plan
  interpolate(a: number, b: number, t: number, level: number, fullRange: boolean): Step[] {
    return this.steps(this.wasm.rife_web_interpolate(a, b, t, level, Number(fullRange), this.cell));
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

  choose(ms: number[]): void {
    const at = this.copied(new Float64Array(ms));
    this.wasm.rife_web_choose(at, ms.length);
    this.wasm.rife_web_release(at);
  }
  took(level: number, a: number, b: number, ms: number, now: number): void {
    this.wasm.rife_web_took(level, a, b, ms, now);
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
