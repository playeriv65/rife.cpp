// New frames for a file: `video.interpolate`, `video.compare` and `video.slow_motion` of docs/cli.md, as cli/interpolate.cpp does them.
import {
  AudioSample,
  AudioSampleSink,
  AudioSampleSource,
  canEncodeAudio,
  canEncodeVideo,
  EncodedAudioPacketSource,
  EncodedPacketSink,
  EncodedVideoPacketSource,
  MkvOutputFormat,
  Mp4OutputFormat,
  Output,
  Quality,
  StreamTarget,
  VideoSample,
  VideoSampleSource,
} from './mediabunny.js';
import type { InputAudioTrack, StreamTargetChunk, VideoCodec, VideoEncodingConfig } from './mediabunny.js';
import { Failure, type Film, Pictures, sizes, type Picture } from './film.js';
import { type Fraction, type NewRate, Shown, value } from './new_rate.js';
import { open } from './gpu.js';
import { needs, Rife, type Source } from './rife.js';
import { Stretch } from './stretch.js';

export interface Job {
  fps?: string; // as `rife` takes it; the present rate if not said
  slowdown?: number;
  sound?: 'slow' | 'keep' | 'none'; // with slowdown
  right?: 'film' | 'dis' | 'memc'; // what the right half shows instead
  level: string; // Plan.find
  off?: number; // rife_part of include/rife.h
}
export interface Engine {
  model: ArrayBuffer;
  plan: WebAssembly.Module;
  rates: NewRate;
}
export interface Told {
  fraction: number;
  remaining?: number; // s, once it can be told
}
export interface Made {
  name: string; // as `rife` calls the file
  frames: number;
  fps: number;
  duration_s: number;
  codec: string;
  not_kept: string[]; // docs/cli.md, and chapters
}

// The end of a file's name decides what is written: what `rife` does without `output`
export const kindOf = (name: string): 'mp4' | 'mkv' => (/\.(mp4|m4v|mov)$/i.test(name) ? 'mp4' : 'mkv');
const short = (n: number) => `${Math.round(100 * n) / 100}`;
function nameOf(name: string, { slowdown, right }: Job, rate: Fraction): string {
  const made = slowdown ? `slow${short(slowdown)}x` : `${short(value(rate))}fps${right ? `_${right}` : ''}`;
  return `${name.replace(/\.[^.]*$/, '')}_${made}.${kindOf(name)}`;
}

function rateOf(job: Job, film: Film, rates: NewRate): Fraction {
  const own = film.rates.fps;
  if (!job.fps) return own;
  let found;
  try {
    found = rates.rate(job.fps, film.rates);
  } catch (e) {
    throw new Failure('bad_argument', (e as Error).message);
  }
  if (!found.changes && !job.slowdown)
    throw new Failure('rate_reached', `the video has ${short(value(own))} frames per second already, so every frame would stay as it is`);
  return found.rate;
}

// Codes of up to 12 bits, the most that browsers decode, as numbers in fp16
const HALVES = Uint16Array.from({ length: 4096 }, (_, code) => {
  if (!code) return 0;
  const e = Math.floor(Math.log2(code));
  return ((e + 15) << 10) + Math.round(code * 2 ** (10 - e)) - 1024;
});
const halves = (data: Uint8Array) =>
  new Uint16Array(data.buffer, data.byteOffset, data.byteLength >> 1).map((code) => HALVES[code]) as Uint16Array<ArrayBuffer>;

const OUTPUTS = 4; // new frames on their way through GPU and encoder at a time

// Of the browsers' own encoders; a comparison is looked at frame by frame, forwards and backwards
const FINE = 10;
const KEY_FRAMES = 0.5; // s
// Quantizers that nobody sees, and bits per pixel for encoders that know rates only
const QUANTIZER: Partial<Record<VideoCodec, number>> = { avc: 18, hevc: 18, av1: 24, vp9: 20 };
const BITS = 0.16;
// With 10 bits per sample; the levels are those of 4K with 120 frames per second and of more
const DEEP: Partial<Record<VideoCodec, (large: boolean) => string>> = {
  hevc: (large) => `hvc1.2.4.L${large ? 183 : 156}.B0`,
  av1: (large) => `av01.0.${large ? 17 : 14}M.10`,
  vp9: (large) => `vp09.02.${large ? 61 : 52}.10`,
};

