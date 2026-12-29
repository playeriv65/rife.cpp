// Films in HDR10 (PQ) and HLG on a screen with HDR: which of them can be shown so here, their frames as planes with 10 bits, and planes as light on the canvas (web/README.md, "HDR").
// `importExternalTexture`, which reads all other films, has 8 bits and maps HDR to SDR.
import type { Source } from './rife.js';
import { wait } from './wait.js';

export interface Hdr {
  transfer: 'pq' | 'hlg';
  matrix?: Matrix; // what this browser makes RGB of the pictures of decoders in hardware with; not known if it was not needed
}
type Matrix = [kr: number, kb: number];
const BT2020: Matrix = [0.2627, 0.0593];
const MATRICES: Matrix[] = [BT2020, [0.2126, 0.0722], [0.299, 0.114]];

export const BITS = 10; // of our planes, in full range
export const CANVAS = { format: 'rgba16float', colorSpace: 'display-p3', toneMapping: { mode: 'extended' } } as const;

export const highRange = () => matchMedia('(dynamic-range: high)').matches;

// Of the film that a video shows now or next; none where it is SDR, or if screen or browser cannot show it as it is: then it is played as every other film. Only for a screen with HDR it waits for the first picture
export async function hdrOf(video: HTMLVideoElement): Promise<Hdr | undefined> {
  if (!highRange()) return undefined;
  if (video.readyState < HTMLMediaElement.HAVE_CURRENT_DATA) await new Promise((done) => video.addEventListener('loadeddata', done, { once: true }));
  let frame: VideoFrame | undefined;
  try {
    frame = new VideoFrame(video);
    const { primaries, transfer } = frame.colorSpace as { primaries: string | null; transfer: string | null }; // TypeScript's lists lack those of HDR
    const { rotation, flip } = frame as VideoFrame & { rotation?: number; flip?: boolean };
    if (primaries !== 'bt2020' || (transfer !== 'pq' && transfer !== 'hlg') || rotation || flip || !(await glows())) return undefined;
    if (inMemory(frame)) return { transfer };
    const matrix = await (known ??= measured().catch(() => undefined));
    return matrix && { transfer, matrix };
  } catch {
    return undefined; // the page may not read this video, which is told elsewhere
  } finally {
    frame?.close();
  }
}

// Whether a canvas can be brighter than white: a browser that does not know `toneMapping` leaves it out
let extended: Promise<boolean> | undefined;
const glows = () => (extended ??= asked().catch(() => false));
async function asked(): Promise<boolean> {
  const device = await (await navigator.gpu.requestAdapter())!.requestDevice();
  try {
    const context = new OffscreenCanvas(1, 1).getContext('webgpu') as unknown as GPUCanvasContext;
    context.configure({ device, ...CANVAS });
    return context.getConfiguration()?.toneMapping?.mode === 'extended';
  } finally {
    device.destroy();
  }
}

// Decoders in software hand out their planes. Pictures of those in hardware have no planes with 10 bits for pages: WebGL takes them as RGB in fp16
const inMemory = ({ format }: VideoFrame) => /^I420P1[02]$/.test(format ?? '');

const VERTEX = `#version 300 es
void main() { gl_Position = vec4(vec2(gl_VertexID & 1, gl_VertexID >> 1) * 4.0 - 1.0, 0.0, 1.0); }`;
// Y, U and V of 10 bits in the 8 of a canvas: R and G are Y, its upper 8 bits and the 2 below; B has for every 2 x 2 pixels U in the left column and V in the right one, the lower bits in the second row
const PACK = `#version 300 es
precision highp float;
precision highp int;
uniform highp sampler2D film;
uniform vec2 size;
uniform vec2 k;
uniform float rows; // of the canvas, whose first one is the last here
out vec4 packed;
vec3 yuv(vec2 at) {
  vec3 c = clamp(textureLod(film, at / size, 0.0).rgb, 0.0, 1.0);
  float y = dot(c, vec3(k.x, 1.0 - k.x - k.y, k.y));
  return vec3(y, (c.b - y) / (2.0 - 2.0 * k.y) + 0.5, (c.r - y) / (2.0 - 2.0 * k.x) + 0.5);
}
void main() {
  ivec2 p = ivec2(gl_FragCoord.x, rows - gl_FragCoord.y);
  int y = int(yuv(vec2(p) + 0.5).x * 1023.0 + 0.5);
  vec3 middle = yuv(vec2(p & ~1) + 1.0);
  int c = int(((p.x & 1) == 0 ? middle.y : middle.z) * 1023.0 + 0.5);
  packed = vec4(vec3(y >> 2, (y & 3) << 6, (p.y & 1) == 0 ? c >> 2 : (c & 3) << 6) / 255.0, 1.0);
}`;

