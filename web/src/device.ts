// What a GPU is and does, as a browser sees it: for the page "This device" of RIFE Kit. Names as in the actions device.describe and device.rates (docs/cli.md).
import { open, PIPELINE, pipeline as compiled, small } from './gpu.js';
import { kernels } from './rates.js';
import type { SpeedTest } from './speed.js';

export interface Facts {
  vendor: string; // browsers tell the vendor and the family, not the name of the GPU or its driver
  architecture: string;
  description: string;
  software: boolean; // no GPU: WebGPU runs on the processor
  fp16: boolean;
  subgroups?: [number, number]; // lanes of the smallest and the largest wave
  timestamps: boolean;
  small_images: boolean; // kernels write images of one and two 16-bit values
  storage_buffers: number; // per kernel
  storage_textures: number;
  group_memory: number; // bytes
  group_lanes: number;
}

export function describe({ info, features, limits }: GPUAdapter): Facts {
  return {
    vendor: info.vendor,
    architecture: info.architecture,
    description: info.description,
    software: info.isFallbackAdapter,
    fp16: features.has('shader-f16'),
    ...(features.has('subgroups') && { subgroups: [info.subgroupMinSize, info.subgroupMaxSize] as [number, number] }),
    timestamps: features.has('timestamp-query'),
    small_images: features.has('texture-formats-tier1'),
    storage_buffers: limits.maxStorageBuffersPerShaderStage,
    storage_textures: limits.maxStorageTexturesPerShaderStage,
    group_memory: limits.maxComputeWorkgroupStorageSize,
    group_lanes: limits.maxComputeInvocationsPerWorkgroup,
  };
}

export interface Rates {
  read_gb_s: number; // memory, 64 MB, on a phone 32; a copy counts both directions
  write_gb_s: number;
  copy_gb_s: number;
  fp16_tflops?: number; // multiply-adds, two operations each
  fp32_tflops: number;
}

const LEAST = 20; // ms of a launch: browsers round times to 0.1 ms, and tell none at all without `timestamp-query`

// speed: warms the GPU up
export async function rates(adapter: GPUAdapter, speed: SpeedTest): Promise<Rates> {
  const wanted: GPUFeatureName[] = ['shader-f16', 'timestamp-query'];
  const { maxComputeInvocationsPerWorkgroup, maxComputeWorkgroupSizeX } = adapter.limits;
  const device = await open(adapter, {
    requiredFeatures: wanted.filter((f) => adapter.features.has(f)),
    requiredLimits: { maxComputeInvocationsPerWorkgroup, maxComputeWorkgroupSizeX },
  });
  const BIG = small() ? 1 << 25 : 1 << 26; // bytes: more than any cache
  const buffer = (size: number, usage: number) => device.createBuffer({ label: 'rates', size, usage: usage | GPUBufferUsage.COPY_DST });
  const [from, to] = [buffer(BIG, GPUBufferUsage.STORAGE), buffer(BIG, GPUBufferUsage.STORAGE)];
  const [args, constants] = [buffer(32, GPUBufferUsage.UNIFORM), buffer(512, GPUBufferUsage.UNIFORM)];
  const noise = new Uint32Array((1 << 20) / 4); // pairs of fp16 between 0.5 and 1, so that no sum grows too large
  for (let i = 0, z = 1; i < noise.length; ++i) noise[i] = 0x38003800 | (((z = (Math.imul(z, 1664525) + 1013904223) >>> 0) >>> 6) & 0x03ff03ff);
  for (let at = 0; at < BIG; at += noise.byteLength) device.queue.writeBuffer(from, at, noise);
  device.queue.writeBuffer(constants, 0, new Float32Array(128).fill(0.75));

  const milliseconds = async (pipeline: GPUComputePipeline, group: GPUBindGroup, groups: number, repeats: number) => {
    const stamps = device.features.has('timestamp-query') ? device.createQuerySet({ type: 'timestamp', count: 2 }) : undefined;
    const encoder = device.createCommandEncoder();
    const pass = encoder.beginComputePass(stamps && { timestampWrites: { querySet: stamps, beginningOfPassWriteIndex: 0, endOfPassWriteIndex: 1 } });
    pass.setPipeline(pipeline);
    pass.setBindGroup(0, group);
    for (let i = 0; i < repeats; ++i) pass.dispatchWorkgroups(groups);
    pass.end();
    const memory = device.createBuffer({ size: 16, usage: GPUBufferUsage.QUERY_RESOLVE | GPUBufferUsage.COPY_SRC });
    const host = device.createBuffer({ size: 16, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ });
    if (stamps) encoder.resolveQuerySet(stamps, 0, 2, memory, 0);
    encoder.copyBufferToBuffer(memory, 0, host, 0, 16);
    const start = performance.now();
    device.queue.submit([encoder.finish()]);
    await host.mapAsync(GPUMapMode.READ);
    const wall = performance.now() - start;
    const [begin, end] = new BigUint64Array(host.getMappedRange());
    for (const o of [stamps, memory, host]) o?.destroy();
    return stamps ? Number(end - begin) / 1e6 : wall;
  };

  let warm = false;
  // work: of one launch of `groups` groups. Returns work per millisecond, the best of some launches that are long enough
  const rate = async (name: string, n: number, m: number, groups: number, work: number): Promise<number> => {
    const { wgsl, bindings } = kernels[device.features.has('shader-f16') ? name : `${name}_fp32_only`];
    const pipeline = await compiled(device, name, wgsl, { layout: 'auto' });
    const all = [from, to, constants, args];
    const entries = Object.keys(bindings).map((b) => ({ binding: Number(b), resource: { buffer: all[Number(b)] } }));
    const group = device.createBindGroup({ layout: pipeline.getBindGroupLayout(0), entries });
    device.queue.writeBuffer(args, 0, new Int32Array([n, m, 0, 0, 0, 0, 0, 0]));
    if (!warm) await speed.times(() => milliseconds(pipeline, group, groups, 1), 0);
    warm = true;
    let repeats = 1;
    let ms = await milliseconds(pipeline, group, groups, repeats);
    while (ms < LEAST && repeats < 4096) {
      repeats = Math.min(4096, Math.ceil(repeats * Math.min(8, (1.3 * LEAST) / Math.max(ms, 0.1))));
      ms = await milliseconds(pipeline, group, groups, repeats);
    }
    for (let i = 0; i < 8; ++i) ms = Math.min(ms, await milliseconds(pipeline, group, groups, repeats));
    return (work * repeats) / ms;
  };
  try {
    const items = BIG / 16;
    const [n, groups] = [256, 64];
    const adds = groups * 256 * n * 128 * 2;
    const fp32 = await rate('probe_mad32_256', n, 0, groups, adds);
    // A browser that cannot compile it computes with 32 bits (rife.ts)
    const refused = (e: Error) => {
      if (e.name !== PIPELINE) throw e;
    };
    const fp16 = device.features.has('shader-f16') && (await rate('probe_mad16_256', n, 0, groups, adds).catch(refused));
    return {
      read_gb_s: (await rate('probe_read', items, 1, items / 8192, BIG)) / 1e6,
      write_gb_s: (await rate('probe_write', items, 0, items / 256, BIG)) / 1e6,
      copy_gb_s: (await rate('probe_copy', items, 0, items / 256, 2 * BIG)) / 1e6,
      ...(fp16 && { fp16_tflops: fp16 / 1e9 }),
      fp32_tflops: fp32 / 1e9,
    };
  } finally {
    device.destroy();
  }
}
