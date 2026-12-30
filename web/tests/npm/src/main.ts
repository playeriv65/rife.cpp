// A program of somebody else that uses the package: tests/npm.mjs builds it and calls these functions
import { Interpolator, load, needs, play, supported, type ModelFile, type Playback } from 'rife.cpp';

const [WIDTH, HEIGHT] = [640, 360];

function scene(at: number): ImageData {
  const image = new ImageData(WIDTH, HEIGHT);
  for (let y = 0; y < HEIGHT; ++y)
    for (let x = 0; x < WIDTH; ++x) {
      const inside = Math.hypot(x - 250 - at, y - 180) < 90;
      const [u, v] = inside ? [x - at, y] : [x + at / 2, y];
      const light = 128 + 50 * Math.sin(u / 9) * Math.cos(v / 7) + 40 * Math.sin((u + 2 * v) / 31);
      image.data.set(inside ? [light, 255 - light, 90, 255] : [light, light / 2, 200 - light / 2, 255], 4 * (y * WIDTH + x));
    }
  return image;
}
const text = (data: Uint8Array | Uint8ClampedArray): string => {
  let all = '';
  for (let i = 0; i < data.length; i += 8192) all += String.fromCharCode(...data.subarray(i, i + 8192));
  return btoa(all);
};
async function pixels(device: GPUDevice, texture: GPUTexture): Promise<Uint8Array> {
  const host = device.createBuffer({ size: 4 * WIDTH * HEIGHT, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ });
  const encoder = device.createCommandEncoder();
  encoder.copyTextureToBuffer({ texture }, { buffer: host, bytesPerRow: 4 * WIDTH }, [WIDTH, HEIGHT]);
  device.queue.submit([encoder.finish()]);
  await host.mapAsync(GPUMapMode.READ);
  return new Uint8Array(host.getMappedRange()).slice();
}
const same = (a: ArrayLike<number>, b: ArrayLike<number>): boolean => a.length === b.length && Array.prototype.every.call(a, (x, i) => x === b[i]);

// canvases: this browser has some for WebGPU
async function pictures(file: ModelFile, canvases: boolean) {
  const support = await supported();
  if (!support.ok) throw new Error(support.missing);
  const model = await load(file);
  const [a, b] = [scene(0), scene(24)];
  const first = await Interpolator.open({ model, width: WIDTH, height: HEIGHT });
  const [level = ''] = first.levels;
  first.close();

  const rife = await Interpolator.open({ model, width: WIDTH, height: HEIGHT, level });
  const { device } = rife;
  const texture = () =>
    device.createTexture({
      size: [WIDTH, HEIGHT],
      format: 'rgba8unorm',
      usage: GPUTextureUsage.RENDER_ATTACHMENT | GPUTextureUsage.COPY_SRC | GPUTextureUsage.COPY_DST | GPUTextureUsage.TEXTURE_BINDING,
    });
  const out = texture();
  const [from, to] = [await createImageBitmap(a), await createImageBitmap(b)];
  await rife.interpolate(from, to, 0.5, out);
  const made = await pixels(device, out);

  // Every other kind of picture gives the same one
  const kinds: Record<string, boolean> = {};
  const canvas = (image: ImageData) => {
    const made = new OffscreenCanvas(WIDTH, HEIGHT);
    made.getContext('2d')!.putImageData(image, 0, 0);
    return made;
  };
  const stored = (image: ImageData) => {
    const made = texture();
    device.queue.writeTexture({ texture: made }, image.data, { bytesPerRow: 4 * WIDTH }, [WIDTH, HEIGHT]);
    return made;
  };
  const frame = (image: ImageData) => new VideoFrame(canvas(image), { timestamp: 0 });
  for (const [kind, one] of Object.entries({ canvas, texture: stored, frame })) {
    const [from, to] = [one(a), one(b)];
    await rife.interpolate(from, to, 0.5, out);
    kinds[kind] = same(await pixels(device, out), made);
    for (const picture of [from, to]) if ('close' in picture) picture.close();
  }
  if (canvases) {
    const looked = new OffscreenCanvas(WIDTH, HEIGHT).getContext('2d')!;
    looked.drawImage(await rife.interpolate(from, to, 0.5), 0, 0);
    kinds.bitmap = same(looked.getImageData(0, 0, WIDTH, HEIGHT).data, made);
  }
  rife.close();

  const adapter = (await navigator.gpu.requestAdapter())!;
  const own = await adapter.requestDevice(needs(adapter));
  const mine = await Interpolator.open({ model, width: WIDTH, height: HEIGHT, level, device: own });
  mine.close();
  own.createBuffer({ size: 4, usage: GPUBufferUsage.COPY_DST });
  own.destroy();
  return { level, support, kinds, a: text(a.data), b: text(b.data), made: text(made) };
}

