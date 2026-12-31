// RIFE frame interpolation on WebGPU. One object is the network on one device for one size of video.
import { holds, pipeline } from './gpu.js';
import { kernels, type Kernels } from './kernels.js';
import {
  Plan,
  sizeOf,
  type Area,
  type Binding,
  type Change,
  type Found,
  type Layout,
  type Level,
  type Settings,
  type Size,
  type Step,
  type Timed,
  type Video,
  type Wish,
} from './plan.js';

import { sharing } from './sharing.js';
import type { SpeedTest } from './speed.js';
import { wait } from './wait.js';

export type { Area, Change, Found, Level, Plane, Video, Wish } from './plan.js';

// How a frame gets into the planes of the network, textures of the format r8unorm, or r16float with the codes of more bits: commands for `encoder`, or writes to the queue
export type Source = (encoder: GPUCommandEncoder, planes: GPUTexture[]) => void;
export interface Frame {
  id: number; // the same number means the same picture: it is read and encoded once, and kept for the next calls. Below 2^32
  source: Source;
}
export interface Options {
  model: ArrayBuffer; // a file rife-*.gguf
  plan: WebAssembly.Module; // dist/plan.wasm
  video: Video;
  realtime?: boolean;
  networkHeight?: number;
  off?: number;
  busy?: number;
  sharedInBuffer?: boolean; // where the lanes of a group share their sums; what is faster if not said
  // large maps as images; if not said, what is faster, measured once per page. The two round differently, by at most 2 of 255: say it for the same bytes at every visit
  mapsInImages?: boolean;
  calm?: boolean; // compiles one kernel after the other, which leaves the GPU to a video that plays
  fullRange?: boolean; // of the planes: black is 0 and white 255, not 16 and 235
  chromaLocation?: number; // where the samples of U and V lie, rife_frame of include/rife.h; 1 if not said, the middle of 2 x 2 pixels
}

const PARTS = 3; // of a run that is begun early
// Of about the same work, as far as the number of groups tells it
export function parts(steps: Step[], count: number): Step[][] {
  const work = steps.map((s) => ('slot' in s ? 0 : s.groups[0] * s.groups[1] * s.groups[2]));
  const all = work.reduce((x, y) => x + y, 0);
  const made: Step[][] = Array.from({ length: count }, () => []);
  let done = 0;
  steps.forEach((s, i) => {
    made[Math.min(count - 1, Math.floor((count * (done + work[i] / 2)) / all))].push(s);
    done += work[i];
  });
  return made.filter((part) => part.length);
}

const enum Kind {
  // VkDescriptorType
  Sampled = 1,
  StorageImage = 3,
}
const FORMATS: Record<number, GPUTextureFormat> = { 9: 'r8unorm', 70: 'r16float', 76: 'r16float', 83: 'rg16float', 97: 'rgba16float', 107: 'rgba32uint' }; // of VkFormat; codes of 16 bits are in fp16, which is exact up to 11: WebGPU does not filter r16unorm
const ROW = 256;

interface Kernel {
  key: string;
  layout: GPUBindGroupLayout;
  compiled: Promise<void>; // done with it, however it went
  pipeline?: GPUComputePipeline;
  failure?: Error;
}
interface Launch {
  role: string;
  kernel: Kernel;
  group: GPUBindGroup;
}
export interface Timing {
  role: string;
  kernel: string;
  ms: number;
}

// Images of one and two values that kernels write have fp16 where the device can, else fp32. In the kernels they are called r32float (common.slang)
export function texels(code: string, wide: boolean): string {
  return wide ? code.replace(/\b(rg?)16float\b/g, '$132float') : code.replace(/\b(rg?)32float\b/g, '$116float');
}