function gl2(canvas: OffscreenCanvas): WebGL2RenderingContext {
  const gl = canvas.getContext('webgl2', { alpha: false, antialias: false, depth: false });
  if (!gl) throw new Error('This browser has no WebGL 2');
  gl.bindTexture(gl.TEXTURE_2D, gl.createTexture());
  for (const name of [gl.TEXTURE_MIN_FILTER, gl.TEXTURE_MAG_FILTER]) gl.texParameteri(gl.TEXTURE_2D, name, gl.LINEAR);
  for (const name of [gl.TEXTURE_WRAP_S, gl.TEXTURE_WRAP_T]) gl.texParameteri(gl.TEXTURE_2D, name, gl.CLAMP_TO_EDGE);
  gl.pixelStorei(gl.UNPACK_COLORSPACE_CONVERSION_WEBGL, gl.NONE); // the film's own R'G'B', not mapped to anything
  return gl;
}
const upload = (gl: WebGL2RenderingContext, frame: VideoFrame) => gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA16F, gl.RGBA, gl.HALF_FLOAT, frame);

// A film of one picture, HEVC in 10 bits, PQ and BT.2020: 4 x 2 patches of 64 x 64 pixels with these codes of Y, U and V in limited range
const KNOWN =
  'AAAAHGZ0eXBpc29tAAACAGlzb21pc28ybXA0MQAAAy9tb292AAAAbG12aGQAAAAAAAAAAAAAAAAAAAPoAAAAKgABAAABAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAAAEAAAAAAAAAAAAAAAAAAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACAAACfnRyYWsAAABcdGtoZAAAAAMAAAAAAAAAAAAAAAEAAAAAAAAAKgAAAAAAAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAAAEAAAAAAAAAAAAAAAAAAEAAAAABAAAAAIAAAAAAACRlZHRzAAAAHGVsc3QAAAAAAAAAAQAAACoAAAAAAAEAAAAAAfZtZGlhAAAAIG1kaGQAAAAAAAAAAAAAAAAAADAAAAACAFXEAAAAAAAtaGRscgAAAAAAAAAAdmlkZQAAAAAAAAAAAAAAAFZpZGVvSGFuZGxlcgAAAAGhbWluZgAAABR2bWhkAAAAAQAAAAAAAAAAAAAAJGRpbmYAAAAcZHJlZgAAAAAAAAABAAAADHVybCAAAAABAAABYXN0YmwAAAD9c3RzZAAAAAAAAAABAAAA7Wh2YzEAAAAAAAAAAQAAAAAAAAAAAAAAAAAAAAABAACAAEgAAABIAAAAAAAAAAEMTGF2YyBsaWJ4MjY1AAAAAAAAAAAAAAAAAAAAAAAAAAAY//8AAAB5aHZjQwECIAAAAJAAAAAAADzwAPz9+voAAA8DoAABABhAAQwB//8CIAAAAwCQAAADAAADADyVmAmhAAEALEIBAQIgAAADAJAAAAMAAAMAPKAICAgTZZWaSTC5qEiASCAAAAMAIAAAAwMBogABAAdEAcFytGJAAAAACmZpZWwBAAAAABRidHJ0AAAAAAAAh8AAAAAAAAAAGHN0dHMAAAAAAAAAAQAAAAEAAAIAAAAAHHN0c2MAAAAAAAAAAQAAAAEAAAABAAAAAQAAABRzdHN6AAAAAAAAALUAAAABAAAAFHN0Y28AAAAAAAAAAQAAA1sAAAA9dWR0YQAAADVtZXRhAAAAAAAAACFoZGxyAAAAAAAAAABtZGlyYXBwbAAAAAAAAAAAAAAAAAhpbHN0AAAACGZyZWUAAAC9bWRhdAAAALEoAaw3R5GFnMx//3A6eMupd1v0n31PsBWumjF4LUKi//EPBpT2WLt1ZK/Z6VysfXkzm2P4a9llMn2PCCrX3yZ/1WWCM1zH5E2WlugCi2ZAQmrC4/RZherOZo40jUHNlS/NEPaNlv/hCFU397UODzf/RNSk9pfpg26Lmf+D5//0ll+ebf/w4P/oCEhmyjV9FIEUFDwgm6O0H7Dm+x/r81YNtCriTwoaq7zLFX2wQ0Dt0RA=';
