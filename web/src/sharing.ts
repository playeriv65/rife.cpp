// Where the lanes of a group share their sums: in the memory of the group, or in a buffer where every group has a place. WebKit sets the memory to zero before each
// group, one element after the other (GlobalVariableRewriter.cpp in Source/WebGPU/WGSL), and every group pays for that; elsewhere the memory is the faster one.
// And where the large maps of the encoder and of the last block lie: in buffers, or in images with the filters in uniform buffers (planes.slang), which is what GPUs of
// phones read fast. Where the sums lie changes no byte of a picture. The images do, by rounding: 63.8 dB between both, at most 2 of 255 (web/README.md).
// The same work in both forms tells, in turns, so that a GPU that wakes up treats both alike.
import { pipeline } from './gpu.js';
import { kernels } from './kernels.js';

export interface Sharing {
  group_memory_ns: number; // a group of 128 lanes writes 8 KB and reads what its other lanes wrote
  group_buffer_ns: number;
  shared_in: 'memory' | 'buffer';
  map_buffers_ms: number; // a layer of the encoder with a map of 384 x 640 places
  map_images_ms: number;
  maps_in: 'buffers' | 'images';
}

const [LANES, VALUES, GROUPS] = [128, 512, 512];
const code = (memory: string, at: string) => `
@group(0) @binding(0) var<storage, read_write> places : array<vec4<f32>>;
${memory}
@compute @workgroup_size(${LANES})
fn main(@builtin(workgroup_id) group : vec3<u32>, @builtin(local_invocation_index) lane : u32) {
  let place = group.x * ${VALUES}u;
  for (var i = lane; i < ${VALUES}u; i += ${LANES}u) { ${at}[OF + i] = vec4<f32>(f32(place + i)); }
  storageBarrier();
  workgroupBarrier();
  var sum = vec4<f32>();
  for (var i = lane; i < ${VALUES}u; i += ${LANES}u) { sum += ${at}[OF + (i ^ 1u)]; }
  if (sum.x < 0.0) { places[place + lane] = sum; }
}`;
const FORMS = {
  memory: code(`var<workgroup> shared_values : array<vec4<f32>, ${VALUES}>;`, 'shared_values').replaceAll('OF + ', ''),
  buffer: code('', 'places').replaceAll('OF', 'place'),
};

// One layer of the encoder, 16 channels to 16, as network.cpp launches it in both forms; the filters are zero
const [LINES, COLUMNS] = [384, 640];
type Run = (pass: GPUComputePassEncoder) => void;
async function layers(device: GPUDevice, kept: { destroy(): void }[]): Promise<Run[]> {
  const buffer = (size: number, usage: number, data?: Int32Array<ArrayBuffer>) => {
    const made = device.createBuffer({ label: 'sharing', size, usage: usage | GPUBufferUsage.COPY_DST });
    if (data) device.queue.writeBuffer(made, 0, data);
    kept.push(made);
    return made;
  };
  const all = await kernels();
  const compiled = (name: string, values: number[] = []) => {
    const form = device.features.has('shader-f16') ? name : `${name}_fp32_only`;
    const { wgsl, constants } = all[form];
    return pipeline(device, form, wgsl, { layout: 'auto', constants: Object.fromEntries(constants.map((i) => [i, values[i]])) });
  };
  const bound = (made: GPUComputePipeline, resources: Record<number, GPUBindingResource>) =>
    device.createBindGroup({
      layout: made.getBindGroupLayout(0),
      entries: Object.entries(resources).map(([slot, resource]) => ({ binding: Number(slot), resource })),
    });

  const pitch = COLUMNS + 1; // a margin of one place
  const base = pitch + 1;
  const plane = Math.ceil((LINES * pitch + 2 * base + 128) / 64) * 64;
  const conv = new Int32Array(64); // ConvArgs of args.h
  conv.set([-1, 1, -pitch, pitch]);
  conv.set([LINES, COLUMNS, pitch, base, plane, 16, 9, 2], 10);
  conv.set([base, pitch, 0, plane], 18);
  const { STORAGE, UNIFORM } = GPUBufferUsage;
  const [plain, planes] = await Promise.all([compiled('plain_lrelu', [2, 32, 32, 1, 1, 1, 1]), compiled('enc_conv_8')]);
  const [from, to] = [buffer(32 * plane, STORAGE), buffer(32 * plane, STORAGE)];
  const inBuffers = bound(plain, {
    0: { buffer: from },
    1: { buffer: buffer(2 * 18 * 128, STORAGE) },
    2: { buffer: buffer(64, STORAGE) },
    3: { buffer: to },
    7: { buffer: buffer(256, UNIFORM, conv) },
  });

  const image = () => {
    const size = [2 * (COLUMNS + 2), LINES + 2];
    const made = device.createTexture({
      label: 'sharing',
      size,
      format: 'rgba32uint',
      usage: GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.STORAGE_BINDING,
    });
    kept.push(made);
    return made.createView();
  };
  const [read, written] = [image(), image()];
  const parts = [0, 1].map((part) =>
    bound(planes, {
      0: read,
      1: written,
      2: { buffer: buffer(9 * 4 * 2 * 64 + 32 + 16, UNIFORM) }, // weights, bias and activation
      3: { buffer: buffer(32, UNIFORM, new Int32Array([LINES, COLUMNS, 0, COLUMNS + 2, COLUMNS + 2, part, 0, 0])) }, // PlaneArgs
    }),
  );
  return [
    (pass) => {
      pass.setPipeline(plain);
      pass.setBindGroup(0, inBuffers);
      pass.dispatchWorkgroups(COLUMNS / 32, LINES / 4, 2);
    },
    (pass) => {
      pass.setPipeline(planes);
      for (const part of parts) {
        pass.setBindGroup(0, part);
        pass.dispatchWorkgroups(COLUMNS / 16, LINES / 8);
      }
    },
  ];
}