// What the network asks a device for. Without 16-bit arithmetic it computes in fp32, without images of one and two fp16 that kernels can write they have fp32
export function needs(adapter: GPUAdapter): GPUDeviceDescriptor {
  if (!adapter.features.has('texture-formats-tier1') && !adapter.features.has('float32-filterable'))
    throw new Error(
      'this browser can neither write images of one 16-bit value on this GPU (texture-formats-tier1) nor filter those of 32 bits (float32-filterable)',
    );
  const wanted: GPUFeatureName[] = ['shader-f16', 'texture-formats-tier1', 'float32-filterable', 'timestamp-query'];
  const { maxComputeInvocationsPerWorkgroup, maxComputeWorkgroupSizeX, maxComputeWorkgroupStorageSize, maxStorageBufferBindingSize, maxBufferSize } =
    adapter.limits;
  return {
    requiredFeatures: wanted.filter((f) => adapter.features.has(f)),
    requiredLimits: {
      maxComputeInvocationsPerWorkgroup,
      maxComputeWorkgroupSizeX,
      maxComputeWorkgroupStorageSize,
      maxStorageBufferBindingSize,
      maxBufferSize,
      maxTextureDimension2D: adapter.limits.maxTextureDimension2D,
    },
  };
}

export class Rife {
  readonly levels: Level[];
  private readonly buffers = new Map<number, GPUBuffer>();
  private readonly images = new Map<number | string, GPUTexture>(); // by number, or `memory:at` as a kernel names it that writes it
  private readonly launches = new Map<number, Launch>();
  private readonly compiled = new Map<string, Kernel>();
  private readonly asked = new Map<number, Set<Kernel>>(); // by level: the kernels that came with it, not with one before
  private last?: Promise<unknown>; // calm: the kernel that was asked for before
  private readonly sampler: GPUSampler;
  private readonly nothing: GPUTexture;
  private kernels!: Kernels;
  private readonly half: boolean;
  private readonly wide: boolean; // r32float for r16float
  private fullRange = false;
  private alone: number[] = []; // ms per level, see `choose`
  private readonly held: number[] = []; // frames, by slot
  private args: Uint8Array<ArrayBuffer>;
  private argsBuffer: GPUBuffer;
  private readonly jobs: Job[] = []; // that no call uses
  private begun: { a: number; parts: Step[][] } = { a: -1, parts: [] }; // `ahead`
  private layout!: Layout;
  private plan!: Plan;

  private constructor(
    readonly device: GPUDevice,
    calm = false,
  ) {
    if (calm) this.last = Promise.resolve();
    this.sampler = device.createSampler({ magFilter: 'linear', minFilter: 'linear' });
    this.nothing = device.createTexture({ size: [1, 1], format: 'rgba16float', usage: GPUTextureUsage.STORAGE_BINDING });
    this.args = new Uint8Array(1 << 17);
    this.argsBuffer = device.createBuffer({ size: this.args.length, usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST });
    this.levels = [];
    this.half = device.features.has('shader-f16');
    this.wide = !device.features.has('texture-formats-tier1');
  }

  static async open(device: GPUDevice, options: Options): Promise<Rife> {
    const rife = new Rife(device, options.calm);
    rife.fullRange = options.fullRange ?? false;
    rife.kernels = await kernels();
    const asked = options.sharedInBuffer === undefined || options.mapsInImages === undefined;
    const fast = asked ? await sharing(device) : undefined;
    const settings: Settings = {
      realtime: options.realtime ?? true,
      networkHeight: options.networkHeight ?? 0,
      off: options.off ?? 0,
      nvidia: device.adapterInfo?.vendor === 'nvidia',
      fp16: rife.half,
      busy: options.busy ?? 140,
      groupMemory: Math.min(
        device.limits.maxComputeWorkgroupStorageSize,
        64 * Math.min(device.limits.maxComputeInvocationsPerWorkgroup, device.limits.maxComputeWorkgroupSizeX),
      ),
      sharedInBuffer: options.sharedInBuffer ?? fast!.shared_in === 'buffer',
      mapsInImages: options.mapsInImages ?? fast!.maps_in === 'images',
      chromaLocation: options.chromaLocation ?? 1,
    };
    rife.plan = await Plan.open(options.plan, options.model, options.video, settings, {
      buffer: (id, size) => {
        if (size > device.limits.maxBufferSize) throw new Error(`a buffer of ${size} bytes exceeds maxBufferSize (${device.limits.maxBufferSize})`);
        const usage = GPUBufferUsage.STORAGE | GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_SRC | GPUBufferUsage.COPY_DST;
        rife.buffers.set(id, device.createBuffer({ size, usage }));
      },
      image: (...all) => rife.image(...all),
      write: (id, data) => device.queue.writeBuffer(rife.buffers.get(id)!, 0, data as Uint8Array<ArrayBuffer>),
      launch: (...all) => rife.launch(...all),
    });
    if (rife.plan.seesRgb) rife.kernels = { ...rife.kernels, ...(await (await import('./rgb.js')).kernels()) };
    rife.layout = rife.plan.layout();
    rife.levels.push(...rife.layout.levels);
    await holds(device);
    return rife;
  }