export const PATCHES = [
  [152, 512, 512],
  [384, 512, 512],
  [602, 512, 512],
  [820, 512, 512],
  [502, 420, 560],
  [502, 600, 470],
  [502, 470, 640],
  [502, 560, 400],
];
const OFF = 0.006; // a browser that only has 8 bits on this way is right too, and one that maps to SDR is far away

// The matrix that a film's BT.2020 is turned into RGB with, whatever the film says: Chrome 159 on Android takes that of BT.601 for a <video> when it is asked for no conversion of colours, and the right one for a VideoDecoder: so this has to be a <video> too. That can be undone, except for the purest
// colours of BT.2020, which it cuts off; they are 0 to 0.8% of the pixels of our films, and Y is wrong by 1 to 2 codes of 1023 there. None if these pictures come as something else than the codes of the film
let known: Promise<Matrix | undefined> | undefined;
export async function measured(): Promise<Matrix | undefined> {
  const url = URL.createObjectURL(new Blob([Uint8Array.from(atob(KNOWN), (c) => c.charCodeAt(0))], { type: 'video/mp4' }));
  const video = Object.assign(document.createElement('video'), { muted: true, playsInline: true, preload: 'auto' });
  let frame: VideoFrame;
  try {
    await new Promise((done, failed) => {
      video.onloadeddata = done;
      video.onerror = () => failed(new Error(video.error?.message));
      void wait(3000).then(() => failed(new Error('no picture')));
      video.src = url;
    });
    frame = new VideoFrame(video);
  } finally {
    video.removeAttribute('src');
    video.load();
    URL.revokeObjectURL(url);
  }
  const canvas = new OffscreenCanvas(1, 1);
  const gl = gl2(canvas);
  try {
    upload(gl, frame);
    if (!gl.getExtension('EXT_color_buffer_float')) return undefined;
    const texture = gl.getParameter(gl.TEXTURE_BINDING_2D) as WebGLTexture;
    gl.bindFramebuffer(gl.FRAMEBUFFER, gl.createFramebuffer());
    gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, texture, 0);
    const seen = PATCHES.map((_, i) => {
      const rgba = new Float32Array(4);
      gl.readPixels(64 * (i & 3) + 32, 64 * (i >> 2) + 32, 1, 1, gl.RGBA, gl.FLOAT, rgba);
      return rgba;
    });
    return matrixOf(seen);
  } finally {
    frame.close();
    gl.getExtension('WEBGL_lose_context')?.loseContext();
  }
}
export function matrixOf(seen: ArrayLike<number>[]): Matrix | undefined {
  return MATRICES.find(([kr, kb]) =>
    PATCHES.every(([Y, U, V], i) => {
      const [y, u, v] = [(Y - 64) / 876, (U - 512) / 896, (V - 512) / 896];
      const [r, b] = [y + 2 * (1 - kr) * v, y + 2 * (1 - kb) * u];
      return [r, (y - kr * r - kb * b) / (1 - kr - kb), b].every((c, j) => Math.abs(c - seen[i][j]) < OFF);
    }),
  );
}

