// RIFE frame interpolation on WebGPU. One object is the network on one device for one size of video.
import { kernels } from './kernels.js';
import { Plan, type Binding, type Layout, type Level, type Settings, type Step, type Video } from './plan.js';

export type { Level, Plane, Video } from './plan.js';

// How a frame gets into the planes of the network, textures of the format r8unorm: commands for `encoder`, or writes to the queue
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
}

const enum Kind { // VkDescriptorType
  Sampled = 1,
  StorageImage = 3,
}
const FORMATS: Record<number, GPUTextureFormat> = { 9: 'r8unorm', 76: 'r16float', 83: 'rg16float', 97: 'rgba16float' }; // of VkFormat
const ROW = 256;

interface Kernel {
  key: string;
  layout: GPUBindGroupLayout;
  compiled: Promise<void>;
  pipeline?: GPUComputePipeline;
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
    throw new Error('this browser can neither write images of one 16-bit value on this GPU (texture-formats-tier1) nor filter those of 32 bits (float32-filterable)');
  const wanted: GPUFeatureName[] = ['shader-f16', 'texture-formats-tier1', 'float32-filterable', 'timestamp-query'];
  const { maxComputeInvocationsPerWorkgroup, maxComputeWorkgroupSizeX, maxComputeWorkgroupStorageSize, maxStorageBufferBindingSize, maxBufferSize } = adapter.limits;
  return {
    requiredFeatures: wanted.filter((f) => adapter.features.has(f)),
    requiredLimits: {
      maxComputeInvocationsPerWorkgroup,
      maxComputeWorkgroupSizeX,
      maxComputeWorkgroupStorageSize,
      maxStorageBufferBindingSize,
      maxBufferSize,
    },
  };
}

export class Rife {
  readonly levels: Level[];
  private readonly buffers = new Map<number, GPUBuffer>();
  private readonly images = new Map<number | string, GPUTexture>(); // by number, or `memory:at` as a kernel names it that writes it
  private readonly launches = new Map<number, Launch>();
  private readonly compiled = new Map<string, Kernel>();
  private readonly sampler: GPUSampler;
  private readonly nothing: GPUTexture;
  private readonly half: boolean;
  private readonly wide: boolean; // r32float for r16float
  private args: Uint8Array<ArrayBuffer>;
  private argsBuffer: GPUBuffer;
  private readonly jobs: Job[] = []; // that no call uses
  private layout!: Layout;
  private plan!: Plan;

  private constructor(readonly device: GPUDevice) {
    this.sampler = device.createSampler({ magFilter: 'linear', minFilter: 'linear' });
    this.nothing = device.createTexture({ size: [1, 1], format: 'rgba16float', usage: GPUTextureUsage.STORAGE_BINDING });
    this.args = new Uint8Array(1 << 17);
    this.argsBuffer = device.createBuffer({ size: this.args.length, usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST });
    this.levels = [];
    this.half = device.features.has('shader-f16');
    this.wide = !device.features.has('texture-formats-tier1');
  }

  static async open(device: GPUDevice, options: Options): Promise<Rife> {
    const rife = new Rife(device);
    const settings: Settings = {
      realtime: options.realtime ?? true,
      networkHeight: options.networkHeight ?? 0,
      off: options.off ?? 0,
      fp32: device.adapterInfo?.vendor === 'nvidia',
      busy: options.busy ?? 140,
      groupMemory: (rife.half ? 1 : 0.5) * Math.min(device.limits.maxComputeWorkgroupStorageSize, 64 * device.limits.maxComputeInvocationsPerWorkgroup),
    };
    rife.plan = await Plan.open(options.plan, options.model, options.video, settings, {
      buffer: (id, size) => {
        const usage = GPUBufferUsage.STORAGE | GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_SRC | GPUBufferUsage.COPY_DST;
        rife.buffers.set(id, device.createBuffer({ size, usage }));
      },
      image: (...all) => rife.image(...all),
      write: (id, data) => device.queue.writeBuffer(rife.buffers.get(id)!, 0, data as Uint8Array<ArrayBuffer>),
      launch: (...all) => rife.launch(...all),
    });
    rife.layout = rife.plan.layout();
    rife.levels.push(...rife.layout.levels);
    return rife;
  }

