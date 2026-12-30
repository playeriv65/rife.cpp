// The worker of tools.ts: decoding, the network and encoding go on while the page does something else, and also while it lies behind others.
import { convert, type Job, type Made } from './convert.js';
import { type Facts, Failure, Film } from './film.js';
import { VideoSampleSink } from './mediabunny.js';
import type { StreamTargetChunk } from './mediabunny.js';
import { NewRate } from './new_rate.js';
import { folderAt, load, PART, type File } from './store.js';

export interface Shots {
  start: number; // s
  fps: number;
  width: number;
  height: number;
}
// What the page may ask for, once per worker, except for `next`
export type Asked =
  | { do: 'probe'; input: string }
  | { do: 'convert'; input: string; folder: string; file: string; name: string; model: File; job: Job }
  | { do: 'open'; input: string; shots: Shots }
  | { do: 'next' }
  | { do: 'stop' };
export type Answer =
  | { done: Facts | Made | ArrayBuffer | undefined }
  | { failed: { name: string; message: string } }
  | { fraction: number; remaining?: number }
  | { notKept: string[] }
  | { grows: string; seconds: number } // the type of what `part`s make, a second file for the player
  | { part: Uint8Array<ArrayBuffer> };

const stop = new AbortController();
let shots: AsyncGenerator<ArrayBuffer, void, unknown> | undefined;

const plan = async () => WebAssembly.compileStreaming(fetch(new URL('plan.wasm', import.meta.url)));

// In a worker only, and not in the library that TypeScript has for pages
interface Access {
  write(data: Uint8Array, options: { at: number }): number;
  close(): void;
}
// The file has its name when it is whole
async function write(folder: string, file: string): Promise<{ to: WritableStream<StreamTargetChunk>; close(keep: boolean): Promise<void> }> {
  const directory = await folderAt(folder);
  const handle = (await directory.getFileHandle(file + PART, { create: true })) as FileSystemFileHandle & {
    createSyncAccessHandle(): Promise<Access>;
    move(to: FileSystemDirectoryHandle, name: string): Promise<void>; // Safari has no form without the folder
  };
  const access = await handle.createSyncAccessHandle();
  return {
    to: new WritableStream({
      write({ data, position }) {
        if (access.write(data, { at: position }) !== data.length) throw new DOMException('the file has not taken everything', 'QuotaExceededError');
      },
    }),
    async close(keep) {
      access.close();
      if (keep) await handle.move(directory, file);
      else await directory.removeEntry(file + PART);
    },
  };
}

async function* pictures(input: string, { start, fps, width, height }: Shots): AsyncGenerator<ArrayBuffer, void, unknown> {
  const film = await Film.open(input, await NewRate.open(await plan()));
  try {
    const canvas = new OffscreenCanvas(width, height);
    const context = canvas.getContext('2d', { willReadFrequently: true, alpha: false })!;
    context.imageSmoothingQuality = 'medium';
    const first = await film.video.getFirstTimestamp();
    // The last frame whose time is not later; 2 ms because Matroska rounds the times
    const times = (function* () {
      for (let n = 0; start + n / fps < film.seconds - 0.002; ++n) yield first + start + n / fps + 0.002;
    })();
    for await (const sample of new VideoSampleSink(film.video).samplesAtTimestamps(times)) {
      if (!sample) continue;
      sample.draw(context, 0, 0, width, height);
      sample.close();
      yield context.getImageData(0, 0, width, height).data.buffer as ArrayBuffer;
    }
  } finally {
    film.close();
  }
}

async function answer(asked: Asked): Promise<Facts | Made | ArrayBuffer | undefined> {
  switch (asked.do) {
    case 'probe': {
      const film = await Film.open(asked.input, await NewRate.open(await plan()));
      film.close();
      return film.facts;
    }
    case 'convert': {
      const compiled = await plan();
      const rates = await NewRate.open(compiled);
      const film = await Film.open(asked.input, rates);
      const file = await write(asked.folder, asked.file);
      let whole = false;
      try {
        const model = await load(asked.model, undefined, stop.signal);
        const made = await convert(
          film,
          asked.job,
          { model, plan: compiled, rates },
          asked.name,
          file.to,
          (told) => postMessage(told satisfies Answer),
          (notKept) => postMessage({ notKept } satisfies Answer),
          stop.signal,
          (grows, seconds) => postMessage({ grows, seconds } satisfies Answer),
          (part) => postMessage({ part } satisfies Answer),
        );
        whole = true;
        return made;
      } finally {
        film.close();
        await file.close(whole);
      }
    }
    case 'open':
      shots = pictures(asked.input, asked.shots);
      return undefined;
    case 'next':
      return (await shots!.next()).value ?? undefined;
    case 'stop':
      stop.abort();
      return undefined;
  }
}

onmessage = async ({ data }: MessageEvent<Asked>) => {
  try {
    const done = await answer(data);
    if (data.do !== 'stop') postMessage({ done } satisfies Answer, { transfer: done instanceof ArrayBuffer ? [done] : [] });
  } catch (e) {
    const { name, message } = e as Error;
    postMessage({ failed: { name: e instanceof Failure || e instanceof DOMException ? name : 'internal', message } } satisfies Answer);
  }
};
