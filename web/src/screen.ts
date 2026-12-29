// Frames of a <video> into the planes of the network, and planes onto a canvas. Planes are Y, U, V of BT.709 in full range, colour in the middle of 2 x 2 pixels.
import { refused } from './gpu.js';
import { CANVAS, Reader, show, type Hdr, type Loaded } from './hdr.js';
import type { Rife, Source } from './rife.js';

export const VERTEX = /* wgsl */ `
@vertex fn whole(@builtin(vertex_index) i : u32) -> @builtin(position) vec4f {
  return vec4f(vec2f(f32(i & 1u), f32(i >> 1u)) * 4.0 - 1.0, 0.0, 1.0);
}`;
const PLANES = /* wgsl */ `${VERTEX}
@group(0) @binding(0) var video : texture_external;
@group(0) @binding(1) var linear : sampler;
@group(0) @binding(2) var<uniform> size : vec4f;  // of the frame
fn yuv(at : vec2f) -> vec3f {
  let c = textureSampleBaseClampToEdge(video, linear, at / size.xy).rgb;
  let y = dot(c, vec3f(0.2126, 0.7152, 0.0722));
  return vec3f(y, (c.b - y) / 1.8556 + 128.0 / 255.0, (c.r - y) / 1.5748 + 128.0 / 255.0);
}
@fragment fn luma(@builtin(position) p : vec4f) -> @location(0) f32 { return yuv(p.xy).x; }
struct Colour { @location(0) u : f32, @location(1) v : f32 }
@fragment fn colour(@builtin(position) p : vec4f) -> Colour {
  let c = yuv(p.xy * 2.0);
  return Colour(c.y, c.z);
}`;
// The planes that the network has made: `code` is one sample of them
export const MADE = /* wgsl */ `
struct Plane { width : u32, height : u32, at : u32, words : u32 }
@group(0) @binding(0) var<uniform> planes : array<Plane, 3>;
@group(0) @binding(1) var<storage, read> made : array<u32>;
fn code(i : u32, p : vec2i) -> f32 {
  let q = vec2u(clamp(p, vec2i(0), vec2i(i32(planes[i].width), i32(planes[i].height)) - 1));
  return f32((made[planes[i].at + q.y * planes[i].words + q.x / 4u] >> (q.x % 4u * 8u)) & 255u) / 255.0;
}`;
const SHOW = /* wgsl */ `${VERTEX}${MADE}
fn rgb(y : f32, uv : vec2f) -> vec4f {
  let c = uv - 128.0 / 255.0;
  let r = y + 1.5748 * c.y;
  let b = y + 1.8556 * c.x;
  return vec4f(r, (y - 0.2126 * r - 0.0722 * b) / 0.7152, b, 1.0);
}
@fragment fn new_frame(@builtin(position) p : vec4f) -> @location(0) vec4f {
  let at = p.xy * 0.5 - 0.5;
  let c = vec2i(floor(at));
  let f = at - floor(at);
  var uv = vec2f(0.0);
  for (var i = 0; i < 4; i++) {
    let o = vec2i(i & 1, i >> 1u);
    let w = mix(1.0 - f, f, vec2f(o));
    uv += w.x * w.y * vec2f(code(1u, c + o), code(2u, c + o));
  }
  return rgb(code(0u, vec2i(p.xy)), uv);
}
@group(0) @binding(2) var linear : sampler;
@group(0) @binding(3) var y_plane : texture_2d<f32>;
@group(0) @binding(4) var u_plane : texture_2d<f32>;
@group(0) @binding(5) var v_plane : texture_2d<f32>;
@fragment fn frame(@builtin(position) p : vec4f) -> @location(0) vec4f {
  let at = p.xy / vec2f(textureDimensions(y_plane));
  return rgb(textureLoad(y_plane, vec2i(p.xy), 0).x, vec2f(textureSampleLevel(u_plane, linear, at, 0.0).x, textureSampleLevel(v_plane, linear, at, 0.0).x));
}`;

export class Screen {
  private readonly linear: GPUSampler;
  private readonly size: GPUBuffer;
  private readonly context: GPUCanvasContext;
  private readonly luma: GPURenderPipeline;
  private readonly colour: GPURenderPipeline;
  private readonly made: GPURenderPipeline;
  private readonly given: GPURenderPipeline;
  private readonly fromOutput: GPUBindGroup;
  private readonly spare: GPUTexture[][] = [];
  private readonly reader?: Reader; // of a film in HDR