  // Compiles all that a level needs; `interpolate` is for levels that are ready. Kernels of other levels may fail: then only those cannot
  // be used. told: how many kernels are done, of those that it needs and those asked for before
  async prepare(level: number, told?: (done: number, needed: number) => void): Promise<void> {
    const before = new Set(this.compiled.values());
    this.plan.prepare(level);
    const all = [...this.compiled.values()];
    if (!this.asked.has(level)) this.asked.set(level, new Set(all.filter((k) => !before.has(k))));
    let done = 0;
    told?.(done, all.length);
    await Promise.all(all.map((k) => k.compiled.then(() => told?.(++done, all.length))));
    await holds(this.device);
    for (const { pipeline, failure } of this.asked.get(level)!) if (!pipeline) throw failure;
  }
  // From now on one kernel after the other is compiled, as with the option `calm`
  calm(): void {
    this.last ??= Promise.resolve();
  }

  // An area of every new frame is made by another method from now on, from the same two frames; without a method all of it is the network's. Takes a while the first time.
  // others: the kernels of the methods, opponents.js
  async beside(
    method?: 'dis' | 'memc',
    area: Area = { x: 0, y: 0, width: this.planes[0].width, height: this.planes[0].height },
    others?: Kernels,
  ): Promise<void> {
    const number = method ? { dis: 1, memc: 2 }[method] : 0;
    if (method) {
      this.kernels = { ...this.kernels, ...others };
      this.plan.prepareBeside(number, area);
      await Promise.all([...this.compiled.values()].map((k) => k.compiled));
      for (const { pipeline, failure } of this.compiled.values()) if (!pipeline) throw failure;
    }
    this.plan.beside(number, area);
  }

  get planes() {
    return this.layout.planes;
  }
  // The planes of the last frame, codes of 8 or 16 bits in rows of whole words (`planes`)
  get output(): GPUBuffer {
    return this.buffers.get(this.layout.output)!;
  }

  // A frame that has just arrived: copied and encoded at once, for the calls of `interpolate` that follow. Returns, when the GPU is done, the milliseconds that it took;
  // from then on `change` knows the frame
  async take(frame: Frame, level: number): Promise<number> {
    const encoder = this.device.createCommandEncoder();
    const job = this.job();
    this.record(encoder, this.plan.take(frame.id, level, this.fullRange), [frame], job);
    const { cells, cellBytes } = this.layout;
    const { ms, data } = await this.submit(encoder, job, this.buffers.get(cells)!, cellBytes);
    this.plan.seen(frame.id, data);
    return ms;
  }