async function encoder(own: VideoCodec, format: Mp4OutputFormat | MkvOutputFormat, { width, height, bits }: Picture, rate: number, compares: boolean) {
  const known = format.getSupportedVideoCodecs();
  const codecs = [...new Set<VideoCodec>([own, 'avc', 'hevc', 'av1', 'vp9'])].filter((c) => known.includes(c) && c in QUANTIZER);
  for (const deep of bits > 8 ? [true, false] : [false])
    for (const codec of codecs) {
      if (deep && !DEEP[codec]) continue;
      const bitrate = Math.round(width * height * Math.min(rate, 60) * BITS);
      const quality = new Quality({ quantizer: compares ? FINE : QUANTIZER[codec], bitrate: compares ? 3 * bitrate : bitrate, bitrateMode: 'variable' });
      const fullCodecString = deep ? DEEP[codec]!(width * height > 4096 * 2304) : undefined;
      if (await canEncodeVideo(codec, { width, height, quality, fullCodecString }))
        return { codec, bits: deep ? bits : 8, config: { codec, quality, fullCodecString, ...(compares && { keyFrameInterval: KEY_FRAMES }) } };
    }
  throw new Failure('no_encoder', `this browser encodes no video of ${width} x ${height}`);
}

// A second file, of what `config` encodes: mp4 in pieces, each of which can be played as soon as it is there
async function inPieces(
  codec: VideoCodec,
  frameRate: number,
  typed: (type: string) => void,
  part: (data: Uint8Array<ArrayBuffer>) => void,
  config: VideoEncodingConfig,
): Promise<Output> {
  const to = new WritableStream<StreamTargetChunk>({ write: ({ data }) => part(data.slice()) });
  const output = new Output({ format: new Mp4OutputFormat({ fastStart: 'fragmented', minimumFragmentDuration: KEY_FRAMES }), target: new StreamTarget(to) });
  const source = new EncodedVideoPacketSource(codec);
  output.addVideoTrack(source, { frameRate });
  config.onEncodedPacket = (packet, meta) => source.add(packet, meta);
  await output.start();
  void output.getMimeType().then(typed);
  return output;
}

// The sound of a file, as far as the picture is
interface Track {
  until(seconds: number): Promise<void>;
}
// As it is
async function copied(track: InputAudioTrack, output: Output): Promise<Track> {
  const codec = await track.getCodec();
  if (!codec || !output.format.getSupportedAudioCodecs().includes(codec))
    throw new Failure('sound_unknown', `its sound (${codec ?? 'unknown'}) cannot be copied`);
  const source = new EncodedAudioPacketSource(codec);
  output.addAudioTrack(source, {
    languageCode: await track.getLanguageCode(),
    name: (await track.getName()) ?? undefined,
    disposition: await track.getDisposition(),
  });
  const decoderConfig = (await track.getDecoderConfig()) ?? undefined;
  const packets = new EncodedPacketSink(track).packets();
  let next = packets.next();
  return {
    async until(seconds) {
      for (let one = await next; ; next = packets.next(), one = await next) {
        if (one.done) return source.close();
        if (one.value.timestamp > seconds) return;
        await source.add(one.value, { decoderConfig });
      }
    },
  };
}
// Longer with the picture
async function slowed(track: InputAudioTrack, output: Output, times: number): Promise<Track> {
  const [numberOfChannels, sampleRate] = [await track.getNumberOfChannels(), await track.getSampleRate()];
  const quality = new Quality({ bitrate: 192000 });
  const codecs = output.format.getSupportedAudioCodecs();
  const works = await Promise.all(
    (['aac', 'opus'] as const).map(async (c) => codecs.includes(c) && (await canEncodeAudio(c, { numberOfChannels, sampleRate, quality })) && c),
  );
  const codec = works.find((c) => !!c);
  if (!codec || !(await track.canDecode())) throw new Failure('sound_unknown', `its sound (${await track.getCodec()}) cannot be slowed down by this browser`);
  const source = new AudioSampleSource({ codec, quality });
  output.addAudioTrack(source, { languageCode: await track.getLanguageCode() });
  const samples = new AudioSampleSink(track).samples();
  const stretch = new Stretch(numberOfChannels, sampleRate, times);
  let begin: number | undefined;
  let written = 0; // samples
  let ended = false;
  const write = async (planes: Float32Array[]) => {
    const n = planes[0].length;
    if (!n) return;
    const data = new Float32Array(n * planes.length);
    planes.forEach((p, i) => data.set(p, i * n));
    const sample = new AudioSample({ data, format: 'f32-planar', numberOfChannels, sampleRate, timestamp: begin! * times + written / sampleRate });
    await source.add(sample);
    sample.close();
    written += n;
  };
  return {
    async until(seconds) {
      while (!ended && (begin === undefined || begin * times + written / sampleRate <= seconds)) {
        const { value: sample } = await samples.next();
        if (!sample) {
          ended = true;
          if (begin !== undefined) await write(stretch.end());
          return source.close();
        }
        begin ??= sample.timestamp;
        const planes = Array.from({ length: numberOfChannels }, (_, planeIndex) => {
          const plane = new Float32Array(sample.numberOfFrames);
          sample.copyTo(plane, { planeIndex, format: 'f32-planar' });
          return plane;
        });
        sample.close();
        await write(stretch.push(planes));
      }
    },
  };
}

