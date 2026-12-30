// Model files of the site, kept in the browser (Cache API) once they were read: the next film needs no network. A file is known by its hash, so an update is another one, and the same file at another address is not read again.
/** A model file of a site */
export interface File {
  url: string;
  sha256: string;
}
const NAME = 'rife-models';
export const RESULTS = 'rife-kit'; // the folder of tools.ts in the browser's own files

export const PART = '.part'; // the end of the name of a file that is still written

// A folder in those files, like RESULTS/NAME
export async function folderAt(path: string): Promise<FileSystemDirectoryHandle> {
  let folder = await navigator.storage.getDirectory();
  for (const name of path.split('/')) folder = await folder.getDirectoryHandle(name, { create: true });
  return folder;
}
// A file in the package of the extension is on this computer as it is, and the Cache API does not take its address
const packed = ({ url }: File) => new URL(url, location.href).protocol === 'chrome-extension:';
const key = ({ url, sha256 }: File) => `${new URL(url, location.href).href}?${sha256}`;
const kept = async (cache: Cache, { sha256 }: File) => (await cache.keys()).find(({ url }) => url.endsWith(`?${sha256}`));

export const has = async (file: File): Promise<boolean> => packed(file) || ('caches' in globalThis && !!(await kept(await caches.open(NAME), file)));

export async function remove(file: File): Promise<void> {
  const cache = await caches.open(NAME);
  const there = await kept(cache, file);
  if (there) await cache.delete(there);
}

/** From the browser, else from the network, and then kept in the browser (Cache API). progress: 0 to 1 */
export async function load(file: File, progress?: (share: number) => void, signal?: AbortSignal): Promise<ArrayBuffer> {
  if (packed(file)) return (await fetch(file.url)).arrayBuffer();
  const cache = await caches.open(NAME);
  const there = await kept(cache, file);
  const model = there && (await cache.match(there));
  if (model) return model.arrayBuffer();
  const failed = (why: unknown) => new DOMException(`${file.url}: ${why}`, 'NetworkError');
  // The browser's own store would keep it a second time
  const answer = await fetch(file.url, { signal, cache: 'no-store' }).catch((e: Error) => {
    throw e.name === 'AbortError' ? e : failed(e.message);
  });
  if (!answer.ok || !answer.body) throw failed(answer.status);
  const size = Number(answer.headers.get('content-length'));
  let read = 0;
  const count = new TransformStream<Uint8Array, Uint8Array>({
    transform(part, out) {
      read += part.length;
      if (size) progress?.(Math.min(1, read / size));
      out.enqueue(part);
    },
  });
  const data = await new Response(answer.body.pipeThrough(count)).arrayBuffer();
  const digest = new Uint8Array(await crypto.subtle.digest('SHA-256', data));
  if ([...digest].map((b) => b.toString(16).padStart(2, '0')).join('') !== file.sha256) throw new DOMException(file.url, 'DataError');
  // A browser without room for it still has the file for this film
  await cache.put(key(file), new Response(data)).catch(console.warn);
  return data;
}