  // Compiles all that a level needs; `interpolate` is for levels that are ready
  async prepare(level: number): Promise<void> {
    this.plan.prepare(level);
    await Promise.all([...this.compiled.values()].map((k) => k.compiled));
  }

  get planes() {
    return this.layout.planes;
  }
  // The planes of the last frame, codes of 8 bits in rows of whole words (`planes`)
  get output(): GPUBuffer {
    return this.buffers.get(this.layout.output)!;
  }

  // Records what makes the frame at time t between a (0) and b (1) into `output`, and submits it. `record` adds what is to be done with the frame. Returns, when the GPU
  // is done, the milliseconds that it took from the first launch to the last one, 0 where the browser does not tell. With `timings` every launch is timed on its own,
  // and all of them together take longer
  async interpolate(a: Frame, b: Frame, t: number, level: number, record?: (encoder: GPUCommandEncoder) => void, timings?: Timing[]): Promise<number> {
    const steps = this.plan.interpolate(a.id, b.id, t, level, false);
    const encoder = this.device.createCommandEncoder();
    const job = this.jobs.pop() ?? new Job(this.device);
    const stamps = timings && new Stamps(this.device, steps.length);
    this.record(encoder, steps, [a, b], stamps ?? job);
    record?.(encoder);
    stamps?.end(encoder);
    job.end(encoder, this.buffers.get(this.layout.motion)!);
    this.device.queue.submit([encoder.finish()]);
    const { ms, motion } = await job.read();
    this.jobs.push(job);
    this.plan.moved(a.id, b.id, motion);
    if (stamps) timings.push(...(await stamps.read()));
    return ms;
  }

  forget(): void {
    this.plan.forget();
  }

  destroy(): void {
    for (const b of [...this.buffers.values(), ...this.jobs, this.argsBuffer]) b.destroy();
    for (const i of this.images.values()) i.destroy();
    this.nothing.destroy();
  }

  private record(encoder: GPUCommandEncoder, steps: Step[], frames: Frame[], stamps: Stamps | Job): void {
    let pass: GPUComputePassEncoder | undefined;
    const end = () => (pass?.end(), (pass = undefined));
    if (steps.length * ROW > this.args.length) throw new Error('more launches than there is room for');
    let n = 0;
    for (const s of steps) {
      if ('slot' in s) {
        end();
        frames[s.which].source(encoder, this.layout.slots[s.slot].map((i) => this.images.get(i)!));
        continue;
      }
      const l = this.launches.get(s.launch)!;
      this.args.set(s.args, n * ROW);
      if (stamps instanceof Stamps) end();
      pass ??= encoder.beginComputePass(stamps.next(l.role, l.kernel.key));
      if (!l.kernel.pipeline) throw new Error('this level is not prepared');
      pass.setPipeline(l.kernel.pipeline);
      pass.setBindGroup(0, l.group, [n++ * ROW]);
      pass.dispatchWorkgroups(...s.groups);
    }
    end();
    this.device.queue.writeBuffer(this.argsBuffer, 0, this.args, 0, n * ROW);
  }

  private image(id: number, width: number, height: number, vkFormat: number, memory: number, at: number): void {
    const format = this.format(FORMATS[vkFormat]);
    if (!format) throw new Error(`no texture format for ${vkFormat}`);
    const usage = GPUTextureUsage.TEXTURE_BINDING | (format === 'r8unorm' ? GPUTextureUsage.RENDER_ATTACHMENT | GPUTextureUsage.COPY_DST : GPUTextureUsage.STORAGE_BINDING);
    const texture = this.device.createTexture({ size: [width, height], format, usage });
    this.images.set(id, texture);
    if (memory) this.images.set(`${memory}:${at}`, texture);
  }
  private format(f: GPUTextureFormat): GPUTextureFormat {
    return texels(f, this.wide) as GPUTextureFormat;
  }