  // Behind `take`, while pictures between earlier frames are still to come: the network computes what lies between a and b already, for the calls of `interpolate` that follow.
  // The GPU does one job after the other, and a picture must not wait for all of that: every call of `goOn` gives it a part, and the first `interpolate` the rest.
  // Whether there is something to do
  ahead(a: number, b: number, level: number): boolean {
    const steps = this.plan.ahead(a, b, level, this.fullRange);
    const own = steps.map((s) => ('slot' in s ? s : { ...s, args: s.args.slice() })); // the next call of the plan writes over them
    this.begun = { a, parts: parts(own, PARTS) };
    return this.begun.parts.length > 0;
  }
  // Returns the milliseconds that the part took, 0 if there is none
  async goOn(): Promise<number> {
    const steps = this.begun.parts.shift();
    if (!steps) return 0;
    const encoder = this.device.createCommandEncoder();
    const job = this.job();
    this.record(encoder, steps, [], job);
    return (await this.submit(encoder, job, this.buffers.get(this.layout.motion)!)).ms;
  }

  // Instead of `take`, where the first plane of a frame is at hand, in rows without gaps
  look(id: number, luma: Uint8Array): void {
    this.plan.look(id, luma);
  }
  change(a: number, b: number): Change {
    return this.plan.change(a, b);
  }

  // Records what makes the frame at time t between a (0) and b (1) into `output`, and submits it. `record` adds what is to be done with the frame. Returns, when the GPU
  // is done, the milliseconds that it took from the first launch to the last one, 0 where the browser does not tell. With `timings` every launch is timed on its own,
  // and all of them together take longer. outputs: how many frames there will be between the two (rife_interpolate_one_of)
  async interpolate(
    a: Frame,
    b: Frame,
    t: number,
    level: number,
    record?: (encoder: GPUCommandEncoder) => void,
    timings?: Timing[],
    outputs = 0,
  ): Promise<number> {
    const steps = this.plan.interpolate(a.id, b.id, t, level, outputs, this.fullRange);
    if (a.id !== this.begun.a && !this.plan.begun) this.begun.parts = [];
    const before: Promise<number>[] = [];
    while (a.id === this.begun.a && this.begun.parts.length) before.push(this.goOn());
    const shared = this.plan.shared(t);
    const encoder = this.device.createCommandEncoder();
    const job = this.job();
    const stamps = timings && new Stamps(this.device, steps.length);
    this.record(encoder, steps, [a, b], stamps ?? job);
    record?.(encoder);
    stamps?.end(encoder);
    const { ms: own, data } = await this.submit(encoder, job, this.buffers.get(this.layout.motion)!);
    const ms = (await Promise.all(before)).reduce((x, y) => x + y, own);
    const fast = this.plan.moved(a.id, b.id, data.reduce((x, y) => x + y, 0) / data.length);
    if (stamps) timings.push(...(await stamps.read()));
    return shared && fast ? ms + (await this.interpolate(a, b, t, level, record, timings, outputs)) : ms;
  }

  // For causes.ts, without timestamps: what every launch of a new frame takes, by many of it in a row, at least `ms` of them
  async each(level: number, ms = 12): Promise<{ launches: number; kernels: Timing[] }> {
    const { device } = this;
    const all: Timing[] = [];
    const steps = this.steps(level);
    for (const s of steps) {
      const { role, kernel, group } = this.launches.get(s.launch)!;
      device.queue.writeBuffer(this.argsBuffer, 0, s.args as Uint8Array<ArrayBuffer>);
      const run = async (times: number) => {
        const encoder = device.createCommandEncoder();
        const pass = encoder.beginComputePass();
        pass.setPipeline(kernel.pipeline!);
        pass.setBindGroup(0, group, [0]);
        for (let i = 0; i < times; ++i) pass.dispatchWorkgroups(...s.groups);
        pass.end();
        const start = performance.now();
        device.queue.submit([encoder.finish()]);
        await device.queue.onSubmittedWorkDone();
        return performance.now() - start;
      };
      let times = 8;
      let took = await run(times);
      for (; took < ms && times < 4096; took = await run(times)) times *= 2;
      const least = async (n: number) => Math.min(await run(n), await run(n), await run(n));
      all.push({ role, kernel: kernel.key, ms: ((await least(2 * times)) - (await least(times))) / times });
    }
    this.forget();
    return { launches: steps.length, kernels: all };
  }
  // The launches of a new frame, and what it takes to put them into commands that nobody runs
  recordOnly(level: number): void {
    const encoder = this.device.createCommandEncoder();
    const steps = this.steps(level);
    const pass = encoder.beginComputePass();
    for (const s of steps) {
      const { kernel, group } = this.launches.get(s.launch)!;
      pass.setPipeline(kernel.pipeline!);
      pass.setBindGroup(0, group, [0]);
      pass.dispatchWorkgroups(...s.groups);
    }
    pass.end();
    encoder.finish();
    this.forget();
  }
  // Of a frame that follows another, whose half is done
  private steps(level: number) {
    this.plan.interpolate(0, 1, 0.5, level, 0, this.fullRange);
    return this.plan.interpolate(1, 2, 0.5, level, 0, this.fullRange).filter((s) => 'launch' in s);
  }

