// RIFE Kit as a web page in Safari, on a Mac or in the simulator of an iPhone: what its GPU is, and what WebKit's compiler says to every kernel of every level.
// node tests/webkit.mjs ADDRESS [SHOTS], the address of the page of RIFE Kit. RIFE_IOS=26.2: in the simulator, which has to run. Used by .github/workflows/webkit.yml
import { spawn } from 'node:child_process';
import { mkdirSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';

const [address, shots] = process.argv.slice(2);
const ios = process.env.RIFE_IOS;
const sleep = (ms) => new Promise((done) => setTimeout(done, ms));
const port = 4567;
const driver = spawn('safaridriver', ['-p', port], { stdio: 'inherit' });
await sleep(3000);

async function call(method, path, body) {
  const answer = await fetch(`http://localhost:${port}${path}`, { method, ...(body && { body: JSON.stringify(body) }) });
  const { value } = await answer.json();
  if (value?.error) throw new Error(`${path}: ${value.error}: ${value.message}`);
  return value;
}

// In the page: opens the network for one size of video on a device without some of its features, and prepares every level. Returns what failed
const probe = async (without, width, height) => {
  const engine = new URL('engine/', document.baseURI).href;
  const [{ needs, Rife }, models] = await Promise.all([
    import(`${engine}rife.js`),
    fetch(new URL('../../files/models.json', document.baseURI)).then((a) => a.json()),
  ]);
  const { url } = models.models.find((m) => m.tags.includes('recommended'));
  const file = new URL(`../../files/${url.split('/releases/download/')[1]}`, document.baseURI);
  const [model, plan] = await Promise.all([
    fetch(file).then((a) => a.arrayBuffer()),
    fetch(`${engine}plan.wasm`)
      .then((a) => a.arrayBuffer())
      .then((b) => WebAssembly.compile(b)),
  ]);
  const adapter = await navigator.gpu.requestAdapter({ powerPreference: 'high-performance' });
  const wanted = needs(adapter);
  wanted.requiredFeatures = wanted.requiredFeatures.filter((f) => !without.includes(f));
  const device = await adapter.requestDevice(wanted);
  const errors = [];
  const pipelines = [];
  device.addEventListener('uncapturederror', ({ error }) => errors.push(`${error.constructor.name}: ${error.message}`));
  device.lost.then(({ reason, message }) => reason === 'destroyed' || errors.push(`lost: ${message}`));
  const compile = device.createComputePipelineAsync.bind(device);
  device.createComputePipelineAsync = async (d) => {
    const start = performance.now();
    const made = { name: d.label };
    pipelines.push(made);
    try {
      const p = await compile(d);
      made.ms = Math.round(performance.now() - start);
      return p;
    } catch (e) {
      const { messages } = await d.compute.module.getCompilationInfo();
      made.error = `${e.name} (${e.reason}): ${e.message} ${messages.map((m) => `${m.lineNum}:${m.linePos} ${m.message}`).join('; ')}`;
      throw e;
    }
  };
  const levels = [];
  try {
    const rife = await Rife.open(device, { model, plan, video: { width, height, rgb: false }, fullRange: true });
    for (const [i, { name }] of rife.levels.entries()) {
      const failed = await rife
        .prepare(i)
        .then(
          () => rife.time(i).then((ms) => `${ms.toFixed(1)} ms`),
          (e) => `${e.name}: ${e.message}`,
        )
        .catch((e) => `ran, ${e.name}: ${e.message}`);
      levels.push(`${name}: ${failed}`);
    }
    rife.destroy();
  } catch (e) {
    errors.push(`${e.name}: ${e.message}`);
  }
  device.destroy();
  return { features: [...device.features], levels, errors: [...new Set(errors)], pipelines };
};
const gpu = async () => {
  const adapter = await navigator.gpu?.requestAdapter();
  if (!adapter) return { agent: navigator.userAgent, webgpu: !!navigator.gpu, adapter: false };
  const { vendor, architecture, device, description } = adapter.info;
  const limits = {};
  for (const name in adapter.limits) limits[name] = adapter.limits[name];
  return { agent: navigator.userAgent, info: [vendor, architecture, device, description], features: [...adapter.features].sort(), limits };
};

let session;
try {
  const capabilities = ios
    ? { browserName: 'safari', platformName: 'iOS', 'safari:useSimulator': true, 'safari:deviceType': 'iPhone', 'safari:platformVersion': ios }
    : { browserName: 'safari' };
  session = `/session/${(await call('POST', '/session', { capabilities: { alwaysMatch: capabilities } })).sessionId}`;
  await call('POST', `${session}/timeouts`, { script: 900_000, pageLoad: 120_000 });
  const run = async (f, ...args) => {
    const script = `const done = arguments[arguments.length - 1]; (${f})(...[...arguments].slice(0, -1)).then((v) => done({ v }), (e) => done({ e: e.name + ': ' + e.message + ' ' + e.stack }));`;
    const { v, e } = await call('POST', `${session}/execute/async`, { script, args });
    if (e) throw new Error(e);
    return v;
  };
  const shot = async (name) => {
    if (!shots) return;
    mkdirSync(shots, { recursive: true });
    writeFileSync(join(shots, `${ios ? 'ios' : 'mac'}_${name}.png`), Buffer.from(await call('GET', `${session}/screenshot`), 'base64'));
  };
  await call('POST', `${session}/url`, { url: address });
  await sleep(15_000);
  await shot('opened');
  const about = await run(gpu);
  console.log(JSON.stringify(about, null, 1));
  if (about.adapter === false) process.exitCode = 1;
  else
    for (const without of [[], ['shader-f16'], ['texture-formats-tier1']]) {
      const { features, levels, errors, pipelines } = await run(probe, without, 1920, 1080);
      const failed = pipelines.filter((p) => p.error);
      const slowest = pipelines.filter((p) => p.ms).sort((a, b) => b.ms - a.ms);
      console.log(`\n== 1920x1080 without [${without}], has ${features.join(' ')}\n${pipelines.length} pipelines, ${failed.length} failed`);
      for (const line of [...levels, ...errors, ...failed.map((p) => `FAILED ${p.name}\n   ${p.error}`)]) console.log(line);
      console.log(
        `slowest: ${slowest
          .slice(0, 5)
          .map((p) => `${p.name} ${p.ms} ms`)
          .join(', ')}`,
      );
      if (failed.length || errors.length) process.exitCode = 1;
    }
  await shot('done');
} finally {
  if (session) await call('DELETE', session).catch(() => {});
  driver.kill();
}
