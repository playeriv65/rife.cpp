// The pictures between two pictures, as a web page has them: what the package for npm offers of the network (index.ts). Comments with two stars get into its declarations
import { causeOf, open } from './gpu.js';
import { NewRate, Shown, value } from './new_rate.js';
import { needs, Rife, type Frame, type Source } from './rife.js';
import { MADE, VERTEX } from './screen.js';

/** A texture has to be on the device of the Interpolator, with TEXTURE_BINDING, and in a format whose values are the codes of sRGB: rgba8unorm, not rgba8unorm-srgb */
export type Picture = GPUCopyExternalImageSource | GPUTexture;
/** A canvas gets the size of the pictures; a texture has to have it, with RENDER_ATTACHMENT */
export type Target = HTMLCanvasElement | OffscreenCanvas | GPUTexture;

export interface InterpolatorOptions {
  /** a file rife-*.gguf, see `load` */
  model: ArrayBuffer;
  /** of all pictures */
  width: number;
  height: number;
  /** how much is computed: `smooth` (the fastest), `balanced`, `quality` (if not said) or a name of `levels` */
  level?: string;
  /** your own one, made with what `needs` asks for; if not said, one is opened, and `close` closes it */
  device?: GPUDevice;
}

const READ = /* wgsl */ `${VERTEX}
struct Colours { @location(0) r : f32, @location(1) g : f32, @location(2) b : f32 }
@group(0) @binding(0) var picture : texture_2d<f32>;
@fragment fn read(@builtin(position) p : vec4f) -> Colours {
  let c = textureLoad(picture, vec2i(p.xy), 0);
  return Colours(c.r, c.g, c.b);
}`;
const WRITE = /* wgsl */ `${VERTEX}${MADE}
@fragment fn write(@builtin(position) p : vec4f) -> @location(0) vec4f {
  let at = vec2i(p.xy);
  return vec4f(code(0u, at), code(1u, at), code(2u, at), 1.0);
}`;
/** How the frames of a film are timed, as its file says */
export interface FilmTimes {
  /** frames per second, the mean if they last differently long: `24`, `'24000/1001'` */
  fps: number | string;
  /** seconds to which the file rounds the times: `0.001` in WebM and Matroska. If not said, a microsecond, which is what a timestamp can say */
  precision?: number;
}

const FORMAT = 'rgba8unorm';
const OUTPUTS = 4; // of `frames` on their way

function sizeOf(picture: Picture): [number, number] {
  if ('displayWidth' in picture) return [picture.displayWidth, picture.displayHeight];
  if ('videoWidth' in picture) return [picture.videoWidth, picture.videoHeight];
  if ('naturalWidth' in picture) return [picture.naturalWidth, picture.naturalHeight];
  return [picture.width, picture.height];
}

export class Interpolator {
  private readonly reads: GPURenderPipeline;
  private readonly writes = new Map<GPUTextureFormat, GPURenderPipeline>();
  private readonly layout: GPUBuffer; // of the planes in `Rife.output`
  private readonly known = new WeakMap<object, number>(); // pictures that never change
  private readonly canvases = new WeakMap<HTMLCanvasElement | OffscreenCanvas, GPUCanvasContext>();
  private readonly bitmaps: OffscreenCanvas;
  private readonly spare: GPUTexture[] = []; // of a picture; a film needs no more of them than are in use at a time
  private next = 1; // number of the next picture

  private constructor(
    private readonly rife: Rife,
    private readonly level: number,
    private readonly owned: boolean, // the device
    private readonly plan: WebAssembly.Module,
  ) {
    const { device, planes } = rife;
    this.reads = this.pipeline('read', READ, ['r8unorm', 'r8unorm', 'r8unorm']);
    const values = new Uint32Array(planes.flatMap((p) => [p.width, p.height, p.at, p.words]));
    this.layout = device.createBuffer({ size: values.byteLength, usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST });
    device.queue.writeBuffer(this.layout, 0, values);
    this.bitmaps = new OffscreenCanvas(planes[0].width, planes[0].height);
  }

  // Compiles the network, which takes some seconds the first time
  static async open({
    model,
    plan,
    width,
    height,
    level = 'quality',
    device: given,
  }: InterpolatorOptions & { plan: WebAssembly.Module }): Promise<Interpolator> {
    const adapter = given ? undefined : await navigator.gpu?.requestAdapter({ powerPreference: 'high-performance' });
    if (!given && !adapter) throw new DOMException('This browser has no WebGPU', 'NotSupportedError');
    const device = given ?? (await open(adapter!, needs(adapter!)));
    try {
      const rife = await Rife.open(device, { model, plan, video: { width, height, rgb: true }, fullRange: true, realtime: false });
      const wish = rife.find(level).level;
      await rife.prepare(wish);
      return new Interpolator(rife, wish, !given, plan);
    } catch (e) {
      const cause = await causeOf(device, e);
      if (!given) device.destroy();
      throw cause;
    }
  }