  // Which level the next frame takes: the best one up to `best` that has kept to `most` milliseconds per new frame, of those that are worth their time; -1 if only one that is not ready would do. It needs to know what a frame takes alone (`choose`)
  // and what those that were shown took
  pick(most: number, best = Infinity): number {
    return this.plan.pick(most, Math.min(best, this.alone.length - 1), performance.now());
  }
  took(level: number, a: number, b: number, ms: number): void {
    if (this.alone[level]) this.plan.took(level, a, b, ms, performance.now());
  }
  // It was time for a picture. late: there was none, because the GPU still worked; `pick` looks at that too
  turn(late: boolean): void {
    this.plan.turn(late, performance.now());
  }
  // Makes a level ready and times it alone, with grey pictures: ms per new frame. The frames that were held are gone afterwards. rest: ms between two, for others.
  // told: as for `prepare`
  async time(level: number, rest = 0, told?: (done: number, needed: number) => void): Promise<number> {
    await this.prepare(level, told);
    const grey: Source = () => {};
    let least = Infinity;
    for (let i = 0; i < 6; ++i) {
      if (rest) await wait(rest);
      const start = performance.now();
      const ms = await this.interpolate({ id: 2 * i, source: grey }, { id: 2 * i + 1, source: grey }, 0.5, level);
      if (i > 1) least = Math.min(least, ms || performance.now() - start);
    }
    this.forget();
    return least;
  }
  // The same without pauses, until the GPU has raised its clock, which takes two seconds: while a video plays, an Adreno 840 does single frames at a fifth of it
  async timeBusy(level: number): Promise<number> {
    await this.prepare(level);
    const grey: Source = () => {};
    let id = 0;
    const all = await this.speedTest(true, true).times(() => this.interpolate({ id: id++, source: grey }, { id, source: grey }, 0.5, level), 0);
    this.forget();
    return Math.min(...all);
  }
  // What a new frame takes alone at the levels from the first one on; `pick` chooses among these, which have to be prepared, but not among those with 0. used: it begins with this one
  choose(alone: number[], used = -1): void {
    this.alone = [...alone];
    this.plan.choose(
      [...this.levels.keys()].map((l) => alone[l] ?? 0),
      used,
      performance.now(),
    );
  }
  find(name: string): Wish {
    return this.plan.find(name);
  }
  search(...all: Parameters<Plan['search']>): Promise<Found> {
    return this.plan.search(...all);
  }
  speedTest(first: boolean, brief?: boolean): SpeedTest {
    return this.plan.speedTest(first, brief);
  }
  // The presets of this size of video by the times of its levels
  presetsBy(items: Timed[]): Size['presets'] {
    const level = (name: string) => this.levels.findIndex((l) => l.automatic && l.name === name);
    const times = new Map(items.map((item) => [level(item.level), item.gpu_p99_ms] as const).filter(([l]) => l >= 0));
    const names = this.levels.map((l) => l.name);
    return sizeOf(0, items, names, this.plan.presetsBy(times)).presets;
  }
  // Both for all levels up to the first that takes more than `most`, or that is not worth its time
  async measure(most = Infinity): Promise<number[]> {
    const alone: number[] = [];
    while (this.levels[alone.length]?.automatic && !(alone[alone.length - 1] > most)) alone.push(await this.time(alone.length));
    this.choose(alone);
    return alone;
  }

