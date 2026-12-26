// The files of web/, of one more folder as /data and of a third as /players, for a browser on this machine or behind a tunnel. PUT writes into the second.
import { createReadStream, mkdirSync, statSync } from 'node:fs';
import { writeFile } from 'node:fs/promises';
import { createServer } from 'node:http';
import { dirname, extname, join, posix } from 'node:path';

const TYPES = {
  '.html': 'text/html',
  '.js': 'text/javascript',
  '.mjs': 'text/javascript',
  '.svg': 'image/svg+xml',
  '.wasm': 'application/wasm',
  '.json': 'application/json',
  '.mp4': 'video/mp4',
  '.css': 'text/css',
  '.vtt': 'text/vtt',
  '.m3u8': 'application/vnd.apple.mpegurl',
};

export function serve(port, data, players) {
  const web = join(import.meta.dirname, '..');
  const server = createServer(async (request, answer) => {
    const path = posix.normalize(decodeURIComponent(new URL(request.url, 'http://localhost').pathname).replaceAll('\\', '/'));
    const file = path.startsWith('/data/')
      ? join(data, path.slice(6))
      : players && path.startsWith('/players/')
        ? join(players, path.slice(9))
        : join(web, path);
    if (request.method === 'PUT' && path.startsWith('/data/')) {
      const parts = [];
      for await (const p of request) parts.push(p);
      mkdirSync(dirname(file), { recursive: true });
      await writeFile(file, Buffer.concat(parts));
      return answer.end();
    }
    if (path === '/empty') return answer.setHeader('content-type', 'text/html').end('<!doctype html><title>rife</title>');
    const size = statSync(file, { throwIfNoEntry: false })?.size;
    if (size === undefined) return answer.writeHead(404).end();
    answer.setHeader('content-type', TYPES[extname(file)] ?? 'application/octet-stream');
    // Browsers ask for videos in ranges
    const range = /bytes=(\d+)-(\d*)/.exec(request.headers.range ?? '');
    if (!range) return createReadStream(file).pipe(answer.setHeader('content-length', size));
    const [start, end] = [Number(range[1]), range[2] ? Number(range[2]) : size - 1];
    answer.writeHead(206, { 'content-range': `bytes ${start}-${end}/${size}`, 'content-length': end - start + 1 });
    return createReadStream(file, { start, end }).pipe(answer);
  });
  return new Promise((done) => server.listen(port, '127.0.0.1', () => done(server)));
}