const TRIANGLE = /* wgsl */ `
@vertex fn whole(@builtin(vertex_index) i : u32) -> @builtin(position) vec4f {
  return vec4f(vec2f(f32(i & 1u), f32(i >> 1u)) * 4.0 - 1.0, 0.0, 1.0);
}
struct Colour { @location(0) u : f32, @location(1) v : f32 }`;
const UNPACK = /* wgsl */ `${TRIANGLE}
@group(0) @binding(0) var film : texture_external;
fn bytes(p : vec2i) -> vec3f { return round(textureLoad(film, p).rgb * 255.0); }
@fragment fn luma(@builtin(position) p : vec4f) -> @location(0) f32 {
  let c = bytes(vec2i(p.xy));
  return c.r * 4.0 + c.g / 64.0;
}
fn code(p : vec2i) -> f32 { return bytes(p).b * 4.0 + bytes(p + vec2i(0, 1)).b / 64.0; }
@fragment fn colour(@builtin(position) p : vec4f) -> Colour {
  let q = 2 * vec2i(p.xy);
  return Colour(code(q), code(q + vec2i(1, 0)));
}`;
// Codes as the decoder has them. Colour lies at the left pixel in them, as HEVC, AV1 and VP9 mean it if nothing is said, and in the middle of 2 x 2 pixels in ours
const TAKE = /* wgsl */ `${TRIANGLE}
struct Film { scale : vec2f, black : f32, luma : f32, grey : f32, colour : f32 }  // pixels of the film per pixel of ours
@group(0) @binding(0) var<uniform> film : Film;
@group(0) @binding(1) var y_plane : texture_2d<u32>;
@group(0) @binding(2) var u_plane : texture_2d<u32>;
@group(0) @binding(3) var v_plane : texture_2d<u32>;
fn between(plane : texture_2d<u32>, at : vec2f) -> f32 {
  let c = vec2i(floor(at));
  let f = at - floor(at);
  let last = vec2i(textureDimensions(plane)) - 1;
  var sum = 0.0;
  for (var i = 0; i < 4; i++) {
    let o = vec2i(i & 1, i >> 1u);
    let w = mix(1.0 - f, f, vec2f(o));
    sum += w.x * w.y * f32(textureLoad(plane, clamp(c + o, vec2i(0), last), 0).x);
  }
  return sum;
}
@fragment fn luma(@builtin(position) p : vec4f) -> @location(0) f32 {
  return clamp((between(y_plane, p.xy * film.scale - 0.5) - film.black) / film.luma, 0.0, 1.0) * 1023.0;
}
@fragment fn colour(@builtin(position) p : vec4f) -> Colour {
  let at = p.xy * film.scale - vec2f(0.25, 0.5);
  let c = clamp((vec2f(between(u_plane, at), between(v_plane, at)) - film.grey) / film.colour + 0.5, vec2f(0.0), vec2f(1.0)) * 1023.0;
  return Colour(c.x, c.y);
}`;

// A frame that has been read: to be used or dropped
export interface Loaded {
  source: Source;
  drop(): void;
}

// Frames of the film, whatever they come as, for the planes of the network
export class Reader {
  private readonly pipelines = new Map<string, GPURenderPipeline>();
  private readonly film: GPUBuffer;
  private codes: GPUTexture[] = [];
  private readonly spare: Uint8Array<ArrayBuffer>[] = [];
  private gl?: WebGL2RenderingContext;

  constructor(
    private readonly device: GPUDevice,
    private readonly width: number, // of our picture
    private readonly height: number,
    private readonly matrix?: Matrix,
  ) {
    this.film = device.createBuffer({ size: 32, usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST });
  }

  // The frame may be closed when this returns
  async read(frame: VideoFrame, texture = !inMemory(frame)): Promise<Loaded> {
    const own = frame.clone();
    try {
      return texture ? this.packed(own) : await this.copied(own);
    } finally {
      own.close();
    }
  }

