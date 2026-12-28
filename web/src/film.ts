// A video file as the tools need it: what it is, and its frames as planes in memory with their exact codes.
import { extras, type Extras, lightIn } from './extras.js';
import { ALL_FORMATS, EncodedPacketSink, Input, IsobmffInputFormat, UrlSource, VideoSampleSink } from './mediabunny.js';
import type { InputAudioTrack, InputVideoTrack, VideoCodec, VideoSample } from './mediabunny.js';
import type { NewRate, Source } from './new_rate.js';

// The name is a code of docs/cli.md
export class Failure extends Error {
  constructor(code: string, message: string) {
    super(message);
    this.name = code;
  }
}

// As ffmpeg calls them, and with it `rife`
const NAMES: Partial<Record<VideoCodec, string>> = { avc: 'h264' };

export interface Facts {
  width: number; // as shown: turned, with square pixels
  height: number;
  fps: number;
  duration_s: number;
  codec: string;
  size_mb: number;
  sound: boolean;
}

export class Film {
  private constructor(
    readonly input: Input,
    readonly video: InputVideoTrack,
    readonly sounds: InputAudioTrack[],
    readonly rates: Source,
    readonly seconds: number,
    readonly facts: Facts,
    readonly extras: Extras,
    readonly rgb: boolean, // the planes are G, B and R
  ) {}

  // url: that of a file that the page was given, too. It is read in pieces
  static async open(url: string, rates: NewRate): Promise<Film> {
    const input = new Input({ formats: ALL_FORMATS, source: new UrlSource(url, { getRetryDelay: () => null, maxCacheSize: 32 << 20 }) });
    try {
      const video = await input.getPrimaryVideoTrack();
      if (!video) throw new Failure('input_unreadable', 'there is no picture in this file');
      const codec = await video.getCodec();
      if (!codec || !(await video.canDecode()))
        throw new Failure('codec_unknown', `this browser does not decode ${codec ?? (await video.getInternalCodecId())}`);
      // An mp4 has the times of all frames in one place; elsewhere the whole file would have to be read for them
      const all = (await input.getFormat()) instanceof IsobmffInputFormat;
      const {
        underlyingFrameRate: exact,
        averageFrameRate,
        frameRateIsConstant,
      } = await video.computeFrameRateMetrics({
        targetPacketCount: all ? Infinity : 256,
      });
      const resolution = await video.getTimeResolution();
      const fraction = (rate: number) => rates.rate(`${rate}`, { fps: { num: 1, den: 1 }, grid: { num: 1, den: 1 } }).rate;
      const grid = exact ? fraction(exact) : { num: Math.round(resolution), den: 1 };
      const fps = exact && (frameRateIsConstant || !all) ? grid : fraction(averageFrameRate); // elsewhere only the first frames count for the mean
      const first = await video.getFirstTimestamp();
      const seconds = (await video.computeDuration()) - first;
      const sounds = await input.getAudioTracks();
      const { num, den } = await video.getPixelAspectRatio();
      const size = [Math.round(((await video.getCodedWidth()) * num) / den), await video.getCodedHeight()];
      const [width, height] = (await video.getRotation()) % 180 ? size.reverse() : size;
      const facts = {
        width,
        height,
        fps: fps.num / fps.den,
        duration_s: seconds,
        codec: NAMES[codec] ?? codec,
        size_mb: (await input.source.getSize()) / 1e6,
        sound: sounds.length > 0,
      };
      // Chrome's frames do not say it
      const rgb = (await video.getColorSpace()).matrix === 'rgb';
      const times = { fps, grid, tick: Math.max(1 / resolution, 1e-6) };
      const more = await extras(url, await input.getFormat());
      const picture = await new EncodedPacketSink(video).getFirstPacket();
      const description = (await video.getDecoderConfig())?.description;
      const bytes = description && (ArrayBuffer.isView(description) ? new Uint8Array(description.buffer, description.byteOffset) : new Uint8Array(description));
      if (picture) {
        const { light, plus, vision } = lightIn(codec, picture.data, bytes);
        more.light ||= light;
        more.plus = plus;
        more.vision ??= vision;
      }
      return new Film(input, video, sounds, times, seconds, facts, more, rgb);
    } catch (e) {
      input.dispose();
      if (e instanceof Error && e.name === 'UnsupportedInputFormatError') throw new Failure('input_unreadable', 'this is no video file that the page can read');
      throw e;
    }
  }

