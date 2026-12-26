// The whole site: node site/build.mjs <releases> <folder to write> [address of RIFE Kit, if it gets a site of its own: https://.../]
// <releases> has the files of the releases on GitHub in folders named like them: models-20261223, and kit-v0.1.0 with the packages of RIFE Kit and
//   sha256sum.txt. Without a release of the Kit the page offers no packages.
//   index.html, en/   the release page       kit/   RIFE Kit in the browser       files/   packages, models and their catalog
// Beside every file that gets smaller lie .gz and .br, which Caddy and nginx send as they are. Needs what app/tool/build_web.sh needs, and `npm ci` here.
import { execFileSync } from 'node:child_process';
import { copyFileSync, mkdirSync, readdirSync, readFileSync, statSync, writeFileSync } from 'node:fs';
import { extname, join, resolve } from 'node:path';
import { brotliCompressSync, constants, gzipSync } from 'node:zlib';
import config from './astro.config.mjs';

const here = import.meta.dirname;
const [from, out] = process.argv.slice(2, 4).map((folder) => resolve(folder));
const kit = process.argv[4];
const run = (program, args, more) => execFileSync(program, args, { stdio: 'inherit', ...more });

run(join(here, '../app/tool/build_web.sh'), [from, out, ...(kit ? [`${config.site}/`] : [])]);

for (const release of readdirSync(from).filter((name) => /^kit-v\d/.test(name))) {
  const names = readdirSync(join(from, release));
  const sums = readFileSync(join(from, release, 'sha256sum.txt'), 'utf8');
  const unknown = names.filter((name) => name !== 'sha256sum.txt' && !sums.includes(` ${name}\n`));
  if (unknown.length) throw new Error(`sha256sum.txt of ${release} does not have ${unknown}`);
  run('sha256sum', ['--check', '--quiet', 'sha256sum.txt'], { cwd: join(from, release) });
  mkdirSync(join(out, 'files', release));
  for (const name of names) copyFileSync(join(from, release, name), join(out, 'files', release, name));
}

const env = { ...process.env, ASTRO_TELEMETRY_DISABLED: '1', RIFE_FILES: join(out, 'files'), ...(kit && { RIFE_KIT: kit }) };
run('npm', ['run', 'build'], { cwd: here, env });
run('cp', ['-r', `${join(here, 'dist')}/.`, out]);

const TEXTS = new Set(['.html', '.js', '.mjs', '.json', '.wasm', '.svg', '.css', '.otf', '.ttf', '.bin', '.frag']);
for (const { name, parentPath } of [...readdirSync(out, { withFileTypes: true }), ...files(join(out, 'kit')), ...files(join(out, 'en'))]) {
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
