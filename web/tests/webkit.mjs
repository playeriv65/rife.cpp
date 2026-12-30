// RIFE Kit as a web page (the folder that app/tool/build_web.sh writes) in Safari on this Mac: what WebKit's compiler says to every kernel of every level, then the test
// of the speed and the demo. node tests/webkit.mjs FOLDER. Needs `safaridriver --enable`. Used by .github/workflows/webkit.yml.
// The simulator of an iPhone is of no use here: WebKit has no WebGPU in it (Source/WebGPU/WebGPU/HardwareCapabilities.mm, isSupportedEnvironment)
import { spawn } from 'node:child_process';
import { copyFileSync, existsSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { serve } from '../tools/serve.mjs';
import { App } from './app.mjs';

const folder = resolve(process.argv[2]);
const sleep = (ms) => new Promise((done) => setTimeout(done, ms));
const PORT = 4567;
const home = `http://localhost:${PORT + 1}/`;
const server = await serve(PORT + 1, folder);
// GitHub's Macs have no decoder for AV1, though Safari says that it plays it
for (const name of readdirSync(join(folder, 'files'))) {
  const demo = join(folder, 'files', name, 'tears-of-steel');
  if (existsSync(`${demo}-h264.mp4`)) copyFileSync(`${demo}-h264.mp4`, `${demo}.mp4`);
}
let failures = 0;

// In a page of its own beside that of RIFE Kit: opens the network for one size of video on a device without some of its features, and prepares and times every level
async function probe(put) {
  const said = { agent: navigator.userAgent, tries: [] };
  const engine = new URL('engine/', document.baseURI).href;
  const [{ needs, Rife }, { rates }, { models }] = await Promise.all([
    import(`${engine}rife.js`),
    import(`${engine}kit.js`),
    fetch(new URL('../../files/models.json', document.baseURI)).then((a) => a.json()),
  ]);
  const { url } = models.find((m) => m.tags.includes('recommended'));
  const model = await (await fetch(new URL(`../../files/${url.split('/releases/download/')[1]}`, document.baseURI))).arrayBuffer();
  const plan = await WebAssembly.compileStreaming(fetch(`${engine}plan.wasm`));
  const open = () => navigator.gpu?.requestAdapter({ powerPreference: 'high-performance' });
  const first = await open();
  if (!first) return put({ ...said, done: true, missing: navigator.gpu ? 'an adapter' : 'navigator.gpu' });
  said.features = [...first.features].sort().join(' ');
  said.limits = [];
  for (const name in first.limits) said.limits.push(`${name} ${first.limits[name]}`);
  for (const without of [[], ['shader-f16'], ['texture-formats-tier1']]) {
    const adapter = await open();
    const wanted = needs(adapter);
    wanted.requiredFeatures = wanted.requiredFeatures.filter((f) => !without.includes(f));
    const device = await adapter.requestDevice(wanted);
    const errors = [];
    const took = [];
    device.addEventListener('uncapturederror', ({ error }) => errors.push(`${error.constructor.name}: ${error.message}`));
    device.lost.then(({ reason, message }) => reason === 'destroyed' || errors.push(`lost: ${message}`));
    const { warn } = console;
    console.warn = (...all) => errors.push(all.join(' '));
    const compile = device.createComputePipelineAsync.bind(device);
    device.createComputePipelineAsync = async (d) => {
      const start = performance.now();
      const made = await compile(d);
      took.push([Math.round(performance.now() - start), d.label]);
      return made;
    };
    const levels = [];
    try {
      const rife = await Rife.open(device, { model, plan, video: { width: 1920, height: 1080, rgb: false }, fullRange: true, calm: true });
      for (const [i, { name }] of rife.levels.entries()) {
        await put({ ...said, now: `${name} without [${without}]`, levels, errors, pipelines: took.length });
        levels.push(
          await rife.time(i).then(
            (ms) => `${name}: ${ms.toFixed(1)} ms`,
            (e) => (errors.push(`${name}: ${e.name}: ${e.message}`), `${name}: failed`),
          ),
        );
      }
      rife.destroy();
    } catch (e) {
      errors.push(`${e.name}: ${e.message}`);
    }
    device.destroy();
    console.warn = warn;
    said.tries.push({ without, levels, errors: [...new Set(errors)], pipelines: took.length, slowest: took.sort(([a], [b]) => b - a).slice(0, 5) });
  }
  await put(said);
  said.rates = await rates().catch((e) => `${e.name}: ${e.message}`);
  return put({ ...said, done: true });
}
const result = join(folder, 'webkit.json');
const [, base] = /<base href="([^"]+)">/.exec(readFileSync(join(folder, 'kit/index.html'), 'utf8'));
const put = `(said) => fetch('/data/webkit.json', { method: 'PUT', body: JSON.stringify(said) })`;
writeFileSync(
  join(folder, 'kit/webkit.html'),
  `<!doctype html><base href="${base}"><title>probe</title><script type="module">const put = ${put};(${probe})(put).catch((e) => put({ done: true, failed: e.name + ': ' + e.message + e.stack }));</script>`,
);
async function probed(seconds) {
  const read = () => (existsSync(result) ? JSON.parse(readFileSync(result, 'utf8') || '{}') : {});
  for (let i = 0; i < seconds && !read().done; ++i) await sleep(1000);
  const said = read();
  rmSync(result, { force: true });
  if (!said.done || said.failed || said.missing || said.tries.some((t) => t.errors.length) || typeof said.rates === 'string') ++failures;
  console.log(JSON.stringify(said, null, 1));
}

