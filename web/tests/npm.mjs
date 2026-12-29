// The package for npm in a project of somebody else: node tests/npm.mjs MODEL [FOLDER], after `npm run package`. Packs it, installs it into an empty project (tests/npm), checks the types, builds that with
// Vite and webpack, and compares a picture with what the engine makes of the same two: in Vite's own server, in both builds, and in a page without any tool. With a window (RIFE_CHROME_WINDOW)
// also as an ImageBitmap, and a video is played: Chrome without one has no canvas for WebGPU on Linux. The browser is that of tools/browser.mjs; RIFE_FFMPEG makes the film. FOLDER: keeps the project and the pictures
import assert from 'node:assert/strict';
import { execFileSync, spawn } from 'node:child_process';
import { createHash } from 'node:crypto';
import { cpSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { free, Page, start } from '../tools/browser.mjs';
import { serve } from '../tools/serve.mjs';

const [model, folder] = process.argv.slice(2);
if (!model) throw new Error('usage: node tests/npm.mjs MODEL [FOLDER]');
const web = join(import.meta.dirname, '..');
const app = folder ? resolve(folder) : mkdtempSync(join(tmpdir(), 'rife-npm-'));
const [WIDTH, HEIGHT] = [640, 360];
const canvases = !!process.env.RIFE_CHROME_WINDOW;
const run = (command, args, cwd = app) => execFileSync(command, args, { cwd, encoding: 'utf8', stdio: ['ignore', 'pipe', 'inherit'] });

mkdirSync(app, { recursive: true });
const [packed] = JSON.parse(run('npm', ['pack', join(web, 'package'), '--json', '--silent', '--pack-destination', app]));
console.log(`${packed.filename}: ${packed.size} bytes, ${packed.unpackedSize} unpacked, ${packed.entryCount} files`);
cpSync(join(web, 'tests/npm'), app, { recursive: true });
writeFileSync(join(app, 'package.json'), JSON.stringify({ private: true, type: 'module' }));
run('npm', ['install', '--silent', '--no-audit', '--no-fund', 'vite', 'webpack', 'webpack-cli', 'typescript', `./${packed.filename}`]);
mkdirSync(join(app, 'public'), { recursive: true });
cpSync(model, join(app, 'public/model.gguf'));
const pattern = `testsrc2=size=${WIDTH}x${HEIGHT}:rate=24:duration=4`;
run(process.env.RIFE_FFMPEG ?? 'ffmpeg', [
  '-v',
  'error',
  '-f',
  'lavfi',
  '-i',
  pattern,
  '-c:v',
  'libvpx-vp9',
  '-g',
  '24',
  '-pix_fmt',
  'yuv420p',
  '-y',
  'public/film.webm',
]);

run('npx', ['tsc']);
run('npx', ['vite', 'build']);
run('npx', ['webpack', '--mode', 'production', '--entry', './js/main.js', '--output-path', 'webpack']);
const page = readFileSync(join(app, 'index.html'), 'utf8');
const script = '<script type="module" src="/src/main.ts"></script>';
assert(page.includes(script));
for (const [way, own] of [
  ['webpack', '<script type="module" src="main.js"></script>'],
  ['plain', '<script type="importmap">{"imports":{"rife.cpp":"./rife.cpp/dist/index.js"}}</script><script type="module" src="main.js"></script>'],
]) {
  mkdirSync(join(app, way), { recursive: true });
  cpSync(join(app, 'public'), join(app, way), { recursive: true });
  writeFileSync(join(app, way, 'index.html'), page.replace(script, own));
}
cpSync(join(app, 'js/main.js'), join(app, 'plain/main.js'));
cpSync(join(app, 'node_modules/rife.cpp'), join(app, 'plain/rife.cpp'), { recursive: true });

const file = { url: 'model.gguf', sha256: createHash('sha256').update(readFileSync(model)).digest('hex') };
const chrome = await start(['--autoplay-policy=no-user-gesture-required']);
const port = free();
const server = await serve(port, app);
let engine; // its pictures
let failed = false;

// What the engine makes of the same planes, in each of the forms among which it takes the faster one (src/sharing.ts): they round differently
const FORMS = [false, true].flatMap((sharedInBuffer) => [false, true].map((mapsInImages) => ({ sharedInBuffer, mapsInImages })));
const planes = (rgba) => Buffer.concat([0, 1, 2].map((c) => Buffer.from(Uint8Array.from({ length: rgba.length / 4 }, (_, i) => rgba[4 * i + c]))));
async function made(a, b) {
  writeFileSync(join(app, '0.bin'), planes(a));
  writeFileSync(join(app, '1.bin'), planes(b));
  cpSync(model, join(app, 'model.gguf'));
  const page = await Page.open(chrome.port, `http://localhost:${port}/empty`);
  const all = [];
  for (const form of FORMS) {
    const options = { video: { width: WIDTH, height: HEIGHT, rgb: true }, fullRange: true, realtime: false, ...form };
    writeFileSync(join(app, 'case.json'), JSON.stringify({ options, frames: 2, calls: [{ a: 0, b: 1, t: 0.5, level: 0 }] }));
    await page.evaluate("import('/tests/page.js').then((m) => m.frames('/data'))");
    all.push(readFileSync(join(app, 'out/0')));
  }
  await page.close();
  return all;
}

try {
  for (const [way, args] of [
    ['vite, its server', ['--force']],
    ['vite', ['preview']],
    ['webpack', ['preview', '--outDir', 'webpack']],
    ['no bundler', ['preview', '--outDir', 'plain']],
  ]) {
    const at = free();
    const vite = spawn(process.execPath, ['node_modules/vite/bin/vite.js', ...args, '--port', `${at}`, '--strictPort'], {
      cwd: app,
      stdio: ['ignore', 'ignore', 'inherit'],
    });
    for (let i = 0; i < 100 && !(await fetch(`http://localhost:${at}/`).catch(() => undefined)); ++i) await new Promise((done) => setTimeout(done, 200));
    try {
      const page = await Page.open(chrome.port, `http://localhost:${at}/`);
      const { a, b, made: middle, kinds, level, support } = await page.evaluate(`test.pictures(${JSON.stringify(file)}, ${canvases})`);
      const [first, second, picture] = [a, b, middle].map((all) => Buffer.from(all, 'base64'));
      engine ??= await made(first, second);
      const n = WIDTH * HEIGHT;
      const own = planes(picture);
      assert.deepEqual(
        [...engine, own].map((all) => all.length),
        Array(FORMS.length + 1).fill(3 * n),
      );
      const different = engine.map((all) => all.reduce((sum, value, i) => sum + (value !== own[i]), 0));
      const moved = planes(first).reduce((sum, value, i) => sum + Math.abs(value - own[i]), 0);
      if (folder) for (const [name, all] of Object.entries({ first, second, picture })) writeFileSync(join(app, `out/${name}.rgba`), all);
      const sequence = canvases && (await page.evaluate(`test.sequence(${JSON.stringify(file)})`));
      const seen = canvases && (await page.evaluate(`test.film(${JSON.stringify(file)}, 8)`));
      console.log(
        `${way}: level ${level}, ${support.gpu.vendor} ${support.gpu.architecture}, of ${3 * n} values ${different.join(', ')} differ from the forms of the engine;`,
        JSON.stringify({ ...kinds, film: seen, sequence }),
      );
      await page.close();
      assert(different.includes(0), 'the engine makes another picture');
      assert(moved / (3 * n) > 1, 'the picture is that at the beginning');
      assert.deepEqual(
        Object.entries(kinds).filter(([, right]) => !right),
        [],
      );
      if (!canvases) continue;
      const { film, between, double, stays, stopped } = sequence;
      const steps = (count, fps) => Array.from({ length: count }, (_, n) => Math.round((1e6 * n) / fps));
      assert.deepEqual(film.times, steps(30, 60)); // half a second
      assert.equal(film.uploads, 12, 'a frame is read more than once');
      assert(film.most <= 4, `${film.most} frames of the input are open at a time`);
      assert(between.mean < 0.1, 'a frame of a film is not that between the two pictures');
      assert.equal(double.times.length, 12);
      assert.deepEqual(
        stays.flatMap((same, i) => (same ? [i] : [])),
        [5, 7, 8, 9, 10, 11],
        'the frame before the cut stays, and the picture behind it, which is always the same',
      );
      for (const one of [film, double, stopped]) assert.deepEqual([one.ended, one.open], [true, 0], 'something is left open');
      assert(seen.apart, 'the video is not drawn in a worker');
      assert(seen.ms > 0 && seen.stopped, 'the video has no new frames');
    } catch (e) {
      failed = true;
      console.error(`${way}: ${e.message}`);
    } finally {
      const ended = new Promise((done) => vite.once('exit', done));
      vite.kill(); // it serves a project once at a time
      await ended;
    }
  }
} finally {
  server.closeAllConnections();
  server.close();
  await chrome.stop();
  if (!folder) rmSync(app, { recursive: true, force: true });
}
process.exitCode = failed ? 1 : 0;