  close(): void {
    this.input.dispose();
  }
}

// Y, U and V behind each other in rows without gaps, U and V with half the width and height
export interface Picture {
  id: number;
  time: number; // s
  width: number;
  height: number;
  bits: number;
  data: Uint8Array<ArrayBuffer>;
  color: VideoColorSpaceInit;
  // Of the file
  sampling: '4:2:0' | '4:2:2' | '4:4:4';
  alpha: boolean;
}
export function sizes(width: number, height: number, bits: number) {
  const sample = bits > 8 ? 2 : 1;
  const [w, h] = [(width + 1) >> 1, (height + 1) >> 1];
  const [y, uv] = [width * height * sample, w * h * sample];
  const plane = (offset: number, n: number, m: number) => ({ offset, stride: n * sample, width: n, height: m });
  return { bytes: y + 2 * uv, planes: [plane(0, width, height), plane(y, w, h), plane(y + uv, w, h)] };
}

type Samples = Uint8Array | Uint16Array;
const samples = (bits: number, bytes: Uint8Array): Samples => (bits > 8 ? new Uint16Array(bytes.buffer, bytes.byteOffset, bytes.length >> 1) : bytes);

// Colour with more samples than one per 2 x 2 pixels: the mean of two rows, and across a filter that leaves the samples where files have them, at the left pixel
export function halved(from: Samples, width: number, height: number, fullWidth: boolean, fullHeight: boolean, to: Samples): void {
  const [w, h] = [fullWidth ? (width + 1) >> 1 : width, fullHeight ? (height + 1) >> 1 : height];
  for (let y = 0; y < h; ++y) {
    const rows = fullHeight ? [2 * y * width, Math.min(2 * y + 1, height - 1) * width] : [y * width, y * width];
    for (let x = 0; x < w; ++x) {
      const at = fullWidth ? [Math.max(2 * x - 1, 0), 2 * x, 2 * x, Math.min(2 * x + 1, width - 1)] : [x, x, x, x];
      let sum = 4;
      for (const row of rows) for (const i of at) sum += from[row + i];
      to[y * w + x] = sum >> 3;
    }
  }
}

// Planes G, B and R of all codes become Y, U and V of limited range, in place
function converted([g, b, r]: Samples[], bits: number, kr: number, kb: number): void {
  const most = 2 ** bits - 1;
  const [black, grey, luma, colour] = [16, 128, 219, 224].map((code) => code * 2 ** (bits - 8));
  const [cb, cr] = [colour / (2 * (1 - kb)), colour / (2 * (1 - kr))];
  for (let i = 0; i < g.length; ++i) {
    const [green, blue, red] = [g[i] / most, b[i] / most, r[i] / most];
    const y = kr * red + (1 - kr - kb) * green + kb * blue;
    g[i] = black + luma * y + 0.5;
    b[i] = grey + cb * (blue - y) + 0.5;
    r[i] = grey + cr * (red - y) + 0.5;
  }
}

