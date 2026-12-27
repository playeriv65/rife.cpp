// Where the lanes of a group share their sums: in the memory of the group, or in a buffer where every group has a place. WebKit sets the memory to zero before each
// group, one element after the other (GlobalVariableRewriter.cpp in Source/WebGPU/WGSL), and every group pays for that; elsewhere the memory is the faster one.
// The same work in both forms tells, in turns, so that a GPU that wakes up treats both alike.
import { pipeline } from './gpu.js';

export interface Sharing {
  group_memory_ns: number; // a group of 128 lanes writes 8 KB and reads what its other lanes wrote
  group_buffer_ns: number;
  shared_in: 'memory' | 'buffer';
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

const LEAST = 3; // ms of the faster form: Safari rounds times to 1 ms
let found: Promise<Sharing> | undefined; // a page has one GPU
// before: what was found out at an earlier time, so that nothing is measured now; none: it is measured again
export const know = (before?: Sharing) => void (found = before && Promise.resolve(before));
export const sharing = (device: GPUDevice): Promise<Sharing> =>
  (found ??= measure(device).catch((e) => {
    found = undefined;
    throw e;
  }));

async function measure(device: GPUDevice): Promise<Sharing> {
  const buffer = device.createBuffer({ label: 'sharing', size: GROUPS * VALUES * 16, usage: GPUBufferUsage.STORAGE });
  try {
    const form = async (name: keyof typeof FORMS) => {
      const made = await pipeline(device, `sharing ${name}`, FORMS[name], { layout: 'auto' });
      const group = device.createBindGroup({ layout: made.getBindGroupLayout(0), entries: [{ binding: 0, resource: { buffer } }] });
      return async (times: number) => {
        const encoder = device.createCommandEncoder();
        const pass = encoder.beginComputePass();
        pass.setPipeline(made);
        pass.setBindGroup(0, group);
        for (let i = 0; i < times; ++i) pass.dispatchWorkgroups(GROUPS);
        pass.end();
        const start = performance.now();
        device.queue.submit([encoder.finish()]);
        await device.queue.onSubmittedWorkDone();
        return performance.now() - start;
      };
    };
    const [memory, inBuffer] = await Promise.all([form('memory'), form('buffer')]);
    const turn = async (times: number) => [await memory(times), await inBuffer(times)];
    let times = 4;
    while (Math.min(...(await turn(times))) < LEAST && times < 1024) times *= 2;
    const turns = [await turn(times), await turn(times), await turn(times)];
    const least = [0, 1].map((form) => (1e6 * Math.min(...turns.map((ms) => ms[form]))) / (times * GROUPS));
    const [group_memory_ns, group_buffer_ns] = least;
    return { group_memory_ns, group_buffer_ns, shared_in: group_buffer_ns < 0.8 * group_memory_ns ? 'buffer' : 'memory' };
  } finally {
    buffer.destroy();
  }
}