// The network for the frames of one job
class Between {
  private readonly hosts: GPUBuffer[] = [];
  private constructor(
    private readonly rife: Rife,
    private readonly level: number,
  ) {}
  static async open(engine: Engine, first: Picture, job: Job): Promise<Between> {
    const adapter = await navigator.gpu?.requestAdapter({ powerPreference: 'high-performance' });
    if (!adapter) throw new DOMException('This browser has no WebGPU', 'NotSupportedError');
    const device = await open(adapter, needs(adapter));
    const { width, height, bits, color } = first;
    // chromaLocation 0: at the left pixel. That is what H.264 and its successors mean unless a file says otherwise, and browsers do not tell
    const options = { video: { width, height, rgb: false, bits }, fullRange: color.fullRange === true, chromaLocation: 0, realtime: false, off: job.off };
    const rife = await Rife.open(device, { model: engine.model, plan: engine.plan, ...options });
    const made = new Between(rife, rife.find(job.level).level);
    device.onuncapturederror = ({ error }) => (made.wrong ??= new Failure('device_failed', error.message));
    void device.lost.then(({ message }) => (made.wrong ??= new Failure('device_failed', message)));
    await rife.prepare(made.level);
    if (job.right && job.right !== 'film') {
      const x = middle(width);
      const { kernels } = await import('./opponents.js');
      await rife.beside(job.right, { x, y: 0, width: width - x, height }, await kernels());
    }
    return made;
  }
  wrong?: Error;

  // Whether there is anything to compute between them
  follows(a: Picture, b: Picture): boolean {
    for (const p of [a, b]) this.look(p);
    return this.rife.change(a.id, b.id) === 'follows';
  }
  private looked = -1;
  private look({ id, width, height, bits, data }: Picture): void {
    if (id <= this.looked) return;
    this.rife.look(id, data.subarray(0, width * height * (bits > 8 ? 2 : 1)));
    this.looked = id;
  }

  // Calls `use` with the planes of the frame at time t, in memory that is gone afterwards
  async at<T>(a: Picture, b: Picture, t: number, outputs: number, use: (planes: Uint8Array<ArrayBuffer>, layout: PlaneLayout[]) => T): Promise<T> {
    const { device, output, planes } = this.rife;
    const host = this.hosts.pop() ?? device.createBuffer({ size: output.size, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ });
    const record = (encoder: GPUCommandEncoder) => encoder.copyBufferToBuffer(output, 0, host, 0, output.size);
    await this.rife.interpolate(this.frame(a), this.frame(b), t, this.level, record, undefined, outputs);
    await host.mapAsync(GPUMapMode.READ);
    if (this.wrong) throw this.wrong;
    const layout = planes.map(({ at, words }) => ({ offset: 4 * at, stride: 4 * words }));
    const made = use(new Uint8Array(host.getMappedRange()), layout);
    host.unmap();
    this.hosts.push(host);
    return made;
  }
  private frame({ id, width, height, bits, data }: Picture): { id: number; source: Source } {
    const { planes } = sizes(width, height, bits);
    const source: Source = (_, textures) => {
      const texels = bits > 8 ? halves(data) : data;
      textures.forEach((texture, i) => {
        const { offset, stride } = planes[i];
        this.rife.device.queue.writeTexture({ texture }, texels, { offset, bytesPerRow: stride }, [texture.width, texture.height]);
      });
    };
    return { id, source };
  }
  close(): void {
    this.rife.device.destroy();
  }
}

// Where the right half begins, as in src/core/halves.h
const middle = (width: number) => (width >> 2) * 2;