  private launch(id: number, name: string, constants: number[], binds: Binding[], role: string): void {
    const source = this.source(name);
    if (!source) throw new Error(`there is no kernel ${name}`);
    const key = `${name} ${constants.join(' ')}`;
    if (!this.compiled.has(key)) this.compiled.set(key, this.compile(key, source, constants, binds.length));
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
        entries.push({ binding, resource: image.createView() });
      } else entries.push({ binding, resource: { buffer: this.buffers.get(b.id)!, offset: b.at } });
    }
    this.launches.set(id, { role, kernel, group: this.device.createBindGroup({ label: key, layout: kernel.layout, entries }) });
  }

  private source(name: string) {
    return kernels[this.half ? name : `${name}_fp32_only`];
  }

  private compile(key: string, { wgsl, constants, bindings }: (typeof kernels)[string], values: number[], binds: number): Kernel {
    const visibility = GPUShaderStage.COMPUTE;
    const entries = Object.entries(bindings).map(([slot, kind]): GPUBindGroupLayoutEntry => {
      const binding = Number(slot);
      if (kind === 'sampler') return { binding, visibility, sampler: {} };
      if (kind === 'read') return { binding, visibility, buffer: { type: 'read-only-storage' } };
      if (kind === 'read_write') return { binding, visibility, buffer: { type: 'storage' } };
      if (kind === 'uniform') return { binding, visibility, buffer: { type: 'uniform', hasDynamicOffset: binding >= binds } };
      const storage = /^texture_storage_2d<(\w+)/.exec(kind);
      if (storage) return { binding, visibility, storageTexture: { format: this.format(storage[1] as GPUTextureFormat) } };
      return { binding, visibility, texture: {} };
    });
    const layout = this.device.createBindGroupLayout({ label: key, entries });
    const pipeline = this.device.createComputePipelineAsync({
      label: key,
      layout: this.device.createPipelineLayout({ bindGroupLayouts: [layout] }),
      compute: { module: this.device.createShaderModule({ label: key, code: texels(wgsl, this.wide) }), constants: Object.fromEntries(constants.map((c) => [c, values[c]])) },
    });
    const made: Kernel = { key, layout, compiled: pipeline.then((p) => void (made.pipeline = p)) };
    return made;
  }
}

// What comes back to the host from one call: how far things move, and when the passes began and ended
class Job {
  private static readonly PASSES = 8;
  private static readonly MOTION = 64 * 36 * 4;
  private readonly host: GPUBuffer;
  private readonly set?: GPUQuerySet;
  private readonly memory?: GPUBuffer;
  private passes = 0;

  constructor(device: GPUDevice) {
    this.host = device.createBuffer({ size: Job.MOTION + 16 * Job.PASSES, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ });
    if (!device.features.has('timestamp-query')) return;
    this.set = device.createQuerySet({ type: 'timestamp', count: 2 * Job.PASSES });
    this.memory = device.createBuffer({ size: 16 * Job.PASSES, usage: GPUBufferUsage.QUERY_RESOLVE | GPUBufferUsage.COPY_SRC });
  }
  next(): GPUComputePassDescriptor {
    if (!this.set || this.passes === Job.PASSES) return {};
    const at = 2 * this.passes++;
    return { timestampWrites: { querySet: this.set, beginningOfPassWriteIndex: at, endOfPassWriteIndex: at + 1 } };
  }
  end(encoder: GPUCommandEncoder, motion: GPUBuffer): void {
    encoder.copyBufferToBuffer(motion, 0, this.host, 0, Job.MOTION);
    if (!this.set || !this.passes) return;
    encoder.resolveQuerySet(this.set, 0, 2 * this.passes, this.memory!, 0);
    encoder.copyBufferToBuffer(this.memory!, 0, this.host, Job.MOTION, 16 * this.passes);
  }
  async read(): Promise<{ ms: number; motion: number }> {
    await this.host.mapAsync(GPUMapMode.READ);
    const all = this.host.getMappedRange();
    const motions = new Float32Array(all, 0, Job.MOTION / 4);
    const motion = motions.reduce((x, y) => x + y, 0) / motions.length;
    const ns = new BigUint64Array(all, Job.MOTION, 2 * this.passes);
    const ms = this.passes ? Number(ns[ns.length - 1] - ns[0]) / 1e6 : 0;
    this.host.unmap();
    this.passes = 0;
    return { ms, motion };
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
    this.host = device.createBuffer({ size, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ });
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