  get device(): GPUDevice {
    return this.rife.device;
  }
  /** from the fastest one on */
  get levels(): string[] {
    return this.rife.levels.map(({ name }) => name);
  }

  /**
   * The picture at the time t between `from` (0) and `to` (1), as a new ImageBitmap or on `target`. Both have to stay as they are until it is there. An ImageBitmap or VideoFrame that comes
   * again is not read again; every other picture is, as it may have changed. Transparency is left out. `outputs`: how many new pictures there will be between the two, if
   * you know: a single one is computed for its own time, several share work
   */
  async interpolate(from: Picture, to: Picture, t: number, target?: undefined, outputs?: number): Promise<ImageBitmap>;
  async interpolate(from: Picture, to: Picture, t: number, target: Target, outputs?: number): Promise<void>;
  async interpolate(from: Picture, to: Picture, t: number, target?: Target, outputs = 0): Promise<ImageBitmap | void> {
    if (!(t > 0 && t < 1)) throw new RangeError(`t is ${t} and not between 0 and 1`);
    const { device } = this;
    const own: GPUTexture[] = [];
    try {
      const made = target ?? this.texture(own);
      await this.rife.interpolate(this.frame(from, own), this.frame(to, own), t, this.level, (encoder) => this.write(encoder, made), undefined, outputs);
      return target ? undefined : this.bitmap(made as GPUTexture);
    } catch (e) {
      throw await causeOf(device, e);
    } finally {
      this.spare.push(...own);
    }
  }

  /**
   * A film or an animation with another number of frames per second: `60`, `'24000/1001'`, or `'2x'` as many as `source` has. Frames of the input come in the order of their timestamps; they are read one ahead,
   * and closed here. Close each new one. Across a cut the frame before it stays. Leaving the loop, or `return()`, ends the input too
   */
  async *frames(input: AsyncIterable<VideoFrame>, { fps, source }: { fps: number | string; source: FilmTimes }): AsyncGenerator<VideoFrame, void, undefined> {
    const from = input[Symbol.asyncIterator]();
    const open = new Set<VideoFrame>(); // of the input
    let last = -Infinity; // timestamp, in microseconds as all here
    let over = false;
    const read = async () => {
      const { value: frame, done } = await from.next();
      if (done) return undefined;
      if (over) return void frame.close();
      open.add(frame);
      if (frame.timestamp <= last) throw new RangeError(`the frame at ${frame.timestamp} comes after that at ${last}`);
      last = frame.timestamp;
      const own: GPUTexture[] = [];
      try {
        await this.rife.take(this.frame(frame, own), this.level);
      } finally {
        this.spare.push(...own);
      }
      return frame;
    };
    const coming: ReturnType<typeof read>[] = [];
    const ask = () => coming[coming.push(read()) - 1].catch(() => {}); // whoever waits for it hears of a failure
    const waiting: Promise<VideoFrame>[] = [];
    try {
      const rates = await NewRate.open(this.plan);
      const one = { num: 1, den: 1 };
      const own = rates.rate(`${source.fps}`, { fps: one, grid: one }).rate;
      const { rate } = rates.rate(`${fps}`, { fps: own, grid: own });
      void ask();
      const first = await coming[0];
      if (!first) return;
      rates.begin({ fps: own, grid: own, tick: Math.max(source.precision ?? 0, 1e-6) }, rate, 1);
      const step = 1e6 / value(rate);
      const start = first.timestamp;
      // All of them are ImageBitmaps first: an encoder would make other colours of a frame of the decoder than of ours
      const made = async (n: number, picture: Promise<ImageBitmap>) => {
        const bitmap = await picture;
        const frame = new VideoFrame(bitmap, { timestamp: Math.round(start + n * step), duration: Math.round(step) });
        bitmap.close();
        return frame;
      };
      let [a, b]: (VideoFrame | undefined)[] = [];
      for (let n = 0; ; ++n) {
        while (rates.wants(n)) {
          while (waiting.length) yield await waiting.shift()!; // the network holds three frames: these two and the one that comes
          if (a) (a.close(), open.delete(a));
          [a, b] = [b, await coming.shift()];
          if (b) rates.add(b.timestamp / 1e6);
          else rates.end();
          if (b && !coming.length) void ask();
        }
        const t = rates.at(n);
        if (t === undefined) break;
        const near = rates.shown(t);
        const what = near === Shown.New && this.rife.change(this.numberOf(a!), this.numberOf(b!)) !== 'follows' ? Shown.First : near;
        waiting.push(
          made(n, what === Shown.New ? this.interpolate(a!, b!, t, undefined, rates.beside(n)) : createImageBitmap((what === Shown.First ? a : b)!)),
        );
        waiting.at(-1)!.catch(() => {});
        if (waiting.length > OUTPUTS) yield await waiting.shift()!;
      }
      while (waiting.length) yield await waiting.shift()!;
    } catch (e) {
      throw await causeOf(this.device, e);
    } finally {
      over = true;
      for (const one of await Promise.allSettled(waiting)) if (one.status === 'fulfilled') one.value.close();
      for (const frame of open) frame.close();
      await from.return?.();
    }
  }