// A picture with a white line in the middle and, if there is one, the right half of `plain`
function halve(data: Uint8Array<ArrayBuffer>, layout: PlaneLayout[], { width, height, bits, color }: Picture, plain?: Picture): Uint8Array<ArrayBuffer> {
  const sample = bits > 8 ? 2 : 1;
  sizes(width, height, bits).planes.forEach((own, i) => {
    const from = (i ? middle(width) >> 1 : middle(width)) * sample;
    const [n, value] = i ? [1, 128] : [2, color.fullRange ? 255 : 235];
    for (let y = 0; y < own.height; ++y) {
      const [at, row] = [layout[i].offset + y * layout[i].stride, own.offset + y * own.stride];
      if (plain) data.set(plain.data.subarray(row + from, row + own.stride), at + from);
      if (sample === 1) data.fill(value, at + from, at + from + n);
      else new Uint16Array(data.buffer, data.byteOffset + at + from, n).fill(value << (bits - 8));
    }
  });
  return data;
}

// What of the video the result will not have, in the words and the order of `rife`
function notKept({ extras }: Film, { alpha, sampling, bits, color }: Picture, encoded: number): string[] {
  const lost = [];
  if (alpha) lost.push('alpha');
  if (sampling !== '4:2:0') lost.push(sampling);
  if (bits > (encoded > 8 ? 10 : 8)) lost.push(`${bits} bit`);
  if (extras.light && ['pq', 'hlg'].includes(color.transfer as string)) lost.push('HDR metadata'); // neither WebCodecs nor Mediabunny takes it
  if (extras.plus) lost.push('HDR10+');
  if (extras.vision) lost.push('Dolby Vision');
  if (extras.subtitles) lost.push('subtitles');
  if (extras.chapters) lost.push('chapters');
  return lost;
}

// 10 bits for an encoder that takes 8
function shallow(from: Uint8Array<ArrayBuffer>, bits: number): Uint8Array<ArrayBuffer> {
  const deep = new Uint16Array(from.buffer, from.byteOffset, from.length >> 1);
  const half = 1 << (bits - 9);
  return Uint8Array.from(deep, (x) => Math.min(255, (x + half) >> (bits - 8)));
}