  private async copied(frame: VideoFrame): Promise<Loaded> {
    const { device, width, height } = this;
    const { width: w, height: h } = frame.visibleRect!;
    const bits = Number(frame.format!.slice(-2));
    const size = frame.allocationSize();
    const full = frame.colorSpace.fullRange;
    if (this.spare[0]?.length !== size) this.spare.length = 0;
    const data = this.spare.pop() ?? new Uint8Array(size);
    const layout = await frame.copyTo(data);
    const drop = () => void this.spare.push(data);
    const source: Source = (encoder, planes) => {
      const most = 2 ** bits - 1;
      const times = 2 ** (bits - 8);
      const range = full ? [0, most, 128 * times, most] : [16 * times, 219 * times, 128 * times, 224 * times];
      device.queue.writeBuffer(this.film, 0, new Float32Array([w / width, h / height, ...range]));
      const sizes = [[w, h], ...[1, 2].map(() => [(w + 1) >> 1, (h + 1) >> 1])];
      if (this.codes[0]?.width !== w || this.codes[0].height !== h) {
        for (const t of this.codes) t.destroy();
        const usage = GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_DST;
        this.codes = sizes.map((size) => device.createTexture({ label: 'codes of the film', size, format: 'r16uint', usage }));
      }
      this.codes.forEach((texture, i) => {
        const { offset, stride: bytesPerRow } = layout[i];
        device.queue.writeTexture({ texture }, data, { offset, bytesPerRow }, sizes[i]);
      });
      drop();
      this.draw(encoder, TAKE, [{ buffer: this.film }, ...this.codes.map((t) => t.createView())], planes);
    };
    return { source, drop };
  }

  private packed(frame: VideoFrame): Loaded {
    const gl = (this.gl ??= this.packer());
    if (gl.isContextLost()) throw new DOMException('WebGL is lost', 'device_failed');
    upload(gl, frame);
    gl.drawArrays(gl.TRIANGLES, 0, 3);
    const packed = new VideoFrame(gl.canvas as OffscreenCanvas, { timestamp: 0 });
    const drop = () => packed.close();
    const source: Source = (encoder, planes) => {
      this.draw(encoder, UNPACK, [this.device.importExternalTexture({ source: packed })], planes);
      queueMicrotask(drop); // after the commands are submitted
    };
    return { source, drop };
  }
  private packer(): WebGL2RenderingContext {
    if (!this.matrix) throw new Error('This film is decoded in another way than at its beginning');
    const { width, height } = this;
    const gl = gl2(new OffscreenCanvas(width + (width & 1), height + (height & 1)));
    const program = gl.createProgram();
    for (const [kind, source] of [
      [gl.VERTEX_SHADER, VERTEX],
      [gl.FRAGMENT_SHADER, PACK],
    ] as const) {
      const shader = gl.createShader(kind)!;
      gl.shaderSource(shader, source);
      gl.compileShader(shader);
      gl.attachShader(program, shader);
    }
    gl.linkProgram(program);
    if (!gl.getProgramParameter(program, gl.LINK_STATUS)) throw new Error(`WebGL: ${gl.getProgramInfoLog(program)}`);
    gl.useProgram(program);
    gl.uniform2f(gl.getUniformLocation(program, 'size'), width, height);
    gl.uniform2f(gl.getUniformLocation(program, 'k'), ...this.matrix);
    gl.uniform1f(gl.getUniformLocation(program, 'rows'), gl.drawingBufferHeight);
    return gl;
  }

  private draw(encoder: GPUCommandEncoder, code: string, resources: GPUBindingResource[], planes: GPUTexture[]): void {
    for (const [entryPoint, targets] of [
      ['luma', planes.slice(0, 1)],
      ['colour', planes.slice(1)],
    ] as const) {
      const pipeline = this.pipeline(code, entryPoint, targets.length);
      const layout = pipeline.getBindGroupLayout(0);
      const used = code === TAKE ? (entryPoint === 'luma' ? [0, 1] : [0, 2, 3]) : [0];
      const pass = encoder.beginRenderPass({ colorAttachments: targets.map((t) => ({ view: t.createView(), storeOp: 'store', loadOp: 'clear' })) });
      pass.setPipeline(pipeline);
      pass.setBindGroup(0, this.device.createBindGroup({ layout, entries: used.map((binding) => ({ binding, resource: resources[binding] })) }));
      pass.draw(3);
      pass.end();
    }
  }
  private pipeline(code: string, entryPoint: string, targets: number): GPURenderPipeline {
    const key = `${code === TAKE} ${entryPoint}`;
    let made = this.pipelines.get(key);
    if (made) return made;
    const module = this.device.createShaderModule({ label: `HDR ${entryPoint}`, code });
    const fragment = { module, entryPoint, targets: Array(targets).fill({ format: 'r16float' }) };
    this.pipelines.set(key, (made = this.device.createRenderPipeline({ label: `HDR ${entryPoint}`, layout: 'auto', vertex: { module }, fragment })));
    return made;
  }
  close(): void {
    this.gl?.getExtension('WEBGL_lose_context')?.loseContext();
  }
}