  close(): void {
    this.layout.destroy();
    for (const texture of this.spare) texture.destroy();
    this.rife.destroy();
    if (this.owned) this.device.destroy();
  }

  // own: gets it too; whoever has them gives them back to `spare`
  private texture(own: GPUTexture[]): GPUTexture {
    const { width, height } = this.rife.planes[0];
    const { COPY_SRC, COPY_DST, TEXTURE_BINDING, RENDER_ATTACHMENT } = GPUTextureUsage;
    const usage = COPY_SRC | COPY_DST | TEXTURE_BINDING | RENDER_ATTACHMENT;
    const made = this.spare.pop() ?? this.device.createTexture({ label: 'picture', size: [width, height], format: FORMAT, usage });
    own.push(made);
    return made;
  }
  // own: gets the textures that are made for it when it is read
  private frame(picture: Picture, own: GPUTexture[]): Frame {
    const source: Source = (encoder, planes) => {
      let from = picture;
      if (!(from instanceof GPUTexture)) {
        from = this.texture(own);
        this.device.queue.copyExternalImageToTexture({ source: picture as GPUCopyExternalImageSource }, { texture: from }, [from.width, from.height]);
      }
      this.draw(encoder, this.reads, [from.createView()], planes);
    };
    return { id: this.numberOf(picture), source };
  }
  private numberOf(picture: Picture): number {
    const { width, height } = this.rife.planes[0];
    const size = sizeOf(picture);
    if (size[0] !== width || size[1] !== height) throw new RangeError(`the picture is ${size.join(' x ')} and not ${width} x ${height}`);
    if (!(picture instanceof ImageBitmap || picture instanceof VideoFrame)) return this.next++;
    const id = this.known.get(picture) ?? this.next++;
    this.known.set(picture, id);
    return id;
  }

  private write(encoder: GPUCommandEncoder, target: Target): void {
    const to = target instanceof GPUTexture ? target : this.contextOf(target, navigator.gpu.getPreferredCanvasFormat()).getCurrentTexture();
    let pipeline = this.writes.get(to.format);
    if (!pipeline) this.writes.set(to.format, (pipeline = this.pipeline('write', WRITE, [to.format])));
    this.draw(encoder, pipeline, [{ buffer: this.layout }, { buffer: this.rife.output }], [to]);
  }
  private bitmap(made: GPUTexture): ImageBitmap {
    const encoder = this.device.createCommandEncoder();
    encoder.copyTextureToTexture({ texture: made }, { texture: this.contextOf(this.bitmaps, FORMAT).getCurrentTexture() }, [made.width, made.height]);
    this.device.queue.submit([encoder.finish()]);
    return this.bitmaps.transferToImageBitmap();
  }
  private contextOf(canvas: HTMLCanvasElement | OffscreenCanvas, format: GPUTextureFormat): GPUCanvasContext {
    const { width, height } = this.rife.planes[0];
    if (canvas.width !== width || canvas.height !== height) [canvas.width, canvas.height] = [width, height];
    const known = this.canvases.get(canvas);
    if (known) return known;
    const context = canvas.getContext('webgpu') as GPUCanvasContext | null;
    if (!context) throw new DOMException('the canvas is in use for something else than WebGPU', 'InvalidStateError');
    context.configure({ device: this.device, format, usage: GPUTextureUsage.RENDER_ATTACHMENT | GPUTextureUsage.COPY_DST, alphaMode: 'opaque' });
    this.canvases.set(canvas, context);
    return context;
  }

  private pipeline(entryPoint: string, code: string, formats: GPUTextureFormat[]): GPURenderPipeline {
    const module = this.device.createShaderModule({ label: entryPoint, code });
    const targets = formats.map((format) => ({ format }));
    return this.device.createRenderPipeline({ label: entryPoint, layout: 'auto', vertex: { module }, fragment: { module, entryPoint, targets } });
  }
  private draw(encoder: GPUCommandEncoder, pipeline: GPURenderPipeline, resources: GPUBindingResource[], targets: GPUTexture[]): void {
    const entries = resources.map((resource, binding) => ({ binding, resource }));
    const pass = encoder.beginRenderPass({ colorAttachments: targets.map((t) => ({ view: t.createView(), storeOp: 'store', loadOp: 'clear' })) });
    pass.setPipeline(pipeline);
    pass.setBindGroup(0, this.device.createBindGroup({ layout: pipeline.getBindGroupLayout(0), entries }));
    pass.draw(3);
    pass.end();
  }
}