const LEAST = 3; // ms of the faster form: Safari rounds times to 1 ms
let found: Promise<Sharing> | undefined; // a page has one GPU
// before: what was found out at an earlier time, so that nothing is measured now; none: it is measured again
export const know = (before?: Sharing) => void (found = before?.maps_in && Promise.resolve(before)); // that of an older version says less
export const sharing = (device: GPUDevice): Promise<Sharing> =>
  (found ??= measure(device).catch((e) => {
    found = undefined;
    throw e;
  }));

// ms of each of two forms of the same work
async function compared(device: GPUDevice, forms: Run[]): Promise<number[]> {
  const run = async (form: Run, times: number) => {
    const encoder = device.createCommandEncoder();
    const pass = encoder.beginComputePass();
    for (let i = 0; i < times; ++i) form(pass);
    pass.end();
    const start = performance.now();
    device.queue.submit([encoder.finish()]);
    await device.queue.onSubmittedWorkDone();
    return performance.now() - start;
  };
  const turn = async (times: number) => [await run(forms[0], times), await run(forms[1], times)];
  let times = 4;
  while (Math.min(...(await turn(times))) < LEAST && times < 1024) times *= 2;
  const turns = [await turn(times), await turn(times), await turn(times)];
  return [0, 1].map((form) => Math.min(...turns.map((ms) => ms[form])) / times);
}

async function measure(device: GPUDevice): Promise<Sharing> {
  const kept: { destroy(): void }[] = [];
  try {
    const buffer = device.createBuffer({ label: 'sharing', size: GROUPS * VALUES * 16, usage: GPUBufferUsage.STORAGE });
    kept.push(buffer);
    const form = async (name: keyof typeof FORMS): Promise<Run> => {
      const made = await pipeline(device, `sharing ${name}`, FORMS[name], { layout: 'auto' });
      const group = device.createBindGroup({ layout: made.getBindGroupLayout(0), entries: [{ binding: 0, resource: { buffer } }] });
      return (pass) => {
        pass.setPipeline(made);
        pass.setBindGroup(0, group);
        pass.dispatchWorkgroups(GROUPS);
      };
    };
    const [sums, maps] = await Promise.all([Promise.all([form('memory'), form('buffer')]), layers(device, kept)]);
    const [group_memory_ns, group_buffer_ns] = (await compared(device, sums)).map((ms) => (1e6 * ms) / GROUPS);
    const [map_buffers_ms, map_images_ms] = await compared(device, maps);
    return {
      group_memory_ns,
      group_buffer_ns,
      shared_in: group_buffer_ns < 0.8 * group_memory_ns ? 'buffer' : 'memory',
      map_buffers_ms,
      map_images_ms,
      maps_in: map_images_ms < 0.8 * map_buffers_ms ? 'images' : 'buffers',
    };
  } finally {
    for (const one of kept) one.destroy();
  }
}