// Films of the scene: `frames` with what goes in and what comes out. `cut`: from this frame on it is another one
async function sequence(file: ModelFile) {
  const rife = await Interpolator.open({ model: await load(file), width: WIDTH, height: HEIGHT, level: 'smooth' });
  let uploads = 0;
  const { queue } = rife.device;
  const copy = queue.copyExternalImageToTexture.bind(queue);
  queue.copyExternalImageToTexture = (from, to, size) => (++uploads, copy(from, to, size as GPUExtent3D));
  const painter = new OffscreenCanvas(WIDTH, HEIGHT).getContext('2d', { willReadFrequently: true })!;
  const pixels = (picture: CanvasImageSource) => {
    painter.drawImage(picture, 0, 0);
    return painter.getImageData(0, 0, WIDTH, HEIGHT).data;
  };
  const run = async (count: number, fps: number | string, { cut = Infinity, stop = Infinity } = {}) => {
    const given: VideoFrame[] = [];
    let [ended, most] = [false, 0];
    const open = () => given.filter((frame) => frame.displayWidth).length;
    async function* input() {
      try {
        for (let i = 0; i < count; ++i) {
          const image = scene(4 * i);
          // Large tiles of random light: small ones can be found in the scene, which repeats itself
          if (i >= cut)
            for (let at = 0; at < WIDTH * HEIGHT; ++at)
              image.data.fill((Math.sin(Math.floor((at % WIDTH) / 80) * 91 + Math.floor(at / WIDTH / 80) * 57) * 9999) & 255, 4 * at, 4 * at + 3);
          painter.putImageData(image, 0, 0);
          given.push(new VideoFrame(painter.canvas, { timestamp: 1e3 * Math.round((1e3 * i) / 24) })); // as WebM rounds
          most = Math.max(most, open());
          yield given.at(-1)!;
        }
      } finally {
        ended = true;
      }
    }
    uploads = 0;
    const times: number[] = [];
    const all: Uint8ClampedArray[] = [];
    for await (const frame of rife.frames(input(), { fps, source: { fps: 24, precision: 1e-3 } })) {
      times.push(frame.timestamp);
      all.push(pixels(frame));
      frame.close();
      if (times.length === stop) break;
    }
    return { times, all, uploads, most, ended, open: open() };
  };

  const { all, ...film } = await run(12, 60);
  const pair = await Promise.all([0, 4].map((at) => createImageBitmap(scene(at))));
  const expected = pixels(await rife.interpolate(pair[0]!, pair[1]!, 0.4)); // at 1/60 s
  const off = expected.map((value, i) => Math.abs(value - all[1]![i]!));
  const between = { mean: off.reduce((x, y) => x + y, 0) / off.length, most: off.reduce((x, y) => Math.max(x, y), 0) };
  const { all: twice, ...double } = await run(6, '2x', { cut: 3 });
  const stays = twice.map((picture, i) => i > 0 && same(picture, twice[i - 1]!));
  const { all: _, ...stopped } = await run(40, 60, { stop: 3 });
  rife.close();
  return { film, between, double, stays, stopped };
}

async function film(file: ModelFile, seconds: number) {
  const video = document.querySelector('video')!;
  const canvas = document.body.appendChild(document.createElement('canvas'));
  let kernels = 0;
  const player: Playback = await play({ video, canvas, model: await load(file), level: 'smooth', progress: (done) => (kernels = done) });
  let failed: unknown;
  player.onerror = (e) => (failed = e);
  await video.play();
  await new Promise((done) => setTimeout(done, 1000 * seconds));
  const status = player.status();
  player.stop();
  if (failed) throw failed;
  return { ...status, kernels, stopped: player.stopped };
}

Object.assign(globalThis, { test: { pictures, sequence, film } });
