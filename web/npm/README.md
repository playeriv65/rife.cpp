# RIFE in the browser

The picture between two pictures, and videos with more frames per second: the network [RIFE](https://github.com/hzwer/Practical-RIFE) on WebGPU, computed on the GPU of the visitor. TypeScript, no dependencies, part of
[rife.cpp](https://github.com/playeriv65/rife.cpp).

```ts
import { load, play } from 'rife.cpp';

const model = await load({
  url: '/rife.gguf',
  sha256: 'MODEL_SHA256',
});
const player = await play({ video, canvas, model }); // new frames over a <video>
```

`/rife.gguf` is the model, 11 MB, which lies beside your own page: download [MODEL_NAME](MODEL_URL), whose SHA-256 is the one above. `load` reads it once, checks it, and keeps it in the browser.

Vite, webpack 5 and a page without a bundler (`<script type="module">`) find the files of the package without settings.

## Watch a video: `play`

```html
<div style="position: relative">
  <video src="film.mp4" controls style="width: 100%; display: block"></video>
  <canvas style="position: absolute; inset: 0; width: 100%; height: 100%; pointer-events: none"></canvas>
</div>
```

The `<video>` stays the source of picture, sound and time; the canvas over it shows its frames and new ones between them, as many as the screen has, and is hidden while the video pauses or seeks. The sound waits for the picture.
The level follows the speed of the GPU. `player.status()` has the level, the pictures per second and the time of the GPU per new frame, `player.on = false` shows the video as it is, `player.stop()` ends it.
`play` fails if the GPU is too slow for the video.

- When the video gets another size, call `stop()`, then `play` again with a new canvas.
- A video from another site needs CORS (`crossorigin`), a protected one (DRM) cannot be read.
- The work is done in a worker. If the files of the package come from another site, that needs the unbundled package; else it is done in the page.

## Convert a film or an animation: `frames`

```ts
import { Interpolator } from 'rife.cpp';

const rife = await Interpolator.open({ model, width, height });
for await (const frame of rife.frames(decoded, { fps: 60, source: { fps: '24000/1001', precision: 0.001 } })) {
  encoder.encode(frame); // a VideoEncoder of WebCodecs, or a canvas
  frame.close();
}
rife.close();
```

`decoded` is an `AsyncIterable<VideoFrame>` in the order of the timestamps, all of one size: the output of a `VideoDecoder`, or drawings with `new VideoFrame(canvas, { timestamp })`. `fps` is the new rate, `60` or `'24000/1001'`, or `'2x'` for twice as many.

`source` is what the file says of its film. `fps` is its rate, or the mean if its frames last differently long; every demuxer has it. `precision` is the time in seconds to which the file rounds: 0.001 in WebM and Matroska, and nothing to say for MP4.
With it a frame counts as the one that it was before the file rounded its time.

- Every frame is read and prepared once, the next one while the GPU computes. `frames` closes those that go in; close those that come out. Only a few are open at a time, however long the film is.
- Nothing is computed across a cut, or where a frame is repeated: the frame before stays.
- `break`, or `return()`, ends `decoded` too and frees everything.
- An encoder takes frames faster than it encodes them: wait while `encoder.encodeQueueSize` is high.

## One picture between two: `interpolate`

```ts
const [first, second] = await Promise.all(['1.png', '2.png'].map(async (url) => createImageBitmap(await (await fetch(url)).blob())));
const rife = await Interpolator.open({ model, width: first.width, height: first.height });
const middle = await rife.interpolate(first, second, 0.5); // an ImageBitmap
```

`Interpolator.open({ model, width, height, level, device })` compiles the network for pictures of one size, which takes some seconds the first time.

`interpolate(from, to, t)` takes an `ImageBitmap`, `VideoFrame`, canvas, `ImageData`, `<img>`, `<video>` or `GPUTexture`, and a time between 0 and 1. A fourth argument, a canvas or a `GPUTexture`, gets the picture instead of a
new `ImageBitmap`; that is the fast way, because the picture stays on the GPU. For textures, share the device: `rife.device`, or one of your own from `adapter.requestDevice(needs(adapter))`.

- `interpolate(from, to, t, target, outputs)`: with `1` for `outputs` you say that no other picture comes between the two. It is computed for its own time then, a little sharper; several share work. `frames` does that itself.
- An `ImageBitmap` or `VideoFrame` that comes again is not read again: keep the object for the next pair.
- Close a `VideoFrame` only when the promise is there.
- `level`: `smooth`, `balanced` or `quality` (if not said), or a name of `rife.levels`.
- `close()` gives the memory of the GPU back.

## What a browser needs

`await supported()` says `{ ok, missing, gpu }`. The page has to be on https or localhost, and the browser needs WebGPU with `texture-formats-tier1` or `float32-filterable`. Types: TypeScript 6 or later, which knows WebGPU; before that,
`@webgpu/types`.

License: Apache-2.0. The model above: MODEL_LICENSE, by MODEL_PUBLISHER.