async function picture(sample: VideoSample, id: number, rgb: boolean): Promise<Picture> {
  try {
    const { width, height } = sample.visibleRect;
    const format = /^(NV12|I420|I422|I444)(A?)(?:P(\d+))?$/.exec(sample.format ?? '');
    // Chrome names no format for what some decoders in hardware make, those with 10 bits among them, and hands out no planes of it
    if (!format) throw new Failure('codec_unknown', `this browser does not hand out the pictures of this video (${sample.format ?? 'no format'})`);
    const bits = Number(format[3] ?? 8);
    const own = sample.colorSpace.toJSON();
    const wide = (own.primaries as string) === 'bt2020'; // TypeScript's list lacks it
    const matrix = (wide ? 'bt2020-ncl' : 'bt709') as VideoMatrixCoefficients;
    const color: VideoColorSpaceInit = rgb ? { ...own, matrix, fullRange: false } : own;
    const given = new Uint8Array(sample.allocationSize());
    const layout = await sample.copyTo(given);
    const { bytes, planes } = sizes(width, height, bits);
    const tight = format[1] === 'I420' && layout.slice(0, 3).every(({ offset, stride }, i) => offset === planes[i].offset && stride === planes[i].stride);
    const sampling = format[1] === 'I444' ? '4:4:4' : format[1] === 'I422' ? '4:2:2' : '4:2:0';
    const made: Omit<Picture, 'data'> = { id, time: sample.timestamp, width, height, bits, color, sampling, alpha: format[2] !== '' };
    if (tight) return { ...made, data: given.subarray(0, bytes) };
    const data = new Uint8Array(bytes);
    const rows = (i: number, stride: number, n: number, to: Uint8Array) => {
      for (let y = 0; y < n; ++y) to.set(given.subarray(layout[i].offset + y * layout[i].stride, layout[i].offset + y * layout[i].stride + stride), y * stride);
    };
    const part = (i: number) => data.subarray(planes[i].offset, planes[i].offset + planes[i].stride * planes[i].height);
    if (rgb) {
      if (format[1] !== 'I444') throw new Failure('codec_unknown', `this browser does not hand out all colours of this video (${sample.format})`);
      const all = [0, 1, 2].map((i) => {
        const plane = new Uint8Array(planes[0].stride * height);
        rows(i, planes[0].stride, height, plane);
        return samples(bits, plane);
      });
      if (wide) converted(all, bits, 0.2627, 0.0593);
      else converted(all, bits, 0.2126, 0.0722);
      samples(bits, part(0)).set(all[0]);
      for (const i of [1, 2]) halved(all[i], width, height, true, true, samples(bits, part(i)));
      return { ...made, data };
    }
    rows(0, planes[0].stride, height, part(0));
    if (format[1] === 'NV12') {
      const [u, v] = [part(1), part(2)];
      const { width: w, height: h } = planes[1];
      for (let y = 0, to = 0; y < h; ++y)
        for (let x = 0, from = layout[1].offset + y * layout[1].stride; x < w; ++x, ++to, from += 2) ((u[to] = given[from]), (v[to] = given[from + 1]));
    } else
      for (const i of [1, 2]) {
        const [fullWidth, fullHeight] = [format[1] === 'I444', format[1] !== 'I420'];
        const [w, h] = [fullWidth ? width : planes[1].width, fullHeight ? height : planes[1].height];
        const row = (w * planes[1].stride) / planes[1].width;
        if (!fullWidth && !fullHeight) {
          rows(i, row, h, part(i));
          continue;
        }
        const all = new Uint8Array(row * h);
        rows(i, row, h, all);
        halved(samples(bits, all), w, h, fullWidth, fullHeight, samples(bits, part(i)));
      }
    return { ...made, data };
  } finally {
    sample.close();
  }
}

const AHEAD = 4; // frames that are decoded and copied while others are computed

// The frames in the order in which they are shown
export class Pictures {
  private readonly from: AsyncGenerator<VideoSample, void, unknown>;
  private readonly ahead: Promise<Picture | undefined>[] = [];
  private asked = 0;

  constructor(private readonly film: Film) {
    this.from = new VideoSampleSink(film.video).samples();
  }
  next(): Promise<Picture | undefined> {
    while (this.ahead.length < AHEAD) {
      const id = this.asked++;
      const one = this.from.next().then(({ value }) => (value ? picture(value, id, this.film.rgb) : undefined));
      one.catch(() => {}); // whoever asks for it hears of it
      this.ahead.push(one);
    }
    return this.ahead.shift()!;
  }
  async stop(): Promise<void> {
    await this.from.return();
    await Promise.allSettled(this.ahead);
  }
}