// The fragment shaders of screen.ts for planes with 10 bits, onto CANVAS. 1 is the white of SDR there, for which HDR has 203 cd/m2 (ITU-R BT.2408), and there is no upper end: the browser fits it to the
// screen. HLG is made for a screen with 1000 cd/m2 (BT.2100: gamma 1.2)
export const show = ({ transfer }: Hdr) => /* wgsl */ `
@vertex fn whole(@builtin(vertex_index) i : u32) -> @builtin(position) vec4f {
  return vec4f(vec2f(f32(i & 1u), f32(i >> 1u)) * 4.0 - 1.0, 0.0, 1.0);
}
const WEIGHTS = vec3f(0.2627, 0.678, 0.0593);
fn pq(c : vec3f) -> vec3f {
  let p = pow(c, vec3f(1.0 / 78.84375));
  return pow(max(p - 0.8359375, vec3f(0.0)) / (18.8515625 - 18.6875 * p), vec3f(1.0 / 0.1593017578125)) * (10000.0 / 203.0);
}
fn hlg(c : vec3f) -> vec3f {
  let scene = select((exp((c - 0.55991073) / 0.17883277) + 0.28466892) / 12.0, c * c / 3.0, c <= vec3f(0.5));
  return scene * pow(max(dot(scene, WEIGHTS), 1e-6), 0.2) * (1000.0 / 203.0);
}
fn light(y : f32, uv : vec2f) -> vec4f {
  let c = uv - 0.5;
  let r = y + 1.4746 * c.y;
  let b = y + 1.8814 * c.x;
  let own = ${transfer}(clamp(vec3f(r, (y - WEIGHTS.r * r - WEIGHTS.b * b) / WEIGHTS.g, b), vec3f(0.0), vec3f(1.0)));
  // From BT.2020 to Display P3; what lies outside of that is below 0
  let p3 = mat3x3f(1.3435783, -0.0652975, 0.0028218, -0.2821797, 1.0757879, -0.0195985, -0.0613986, -0.0104905, 1.0167767) * own;
  let a = abs(p3);
  return vec4f(sign(p3) * select(1.055 * pow(a, vec3f(1.0 / 2.4)) - 0.055, 12.92 * a, a <= vec3f(0.0031308)), 1.0);
}
struct Plane { width : u32, height : u32, at : u32, words : u32 }
@group(0) @binding(0) var<uniform> planes : array<Plane, 3>;
@group(0) @binding(1) var<storage, read> made : array<u32>;
fn code(i : u32, p : vec2i) -> f32 {
  let q = vec2u(clamp(p, vec2i(0), vec2i(i32(planes[i].width), i32(planes[i].height)) - 1));
  return f32((made[planes[i].at + q.y * planes[i].words + q.x / 2u] >> (q.x % 2u * 16u)) & 0xffffu) / 1023.0;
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
  return light(code(0u, vec2i(p.xy)), uv);
}
@group(0) @binding(2) var linear : sampler;
@group(0) @binding(3) var y_plane : texture_2d<f32>;
@group(0) @binding(4) var u_plane : texture_2d<f32>;
@group(0) @binding(5) var v_plane : texture_2d<f32>;
@fragment fn frame(@builtin(position) p : vec4f) -> @location(0) vec4f {
  let at = p.xy / vec2f(textureDimensions(y_plane));
  let uv = vec2f(textureSampleLevel(u_plane, linear, at, 0.0).x, textureSampleLevel(v_plane, linear, at, 0.0).x);
  return light(textureLoad(y_plane, vec2i(p.xy), 0).x / 1023.0, uv / 1023.0);
}`;