  // The planes of a frame that one of the last calls was given; of three frames at most
  planesOf(id: number): GPUTexture[] | undefined {
    const slot = this.held.indexOf(id);
    return slot < 0 ? undefined : this.slot(slot);
  }
  private slot(s: number): GPUTexture[] {
    return this.layout.slots[s].map((i) => this.images.get(i)!);
  }

  forget(): void {
    this.held.length = 0;
    this.begun.parts = [];
    this.plan.forget();
  }

  destroy(): void {
    for (const b of [...this.buffers.values(), ...this.jobs, this.argsBuffer]) b.destroy();
    for (const i of this.images.values()) i.destroy();
    this.nothing.destroy();
  }

  private job(): Job {
    return this.jobs.pop() ?? new Job(this.device, Math.max(64 * 36 * 4, this.layout.cellBytes));
  }
  private async submit(encoder: GPUCommandEncoder, job: Job, results: GPUBuffer, bytes = results.size): Promise<{ ms: number; data: Float32Array }> {
    job.end(encoder, results, bytes);
    this.device.queue.submit([encoder.finish()]);
    const made = await job.read();
    this.jobs.push(job);
    return made;
  }

  private record(encoder: GPUCommandEncoder, steps: Step[], frames: Frame[], stamps: Stamps | Job): void {
    let pass: GPUComputePassEncoder | undefined;
    const end = () => (pass?.end(), (pass = undefined));
    if (steps.length * ROW > this.args.length) throw new Error('more launches than there is room for');
    let n = 0;
    for (const s of steps) {
      if ('slot' in s) {
        end();
        this.held[s.slot] = frames[s.which].id;
        frames[s.which].source(encoder, this.slot(s.slot));
        continue;
      }
      const l = this.launches.get(s.launch)!;
      this.args.set(s.args, n * ROW);
      if (stamps instanceof Stamps) end();
      pass ??= encoder.beginComputePass(stamps.next(l.role, l.kernel.key));
      if (!l.kernel.pipeline) throw l.kernel.failure ?? new Error('this level is not prepared');
      pass.setPipeline(l.kernel.pipeline);
      pass.setBindGroup(0, l.group, [n++ * ROW]);
      pass.dispatchWorkgroups(...s.groups);
    }
    end();
    this.device.queue.writeBuffer(this.argsBuffer, 0, this.args, 0, n * ROW);
  }

  private image(id: number, width: number, height: number, vkFormat: number, memory: number, at: number): void {
    if (!FORMATS[vkFormat]) throw new Error(`no texture format for ${vkFormat}`);
    const limit = this.device.limits.maxTextureDimension2D;
    if (Math.max(width, height) > limit) throw new Error(`a texture of ${width}x${height} exceeds maxTextureDimension2D (${limit})`);
    const given = vkFormat === 9 || vkFormat === 70; // a plane of a frame
    const format = given ? FORMATS[vkFormat] : this.format(FORMATS[vkFormat]);
    const usage = GPUTextureUsage.TEXTURE_BINDING | (given ? GPUTextureUsage.RENDER_ATTACHMENT | GPUTextureUsage.COPY_DST : GPUTextureUsage.STORAGE_BINDING);
    const texture = this.device.createTexture({ size: [width, height], format, usage });
    this.images.set(id, texture);
    if (memory) this.images.set(`${memory}:${at}`, texture);
  }
  private format(f: GPUTextureFormat): GPUTextureFormat {
    return texels(f, this.wide) as GPUTextureFormat;
  }

