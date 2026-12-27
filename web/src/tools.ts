// The tools of RIFE Kit in a browser, the actions `video.*` of docs/cli.md: every call has a worker of its own (work.ts). Results lie in the browser's own files until the
// page saves them, so that a long film does not have to fit into the memory.
import { kindOf, type Job, type Made } from './convert.js';
import type { Facts } from './film.js';
import { folderAt, PART, RESULTS, type File } from './store.js';
import type { Answer, Asked, Shots } from './work.js';

class Work {
  private readonly worker = new Worker(new URL('work.js', import.meta.url), { type: 'module' });
  private waiting?: PromiseWithResolvers<unknown>;
  told: (fraction: number, remaining?: number) => void = () => {};
  without: (notKept: string[]) => void = () => {};

  constructor() {
    this.worker.onmessage = ({ data }: MessageEvent<Answer>) => {
      if ('fraction' in data) return this.told(data.fraction, data.remaining);
      if ('notKept' in data) return this.without(data.notKept);
      const waiting = this.waiting;
      this.waiting = undefined;
      if ('done' in data) waiting?.resolve(data.done);
      else waiting?.reject(new DOMException(data.failed.message, data.failed.name));
    };
    this.worker.onerror = ({ message }) => this.waiting?.reject(new DOMException(message, 'internal'));
  }
  ask<T>(asked: Asked): Promise<T> {
    this.waiting = Promise.withResolvers();
    this.worker.postMessage(asked);
    return this.waiting.promise as Promise<T>;
  }
  // Lets it end what it does, and delete what is not whole
  stop(): void {
    this.worker.postMessage({ do: 'stop' } satisfies Asked);
  }
  end(): void {
    this.worker.terminate();
    this.waiting?.reject(new DOMException('stopped', 'AbortError'));
  }
}

export async function probe(input: string): Promise<Facts> {
  const work = new Work();
  try {
    return await work.ask<Facts>({ do: 'probe', input });
  } finally {
    work.end();
  }
}

// Files of this page. Those of pages that are gone are deleted by the next one: every page holds a lock with the name of its folder
let own: Promise<string> | undefined;
let made = 0;
const results = new Map<string, string>(); // by URL: names in the folder

const folder = (): Promise<string> =>
  (own ??= (async () => {
    const name = crypto.randomUUID();
    await new Promise<void>((held) => void navigator.locks.request(`${RESULTS} ${name}`, () => (held(), new Promise(() => {}))));
    const alive = new Set((await navigator.locks.query()).held?.map((l) => l.name));
    for await (const old of (await folderAt(RESULTS)).keys())
      if (!alive.has(`${RESULTS} ${old}`)) await (await folderAt(RESULTS)).removeEntry(old, { recursive: true }).catch(console.warn);
    return name;
  })());

// While something is computed or not saved yet, the browser asks before it closes the page
const unsaved = new Set<unknown>();
const warn = (e: Event) => e.preventDefault();
function keep(what: unknown, wanted: boolean): void {
  if (wanted) unsaved.add(what);
  else unsaved.delete(what);
  if (unsaved.size) addEventListener('beforeunload', warn);
  else removeEventListener('beforeunload', warn);
}

export interface Result extends Made {
  output: string; // a URL
  size_mb: number;
}

// Lets a worker write FOLDER/FILE. name: of the input
async function write(
  [folder, file]: [string, string],
  input: string,
  name: string,
  model: File,
  job: Job,
  progress: (fraction: number, remaining?: number) => void,
  notKept: (what: string[]) => void,
  signal: AbortSignal,
): Promise<{ done: Made; url: string; size: number }> {
  signal.throwIfAborted();
  const work = new Work();
  [work.told, work.without] = [progress, notKept];
  const stop = () => work.stop();
  signal.addEventListener('abort', stop);
  try {
    const from = { ...model, url: new URL(model.url, document.baseURI).href }; // a worker has another base
    const done = await work.ask<Made>({ do: 'convert', input, folder, file, name, model: from, job });
    return { done, ...(await addressOf(folder, file, kindOf(name))) };
  } finally {
    signal.removeEventListener('abort', stop);
    work.end();
  }
}
async function addressOf(folder: string, file: string, kind: string): Promise<{ url: string; size: number }> {
  const whole = await (await (await folderAt(folder)).getFileHandle(file)).getFile();
  // The browser goes by the type and not by the content
  return { url: URL.createObjectURL(whole.slice(0, whole.size, kind === 'mp4' ? 'video/mp4' : 'video/x-matroska')), size: whole.size };
}

// name: of the input
export async function interpolate(
  input: string,
  name: string,
  model: File,
  job: Job,
  progress: (fraction: number, remaining?: number) => void,
  notKept: (what: string[]) => void, // before the work begins, in the words of docs/cli.md; not called if everything is kept
  signal: AbortSignal,
): Promise<Result> {
  const file = `${++made}`;
  const work = {};
  keep(work, true);
  try {
    const { done, url, size } = await write([`${RESULTS}/${await folder()}`, file], input, name, model, job, progress, notKept, signal);
    results.set(url, file);
    keep(url, true);
    return { ...done, output: url, size_mb: size / 1e6 };
  } finally {
    keep(work, false);
  }
}

// `video.compare` for a film of the site. Its results stay in the browser, those that belong together in one `set`
const COMPARISONS = 'rife-kit-comparisons';
export async function compare(
  input: string,
  model: File,
  job: Job,
  set: string,
  file: string,
  progress: (fraction: number, remaining?: number) => void,
  signal: AbortSignal,
): Promise<string> {
  return (await write([`${COMPARISONS}/${set}`, file], input, file, model, job, progress, () => {}, signal)).url;
}

// The address of a comparison that is there. Deletes all of other sets, and what a page that is gone has not finished: what is being written cannot be deleted
export async function compared(set: string, file: string): Promise<string | undefined> {
  const all = await folderAt(COMPARISONS);
  for await (const old of all.keys()) if (old !== set) await all.removeEntry(old, { recursive: true }).catch(console.warn);
  const own = await folderAt(`${COMPARISONS}/${set}`);
  let there = false;
  for await (const name of own.keys()) {
    there ||= name === file;
    if (name.endsWith(PART)) await own.removeEntry(name).catch(console.warn);
  }
  return there ? (await addressOf(`${COMPARISONS}/${set}`, file, kindOf(file))).url : undefined;
}

// Among the downloads of the browser
export function save(output: string, name: string): void {
  const link = document.createElement('a');
  [link.href, link.download] = [output, name];
  link.click();
  keep(output, false);
}

// Deletes a result; its URL is gone with it
export async function release(output: string): Promise<void> {
  const file = results.get(output);
  if (!file) return;
  results.delete(output);
  keep(output, false);
  URL.revokeObjectURL(output);
  await (await folderAt(`${RESULTS}/${await folder()}`)).removeEntry(file);
}

// Pictures of a video, `fps` per second from `start` on, as RGBA in rows without gaps; nothing at the end
export class Frames {
  private readonly work = new Work();
  private opened: Promise<unknown> | undefined;
  constructor(
    private readonly input: string,
    private readonly shots: Shots,
  ) {}
  async next(): Promise<Uint8Array | undefined> {
    await (this.opened ??= this.work.ask({ do: 'open', input: this.input, shots: this.shots }));
    const pixels = await this.work.ask<ArrayBuffer | undefined>({ do: 'next' });
    return pixels && new Uint8Array(pixels);
  }
  stop(): void {
    this.work.end();
  }
}