// With what tests/app.mjs asks of a page of Chrome
class Safari {
  static async open() {
    const driver = spawn('safaridriver', ['-p', PORT], { stdio: 'inherit' });
    const safari = Object.assign(new Safari(), { driver });
    for (let i = 0; i < 60; ++i) {
      const { value } = await fetch(`http://localhost:${PORT}/status`).then(
        (a) => a.json(),
        () => ({}),
      );
      if (value?.ready) break;
      await sleep(1000);
    }
    const { sessionId } = await safari.call('POST', '/session', { capabilities: { alwaysMatch: { browserName: 'safari' } } });
    safari.session = `/session/${sessionId}`;
    return safari;
  }
  async call(method, path, body) {
    const answer = await fetch(`http://localhost:${PORT}${path}`, { method, ...(body && { body: JSON.stringify(body) }) });
    const { value } = await answer.json();
    if (value?.error) throw new Error(`${path}: ${value.error}: ${value.message}`);
    return value;
  }
  to(url) {
    return this.call('POST', `${this.session}/url`, { url });
  }
  receive() {}
  evaluate(expression) {
    return this.call('POST', `${this.session}/execute/sync`, { script: `return (${expression});`, args: [] });
  }
  send(_, { type, x, y }) {
    const action = {
      mouseMoved: { type: 'pointerMove', duration: 0, x: Math.round(x), y: Math.round(y) },
      mousePressed: { type: 'pointerDown', button: 0 },
      mouseReleased: { type: 'pointerUp', button: 0 },
    }[type];
    return this.call('POST', `${this.session}/actions`, { actions: [{ type: 'pointer', id: 'mouse', actions: [action] }] });
  }
  async close() {
    await this.call('DELETE', this.session).catch(() => {});
    this.driver.kill();
  }
}

// The test of the speed and the demo, with the log of the page
async function used(safari) {
  await safari.to(`${home}empty`);
  await safari.evaluate(`localStorage.setItem('rife-kit', JSON.stringify({ language: 'zh' }))`);
  await safari.to(`${home}data/kit/index.html?log`);
  const app = new App(safari);
  const log = `document.querySelector('#log pre').textContent`;
  try {
    await app.ready();
    await safari.evaluate(`[...document.querySelectorAll('#log button')].at(-1).click()`);
    await app.sees('可以运行 RIFE');
    await app.click('测速');
    await app.sees('重新测速', 600);
    await app.click('播放器');
    await app.click('播放演示');
    // In two halves, computed and saved before, then as a film that gets its new frames while it plays
    await app.until(
      `(() => { const v = document.querySelector('video'); return v?.loop && !v.paused && v.currentTime > 0.2; })()`,
      'the whole comparison',
      180,
    );
    await app.wake();
    if (!(await safari.evaluate(app.place('MEMC')))) await app.click('左右对比');
    await app.click('关');
    await app.until(`document.querySelector('canvas[style*="visible"]')`, 'a new frame', 60);
    await sleep(5000);
    console.log('the speed is tested, the comparison plays and the demo has new frames');
    console.log(await safari.evaluate(log));
    await safari.to(`${home}data/kit/index.html?log`);
    await app.ready();
    await app.sees('可以运行 RIFE');
    await safari.evaluate(`[...document.querySelectorAll('#log button')].find((b) => /^(Why slow|为什么慢)$/.test(b.textContent)).click()`);
    await app.until(`/page: done\\n| error: /.test(${log})`, 'why it takes as long', 300);
  } catch (e) {
    ++failures;
    console.log(`FAILED: ${e.message}`);
  }
  console.log(await safari.evaluate(log));
}

const safari = await Safari.open();
try {
  await safari.to(`${home}data/kit/webkit.html`);
  await probed(1500);
  await used(safari);
} finally {
  await safari.close();
}
server.close();
process.exit(failures ? 1 : 0);