  private launch(id: number, name: string, constants: number[], binds: Binding[], role: string): void {
    // The second form is for a compiler that fails at 16-bit arithmetic though the device has it
    const forms = [...(this.half ? [name] : []), `${name}_fp32_only`].map((form) => this.kernels[form]).filter(Boolean);
    const [source] = forms;
    if (!source) throw new Error(`there is no kernel ${name}`);
    const values: Record<string, number> = Object.fromEntries(source.constants.map((c) => [c, constants[c]]));
    for (const t of source.textures) {
      const { width, height } = this.images.get(binds[t].id)!;
      [values[`WIDTH_${t}`], values[`HEIGHT_${t}`]] = [width, height];
    }
    const key = `${name} ${constants.join(' ')}${source.textures.map((t) => ` ${values[`WIDTH_${t}`]}x${values[`HEIGHT_${t}`]}`).join('')}`;
    if (!this.compiled.has(key)) this.compiled.set(key, this.compile(key, forms, values, binds.length));
    const kernel = this.compiled.get(key)!;
    const entries: GPUBindGroupEntry[] = [];
    for (const [slot, kind] of Object.entries(source.bindings)) {
      const binding = Number(slot);
      const b = binds[binding];
      if (kind === 'sampler') entries.push({ binding, resource: this.sampler });
      else if (!b) entries.push({ binding, resource: { buffer: this.argsBuffer, size: ROW } });
      else if (b.kind === Kind.Sampled || kind.startsWith('texture')) {
        // A kernel that samples an image has no use for the binding that writes it, but WebGPU does not take the same one for both
        const both = b.kind === Kind.StorageImage && binds.some((o) => o.id === b.id && o.kind === Kind.Sampled);
        const image = both ? this.nothing : this.images.get(b.kind === Kind.Sampled || b.kind === Kind.StorageImage ? b.id : `${b.id}:${b.at}`)!;
        image.label ||= role;
        entries.push({ binding, resource: image.createView() });
      } else {
        const buffer = this.buffers.get(b.id)!;
        const { maxUniformBufferBindingSize, maxStorageBufferBindingSize } = this.device.limits;
        const limit = kind === 'uniform' ? maxUniformBufferBindingSize : maxStorageBufferBindingSize;
        if (buffer.size - b.at > limit) throw new Error(`${role}: a ${kind} binding of ${buffer.size - b.at} bytes exceeds the limit of ${limit}`);
        buffer.label ||= role;
        entries.push({ binding, resource: { buffer, offset: b.at } });
      }
    }
    this.launches.set(id, { role, kernel, group: this.device.createBindGroup({ label: key, layout: kernel.layout, entries }) });
  }

  // forms: of one kernel, with the same bindings and constants; the first one that this browser can compile
  private compile(key: string, forms: Kernels[string][], constants: Record<string, number>, binds: number): Kernel {
    const visibility = GPUShaderStage.COMPUTE;
    const entries = Object.entries(forms[0].bindings).map(([slot, kind]): GPUBindGroupLayoutEntry => {
      const binding = Number(slot);
      if (kind === 'sampler') return { binding, visibility, sampler: {} };
      if (kind === 'read') return { binding, visibility, buffer: { type: 'read-only-storage' } };
      if (kind === 'read_write') return { binding, visibility, buffer: { type: 'storage' } };
      if (kind === 'uniform') return { binding, visibility, buffer: { type: 'uniform', hasDynamicOffset: binding >= binds } };
      const storage = /^texture_storage_2d<(\w+)/.exec(kind);
      if (storage) return { binding, visibility, storageTexture: { format: this.format(storage[1] as GPUTextureFormat) } };
      return { binding, visibility, texture: { sampleType: kind === 'texture_2d<u32>' ? 'uint' : 'float' } };
    });
    const layout = this.device.createBindGroupLayout({ label: key, entries });
    const made: Kernel = { key, layout, compiled: Promise.resolve() };
    const make = async () => {
      const how = { layout: this.device.createPipelineLayout({ bindGroupLayouts: [layout] }), constants };
      for (const { wgsl } of forms) {
        try {
          made.pipeline = await pipeline(this.device, key, texels(wgsl, this.wide), how);
          return;
        } catch (e) {
          made.failure ??= e as Error;
        }
      }
    };
    made.compiled = this.last ? this.last.then(make) : make();
    if (this.last) this.last = made.compiled;
    return made;
  }
}

