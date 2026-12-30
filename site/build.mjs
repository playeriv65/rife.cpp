// The whole site: node site/build.mjs <releases> <folder to write> [address of RIFE Kit, if it has a site of its own: https://.../]
// <releases> has the files of the releases on GitHub in folders named like them: models-20261223 and, for the updates of RIFE Kit, v0.2.3 of rife.cpp, and of RIFE Kit (github.com/playeriv65/rife-kit), whose tags
//   are v0.1.0, kit-v0.1.0 with its page (RIFE-Kit-<version>-web.tar.gz), its packages and sha256sum.txt. With the page alone the site offers no packages.
//   index.html, en/   the release page       kit/   RIFE Kit in the browser       files/   packages, models and their catalog
// Beside every file that gets smaller lie .gz and .br, which Caddy and nginx send as they are. Needs `npm ci` here.
import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { copyFileSync, cpSync, existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, extname, join, resolve } from 'node:path';
import { brotliCompressSync, constants, gzipSync } from 'node:zlib';

const here = import.meta.dirname;
const [from, out] = process.argv.slice(2, 4).map((folder) => resolve(folder));
const kit = process.argv[4];
const run = (program, args, more) => execFileSync(program, args, { stdio: 'inherit', ...more });

rmSync(out, { recursive: true, force: true });
mkdirSync(join(out, 'files'), { recursive: true });
const offer = (file) => {
  mkdirSync(dirname(join(out, 'files', file)), { recursive: true });
  copyFileSync(join(from, file), join(out, 'files', file));
};

// The models of the catalog, and the demo of RIFE Kit, under the names of their releases
const catalog = join(here, '../models/models.json');
for (const { url, sha256 } of JSON.parse(readFileSync(catalog, 'utf8')).models) {
  const file = url.split('/releases/download/')[1];
  if (
    createHash('sha256')
      .update(readFileSync(join(from, file)))
      .digest('hex') !== sha256
  )
    throw new Error(`${file} is not the one of the catalog`);
  offer(file);
}
for (const release of readdirSync(from).filter((name) => name.startsWith('models-')))
  for (const name of readdirSync(join(from, release)).filter((name) => /^tears-of-steel.*\.mp4$/.test(name))) offer(join(release, name));
copyFileSync(catalog, join(out, 'files/models.json'));

// The engines that RIFE Kit updates itself with
const engines = join(here, '../updates/engines.json');
if (existsSync(engines)) {
  const { list } = JSON.parse(readFileSync(engines, 'utf8'));
  for (const { packages } of JSON.parse(list).engines) for (const { url } of Object.values(packages)) offer(url.split('/releases/download/')[1]);
  copyFileSync(engines, join(out, 'files/engines.json'));
}

const PAGE = /^RIFE-Kit-[\d.]+-web\.tar\.gz$/;
const kits = readdirSync(from).filter((name) => /^kit-v\d/.test(name));
for (const release of kits) {
  const names = readdirSync(join(from, release)).filter((name) => !PAGE.test(name));
  if (!names.length) continue;
  const sums = readFileSync(join(from, release, 'sha256sum.txt'), 'utf8');
  const unknown = names.filter((name) => name !== 'sha256sum.txt' && !sums.includes(` ${name}\n`));
  if (unknown.length) throw new Error(`sha256sum.txt of ${release} does not have ${unknown}`);
  run('sha256sum', ['--check', '--quiet', 'sha256sum.txt'], { cwd: join(from, release) });
  for (const name of names) offer(join(release, name));
}

// The page of the newest one, and its notes, whose changes the site shows
const newest = kits.sort((a, b) => a.localeCompare(b, 'en', { numeric: true })).at(-1);
const page = newest && readdirSync(join(from, newest)).find((name) => PAGE.test(name));
if (!page) throw new Error(`${from} has no kit-v<version> with RIFE-Kit-<version>-web.tar.gz`);
const packed = mkdtempSync(join(tmpdir(), 'rife-kit-'));
run('tar', ['-xzf', join(from, newest, page), '-C', packed]);
if (!kit) cpSync(join(packed, 'kit'), join(out, 'kit'), { recursive: true });

const env = {
  ...process.env,
  ASTRO_TELEMETRY_DISABLED: '1',
  RIFE_FILES: join(out, 'files'),
  RIFE_KIT_NOTES: join(packed, 'release_notes.md'),
  ...(kit && { RIFE_KIT: kit }),
};
run('npm', ['run', 'build'], { cwd: here, env });
run('cp', ['-r', `${join(here, 'dist')}/.`, out]);
rmSync(packed, { recursive: true });

const TEXTS = new Set(['.html', '.js', '.mjs', '.json', '.wasm', '.svg', '.css', '.otf', '.ttf', '.bin', '.frag']);
for (const { name, parentPath } of [...readdirSync(out, { withFileTypes: true }), ...(kit ? [] : files(join(out, 'kit'))), ...files(join(out, 'en'))]) {
  const path = join(parentPath, name);
  if (!TEXTS.has(extname(name)) || !statSync(path).isFile()) continue;
  const data = readFileSync(path);
  const { BROTLI_PARAM_QUALITY, BROTLI_PARAM_SIZE_HINT } = constants;
  for (const [ending, small] of [
    ['.gz', gzipSync(data, { level: 9 })],
    ['.br', brotliCompressSync(data, { params: { [BROTLI_PARAM_QUALITY]: 11, [BROTLI_PARAM_SIZE_HINT]: data.length } })],
  ])
    if (small.length < 0.95 * data.length) writeFileSync(path + ending, small);
}

function files(folder) {
  return readdirSync(folder, { withFileTypes: true, recursive: true });
}