  constructor(
    private readonly rife: Rife,
    canvas: HTMLCanvasElement | OffscreenCanvas,
    failed: (e: Error) => void,
    private readonly hdr?: Hdr,
  ) {
    const { device, planes } = rife;
    [canvas.width, canvas.height] = [planes[0].width, planes[0].height];
    this.context = canvas.getContext('webgpu') as GPUCanvasContext;
    const { format } = this.kind;
    this.opaque(true);
    this.linear = device.createSampler({ magFilter: 'linear', minFilter: 'linear' });
    const uniform = (values: number[], T: typeof Float32Array | typeof Uint32Array) => {
      const buffer = device.createBuffer({ size: 4 * values.length, usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST });
      device.queue.writeBuffer(buffer, 0, new T(values));
      return buffer;
    };
    this.size = uniform([planes[0].width, planes[0].height, 0, 0], Float32Array);
    const layout = uniform(
      planes.flatMap((p) => [p.width, p.height, p.at, p.words]),
      Uint32Array,
    );
    const pipeline = (code: string, entryPoint: string, formats: GPUTextureFormat[]) => {
      device.pushErrorScope('validation');
      const module = device.createShaderModule({ label: entryPoint, code });
      const made = device.createRenderPipeline({
        label: entryPoint,
        layout: 'auto',
        vertex: { module },
        fragment: { module, entryPoint, targets: formats.map((f) => ({ format: f })) },
      });
      void device.popErrorScope().then(
        async (e) => e && failed(await refused(entryPoint, module, 'validation', [e])),
        () => {}, // the device is gone, which it says itself
      );
      return made;
    };
    this.luma = pipeline(PLANES, 'luma', ['r8unorm']);
    this.colour = pipeline(PLANES, 'colour', ['r8unorm', 'r8unorm']);
    const shown = hdr ? show(hdr) : SHOW;
    this.made = pipeline(shown, 'new_frame', [format]);
    this.given = pipeline(shown, 'frame', [format]);
    if (hdr) this.reader = new Reader(device, planes[0].width, planes[0].height, hdr.matrix);
    const entries = [layout, rife.output].map((buffer, binding) => ({ binding, resource: { buffer } }));
    this.fromOutput = device.createBindGroup({ layout: this.made.getBindGroupLayout(0), entries });
  }

  private get kind(): Pick<GPUCanvasConfiguration, 'format' | 'colorSpace' | 'toneMapping'> {
    return this.hdr ? CANVAS : { format: navigator.gpu.getPreferredCanvasFormat() };
  }
  // Without it the canvas shows nothing of its own, and what lies below it is seen
  opaque(on: boolean): void {
    const { device } = this.rife;
    this.context.configure({ device, ...this.kind, alphaMode: on ? 'opaque' : 'premultiplied' });
    if (on) return;
    const encoder = device.createCommandEncoder();
    const view = this.context.getCurrentTexture().createView();
    encoder.beginRenderPass({ colorAttachments: [{ view, loadOp: 'clear', storeOp: 'store' }] }).end();
    device.queue.submit([encoder.finish()]);
  }

  // A Source for Rife.take. The video's frame is read when the commands run, so it may be closed after they are submitted
  read(encoder: GPUCommandEncoder, frame: VideoFrame | HTMLVideoElement, planes: GPUTexture[]): void {
    const { device } = this.rife;
    const video = device.importExternalTexture({ source: frame });
    const draw = (pipeline: GPURenderPipeline, targets: GPUTexture[]) => {
      const entries = [video, this.linear, { buffer: this.size }].map((resource, binding) => ({ binding, resource }));
      this.draw(encoder, pipeline, device.createBindGroup({ layout: pipeline.getBindGroupLayout(0), entries }), targets);
    };
    draw(this.luma, planes.slice(0, 1));
    draw(this.colour, planes.slice(1));
  }

  // The same for a film in HDR; the frame may be closed when this returns
  load(frame: VideoFrame): Promise<Loaded> {
    return this.reader!.read(frame);
  }

  // The same for later: the planes on the GPU, because a VideoFrame would keep one of the few pictures of the decoder. `free` gives them back
  keep(source: Source): GPUTexture[] {
    const { device, planes } = this.rife;
    const usage = GPUTextureUsage.RENDER_ATTACHMENT | GPUTextureUsage.COPY_SRC;
    const kept =
      this.spare.pop() ??
      planes.map(({ width, height }) =>
        device.createTexture({ label: 'frame that waits for the sound', size: [width, height], format: this.hdr ? 'r16float' : 'r8unorm', usage }),
      );
    const encoder = device.createCommandEncoder();
    source(encoder, kept);
    device.queue.submit([encoder.finish()]);
    return kept;
  }
  free(kept: GPUTexture[]): void {
    this.spare.push(kept);
  }

  // What the last call of `interpolate` has made
  showOutput(encoder: GPUCommandEncoder): void {
    this.draw(encoder, this.made, this.fromOutput, [this.context.getCurrentTexture()]);
  }
  // A frame that the network still holds
  showFrame(planes: GPUTexture[]): void {
    const { device } = this.rife;
    const encoder = device.createCommandEncoder();
    const entries = [this.linear, ...planes.map((p) => p.createView())].map((resource, i) => ({ binding: 2 + i, resource }));
    this.draw(encoder, this.given, device.createBindGroup({ layout: this.given.getBindGroupLayout(0), entries }), [this.context.getCurrentTexture()]);
    device.queue.submit([encoder.finish()]);
  }

  close(): void {
    this.reader?.close();
  }

  private draw(encoder: GPUCommandEncoder, pipeline: GPURenderPipeline, group: GPUBindGroup, targets: GPUTexture[]): void {
    const pass = encoder.beginRenderPass({
      colorAttachments: targets.map((t) => ({ view: t.createView(), storeOp: 'store', loadOp: 'clear' })),
    });
    pass.setPipeline(pipeline);
    pass.setBindGroup(0, group);
    pass.draw(3);
    pass.end();
  }
}