// What comes back to the host from one call: some numbers, and when the passes began and ended
class Job {
  private static readonly PASSES = 8;
  private readonly host: GPUBuffer;
  private readonly set?: GPUQuerySet;
  private readonly memory?: GPUBuffer;
  private readonly stampsAt: number;
  private passes = 0;
  private bytes = 0;

  constructor(device: GPUDevice, most: number) {
    this.stampsAt = Math.ceil(most / 8) * 8;
    this.host = device.createBuffer({ label: 'results', size: this.stampsAt + 16 * Job.PASSES, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ });
    if (!device.features.has('timestamp-query')) return;
    this.set = device.createQuerySet({ type: 'timestamp', count: 2 * Job.PASSES });
    this.memory = device.createBuffer({ size: 16 * Job.PASSES, usage: GPUBufferUsage.QUERY_RESOLVE | GPUBufferUsage.COPY_SRC });
  }
  next(): GPUComputePassDescriptor {
    if (!this.set || this.passes === Job.PASSES) return {};
    const at = 2 * this.passes++;
    return { timestampWrites: { querySet: this.set, beginningOfPassWriteIndex: at, endOfPassWriteIndex: at + 1 } };
  }
  end(encoder: GPUCommandEncoder, results: GPUBuffer, bytes: number): void {
    this.bytes = bytes;
    encoder.copyBufferToBuffer(results, 0, this.host, 0, bytes);
    if (!this.set || !this.passes) return;
    encoder.resolveQuerySet(this.set, 0, 2 * this.passes, this.memory!, 0);
    encoder.copyBufferToBuffer(this.memory!, 0, this.host, this.stampsAt, 16 * this.passes);
  }
  async read(): Promise<{ ms: number; data: Float32Array }> {
    await this.host.mapAsync(GPUMapMode.READ);
    const all = this.host.getMappedRange();
    const data = new Float32Array(all.slice(0, this.bytes));
    const ns = new BigUint64Array(all, this.stampsAt, 2 * this.passes);
    const ms = this.passes ? Number(ns[ns.length - 1] - ns[0]) / 1e6 : 0;
    this.host.unmap();
    this.passes = 0;
    return { ms, data };
  }
  destroy(): void {
    for (const b of [this.host, this.set, this.memory]) b?.destroy();
  }
}

// A timestamp in front of and behind every launch
class Stamps {
  private readonly set: GPUQuerySet;
  private readonly memory: GPUBuffer;
  private readonly host: GPUBuffer;
  private readonly launches: Timing[] = [];

  constructor(device: GPUDevice, launches: number) {
    const size = launches * 16;
    this.set = device.createQuerySet({ type: 'timestamp', count: launches * 2 });
    this.memory = device.createBuffer({ size, usage: GPUBufferUsage.QUERY_RESOLVE | GPUBufferUsage.COPY_SRC });
    this.host = device.createBuffer({ label: 'results', size, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ });
  }
  next(role: string, kernel: string): GPUComputePassDescriptor {
    const at = 2 * (this.launches.push({ role, kernel, ms: 0 }) - 1);
    return { timestampWrites: { querySet: this.set, beginningOfPassWriteIndex: at, endOfPassWriteIndex: at + 1 } };
  }
  end(encoder: GPUCommandEncoder): void {
    encoder.resolveQuerySet(this.set, 0, 2 * this.launches.length, this.memory, 0);
    encoder.copyBufferToBuffer(this.memory, 0, this.host, 0, this.host.size);
  }
  async read(): Promise<Timing[]> {
    await this.host.mapAsync(GPUMapMode.READ);
    const ns = new BigUint64Array(this.host.getMappedRange());
    this.launches.forEach((l, i) => (l.ms = Number(ns[2 * i + 1] - ns[2 * i]) / 1e6));
    for (const b of [this.host, this.memory, this.set]) b.destroy();
    return this.launches;
  }
}