export async function convert(
  film: Film,
  job: Job,
  engine: Engine,
  name: string, // of the input
  to: WritableStream<StreamTargetChunk>,
  told: (progress: Told) => void,
  without: (what: string[]) => void, // before the work begins, what is not kept, if there is anything
  signal: AbortSignal,
  // For a comparison: what is encoded, also in pieces that a player takes while the file is written
  grows: (type: string, seconds: number) => void = () => {},
  part: (data: Uint8Array<ArrayBuffer>) => void = () => {},
): Promise<Made> {
  if (film.extras.vision === 'alone')
    throw new Failure('dolby_vision_only', 'the picture has only colours of Dolby Vision, which would be wrong in the result');
  const { rates } = engine;
  const slowdown = job.slowdown ?? 1;
  const rate = rateOf(job, film, rates);
  const pictures = new Pictures(film);
  let output: Output | undefined;
  let between: Between | undefined;
  let growing: Output | undefined; // the same for a player
  const writing: Promise<VideoSample>[] = [];
  try {
    let a: Picture | undefined;
    let b = await pictures.next();
    if (!b) throw new Failure('input_unreadable', 'there is no frame that this browser can decode');
    const first = b;
    const start = first.time * slowdown;
    rates.begin(film.rates, rate, slowdown);
    rates.add(first.time);
    const expected = Math.max(1, rates.expected(film.seconds));

    const format = kindOf(name) === 'mp4' ? new Mp4OutputFormat({ fastStart: false }) : new MkvOutputFormat();
    output = new Output({ format, target: new StreamTarget(to, { chunked: true, chunkSize: 4 << 20 }) });
    const chosen = await encoder(job.right ? 'avc' : (await film.video.getCodec())!, format, first, value(rate), !!job.right);
    const lost = notKept(film, first, chosen.bits);
    if (lost.length) without(lost);
    const aspect = await film.video.getPixelAspectRatio();
    if (job.right) growing = await inPieces(chosen.codec, value(rate), (type) => grows(type, film.seconds), part, chosen.config);
    const source = new VideoSampleSource(chosen.config);
    output.addVideoTrack(source, {
      transformationMatrix: await film.video.getTransformationMatrix(),
      languageCode: await film.video.getLanguageCode(),
      // Exact times, unless the first frame has one between them
      frameRate: Math.abs(start * value(rate) - Math.round(start * value(rate))) < 1e-3 ? value(rate) : undefined,
    });
    const how = slowdown === 1 ? 'keep' : (job.sound ?? 'slow');
    const sounds = how === 'none' ? [] : await Promise.all(film.sounds.map((s) => (how === 'keep' ? copied(s, output!) : slowed(s, output!, slowdown))));
    output.setMetadataTags(await film.input.getMetadataTags());
    between = await Between.open(engine, first, job);
    await output.start();

    const sample = (n: number, data: Uint8Array<ArrayBuffer>, layout: PlaneLayout[]) => {
      const { width, height, bits, color } = first;
      const less = bits > chosen.bits;
      const init = {
        format: chosen.bits > 8 ? (`I420P${bits}` as 'I420P10') : ('I420' as const),
        codedWidth: width,
        codedHeight: height,
        displayWidth: Math.round((width * aspect.num) / aspect.den),
        displayHeight: height,
        layout: less ? layout.map(({ offset, stride }) => ({ offset: offset / 2, stride: stride / 2 })) : layout,
        colorSpace: color,
        timestamp: start + n / value(rate),
        duration: 1 / value(rate),
      };
      const micro = { timestamp: Math.round(1e6 * init.timestamp), duration: Math.round(1e6 * init.duration) };
      return new VideoSample(new VideoFrame(less ? shallow(data, bits) : data, { ...init, ...micro } as VideoFrameBufferInit), {
        timestamp: init.timestamp,
        duration: init.duration,
      });
    };
    const own = sizes(first.width, first.height, first.bits).planes;

    let begin = 0; // when the first one was there: kernels are compiled before that
    let written = 0;
    const writeOldest = async () => {
      const one = await writing.shift()!;
      await source.add(one);
      one.close();
      const fraction = Math.min(1, ++written / expected);
      if (written === 1) begin = performance.now();
      const at = start + written / value(rate);
      for (const s of sounds) await s.until(at);
      told({ fraction, remaining: written < 10 ? undefined : ((performance.now() - begin) / 1000 / (written - 1)) * Math.max(0, expected - written) });
    };

    let follows: boolean | undefined; // a and b
    let n = 0;
    for (; ; ++n) {
      signal.throwIfAborted();
      if (between.wrong) throw between.wrong;
      for (; rates.wants(n); follows = undefined) {
        a = b;
        b = await pictures.next();
        if (b && (b.width !== first.width || b.height !== first.height || b.bits !== first.bits))
          throw new Failure('input_unreadable', `the pictures change their size after ${b.time.toFixed(1)} s`);
        if (b) rates.add(b.time);
        else rates.end();
      }
      const t = rates.at(n);
      if (t === undefined) break;
      const what = rates.shown(t) === Shown.New && !(follows ??= between.follows(a!, b!)) ? Shown.First : rates.shown(t);
      const one = n;
      // The film shows the nearest frame, b in the middle: files round times, so that the middle can be a little before 0.5
      const plain = job.right === 'film' ? (t < 0.45 ? a : b) : undefined;
      const made = (data: Uint8Array<ArrayBuffer>, layout: PlaneLayout[]) => sample(one, job.right ? halve(data, layout, first, plain) : data, layout);
      const shown = (what === Shown.First ? a : b)!;
      if (what === Shown.New) writing.push(between.at(a!, b!, t, rates.beside(n), made));
      else writing.push(Promise.resolve(made(job.right ? shown.data.slice() : shown.data, own)));
      writing.at(-1)!.catch(() => {}); // it is told when its turn has come
      if (writing.length > OUTPUTS) await writeOldest();
    }
    while (writing.length) await writeOldest();
    source.close();
    for (const s of sounds) await s.until(Infinity);
    await output.finalize();
    await growing?.finalize();
    told({ fraction: 1, remaining: 0 });
    return {
      name: nameOf(name, job, rate),
      frames: n,
      fps: value(rate),
      duration_s: n / value(rate),
      codec: chosen.codec === 'avc' ? 'h264' : chosen.codec,
      not_kept: lost,
    };
  } catch (e) {
    await output?.cancel().catch(() => {});
    await growing?.cancel().catch(() => {});
    throw e;
  } finally {
    for (const one of await Promise.allSettled(writing)) if (one.status === 'fulfilled') one.value.close();
    await pictures.stop();
    between?.close();
  }
}
