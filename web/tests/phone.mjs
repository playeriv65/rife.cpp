// RIFE Kit as a web page (the folder that app/tool/build_web.sh writes) on what looks like a phone: 390 x 844 with 3 pixels per point, fingers, no full screen.
// node tests/phone.mjs FOLDER [SHOTS]. It needs a GPU and RIFE_CHROME_WINDOW, as tests/kit.mjs; RIFE_TESTS=opens does not
import assert from 'node:assert/strict';
import { resolve } from 'node:path';
import { free, Page, start } from '../tools/browser.mjs';
import { serve } from '../tools/serve.mjs';
import { App, receiver } from './app.mjs';

const [folder, shots] = process.argv.slice(2).map((p) => resolve(p));
const sleep = (ms) => new Promise((done) => setTimeout(done, ms));
const port = free();
const server = await serve(port, folder);
const home = `http://localhost:${port}/`;
const chrome = await start(['--window-size=500,900', '--lang=zh-CN', '--accept-lang=zh-CN']);

// script: runs in the page before all others
async function open(script = '', query = '') {
  const log = [];
  const page = await Page.open(chrome.port, `${home}empty`, { log: (...all) => log.push(all.join(' ')) });
  const app = new App(page, { log, shots });
  await page.send('Emulation.setDeviceMetricsOverride', { width: 390, height: 844, deviceScaleFactor: 3, mobile: true });
  await page.send('Emulation.setTouchEmulationEnabled', { enabled: true, maxTouchPoints: 5 });
  await page.evaluate(`localStorage.clear(); localStorage.setItem('rife-kit', JSON.stringify({ language: 'zh' }))`);
  await page.send('Page.addScriptToEvaluateOnNewDocument', {
    source: `Object.defineProperty(Document.prototype, 'fullscreenEnabled', { get: () => undefined });\n${script}`,
  });
  page.loaded = () => {};
  await page.send('Page.navigate', { url: `${home}data/kit/index.html${query}` });
  await app.ready();
  app.tap = async (name, seconds, place) => {
    const [x, y] = JSON.parse(await app.sees(name, seconds, place));
    await page.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: [{ x, y }] });
    await page.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] });
    await sleep(400);
  };
  // With the mouse: where the names are read, as for a screen reader, a tap on the film pauses it
  app.bars = async () => {
    await page.send('Emulation.setTouchEmulationEnabled', { enabled: false });
    await app.wake();
    await app.wake(); // the first one only says where it is
    await page.send('Emulation.setTouchEmulationEnabled', { enabled: true, maxTouchPoints: 5 });
  };
  return app;
}
const film = (expression) => `(() => { const v = document.querySelector('video'); return ${expression}; })()`;
// Where the demo begins again the element is seen for a quarter of a second
const frames = `document.querySelector('canvas[style*="visible"]')`;

// A browser whose GPU has room for so many MB, all devices together, and counts a buffer or image until it is destroyed or its page is gone, as WebKit does:
// a device that is destroyed frees nothing. What does not fit makes an error (`full`) or ends the device (`lost`). gpu.lose() ends the last one that is not destroyed
const phone = (megabytes, way) => `(() => {
  const gpu = (window.gpu = { used: 0, most: 0, refused: 0 });
  const alive = [];
  const { requestDevice } = GPUAdapter.prototype;
  GPUAdapter.prototype.requestDevice = async function (d) {
    const device = await requestDevice.call(this, d);
    let lose;
    const lost = new Promise((done) => (lose = done));
    const destroy = device.destroy.bind(device);
    let ours = false;
    device.lost.then((info) => ours || lose(info));
    Object.defineProperty(device, 'lost', { value: lost });
    const end = () => ((ours = true), destroy(), lose({ reason: 'unknown', message: 'Device lost.' }));
    alive.push(end);
    void lost.then(() => alive.splice(alive.indexOf(end), 1));
    gpu.lose = () => alive.at(-1)();
    const kept = (make, bytes) => (d) => {
      const size = bytes(d);
      if (gpu.used + size > ${megabytes} * 2 ** 20) {
        ++gpu.refused;
        if ('${way}' === 'lost') setTimeout(gpu.lose);
        else device.dispatchEvent(new GPUUncapturedErrorEvent('uncapturederror', { error: new GPUOutOfMemoryError('Allocation failure.') }));
        return make(d);
      }
      const object = make(d);
      gpu.most = Math.max(gpu.most, (gpu.used += size));
      const end = object.destroy.bind(object);
      let there = true;
      object.destroy = () => ((gpu.used -= there ? size : 0), (there = false), end());
      return object;
    };
    const VALUES = { r: 1, rg: 2, rgba: 4 };
    device.createBuffer = kept(device.createBuffer.bind(device), (d) => d.size);
    device.createTexture = kept(device.createTexture.bind(device), ({ size: [w, h], format }) => {
      const [, values, bits] = /^(rgba|rg|r)(\\d+)/.exec(format);
      return (w * h * VALUES[values] * bits) / 8;
    });
    return device;
  };
})()`;

// A browser that sets the memory of a group to zero before each group, as slowly as WebKit. `asked`: the kernels that it had to compile
const zeroing = `(() => {
  window.asked = new Set();
  const { createShaderModule } = GPUDevice.prototype;
  GPUDevice.prototype.createShaderModule = function (d) {
    asked.add(d.label);
    if (!d.label.startsWith('sharing memory')) return createShaderModule.call(this, d);
    return createShaderModule.call(this, { ...d, code: d.code.replace('let place =', 'for (var i = 0u; i < 20000u && lane == 0u; i += 1u) { shared_values[i % 512u] = vec4<f32>(places[i % 512u].x); }\\n  workgroupBarrier();\\n  let place =') });
  };
})()`;

// A browser whose compiler refuses the pipelines d for which `which` is true
const refusing = (which) => `(() => {
  const { createShaderModule, createComputePipelineAsync } = GPUDevice.prototype;
  window.refused = new Set();
  GPUDevice.prototype.createShaderModule = function (d) {
    return Object.assign(createShaderModule.call(this, d), { code: d.code });
  };
  GPUDevice.prototype.createComputePipelineAsync = function (d) {
    if (!(${which})) return createComputePipelineAsync.call(this, d);
    refused.add(d.label);
    return Promise.reject(new GPUPipelineError('refused', { reason: 'internal' }));
  };
})()`;

// The button of the log that folds it
const LAST = `(() => { const b = [...document.querySelectorAll('#log button')].at(-1)?.getBoundingClientRect(); return b && JSON.stringify([b.x + 9, b.y + 9]); })()`;

const placeOf = (name) =>
  `(() => { const b = [...document.querySelectorAll('#log button')].find((b) => b.offsetWidth && b.textContent === '${name}')?.getBoundingClientRect(); return b && JSON.stringify([b.x + 9, b.y + 9]); })()`;

const TESTS = {
  // The page has all of its files and knows the GPU. The only test here that needs none: GitHub runs it
  async opens() {
    const app = await open();
    await app.sees('可以运行 RIFE');
    return app;
  },
  // The choice of the quality is one tap away while a film plays, and the log says what the page holds
  async quality() {
    const app = await open('', '?log');
    await app.tap('收起', 60, LAST);
    await app.sees('可以运行 RIFE'); // the button waits for the GPU
    await app.tap('测速');
    await app.sees('重新测速', 200);
    await app.shot('phone_1_measured');
    console.log(await app.page.evaluate(`document.querySelector('#log pre').textContent`));
    await app.tap('播放器');
    await app.tap('播放演示');
    await app.until(film('v.videoWidth && v.currentTime > 0.5'), 'the demo');
    await app.until(frames, 'a new frame', 120);
    await sleep(9000); // the better levels
    await app.bars();
    await app.shot('phone_2_film');
    await app.tap('补帧');
    await app.shot('phone_3_quality');
    await app.tap('流畅');
    assert.equal(await app.page.evaluate(`JSON.parse(localStorage.getItem('rife-kit')).level`), 'smooth');
    assert(!(await app.page.evaluate(app.place('全屏'))));
    await sleep(3000);
    console.log(await app.page.evaluate(`document.querySelector('#log pre').textContent`));
    await app.tap('日志', 60, LAST);
    await app.shot('phone_4_log');
    return app;
  },
  // A report from the log over the page has all that the page wrote down, also before it was loaded again; the page needs RIFE_REPORTS_ADDRESS, whatever it says
  async report() {
    const app = await open(`${receiver}; ${refusing("d.label.startsWith('b4_')")}`);
    await app.sees('可以运行 RIFE');
    await app.tap('测速');
    await app.sees('不发送', 300); // the question about the results stands before the page
    await app.page.send('Page.navigate', { url: `${home}data/kit/index.html?log` });
    await app.ready();
    await app.sees('重新测速'); // the page knows its GPU
    await app.tap('发送报告', 60, placeOf('发送报告'));
    await app.tap('发送');
    await app.sees('在 GitHub 上提交问题'); // it was sent
    await app.shot('phone_8_sent');
    const { log, about, platform, system, benchmark } = await app.page.evaluate('report');
    assert.deepEqual([about, platform], ['log', 'web']);
    assert.match(system, /^Mozilla/);
    assert(benchmark.sizes[0].items.length);
    for (const part of [
      /^GPU: /m,
      /^features: /m,
      /^limits: .*maxBufferSize \d/m,
      /^plays: h264/m,
      /page: \+ [\d.]+ MB/,
      /b4_\w+ .*\(internal\): refused/,
      /rife: device\.presets done/,
    ])
      assert.match(log, part);
    assert.equal(log.match(/kit: started/g).length, 2);
    assert.doesNotMatch(log, /localhost/);
    return app;
  },
  // What a speed test found goes only after a yes, then each time; the page needs RIFE_REPORTS_ADDRESS too
  async speed() {
    const app = await open(receiver);
    await app.page.send('Emulation.setDeviceMetricsOverride', { width: 390, height: 2400, deviceScaleFactor: 1, mobile: true });
    await app.sees('可以运行 RIFE');
    await app.tap('测速');
    await app.sees('不发送', 100);
    await app.shot('phone_9_question');
    assert.equal(await app.page.evaluate('window.report'), undefined);
    const sent = async () => {
      await app.until('window.report', 'what was found', 300);
      const { address, report } = await app.page.evaluate('({ address, report })');
      await app.page.evaluate('delete window.report');
      assert(address.endsWith('?speed'));
      assert.deepEqual([report.kind, report.platform], ['speed', 'web']);
      assert(report.sizes[0].items[0].gpu_mean_ms > 0 && !('log' in report));
      return report;
    };
    await app.tap('发送');
    console.log(JSON.stringify(await sent()));
    assert(!(await app.page.evaluate(app.place('不发送'))));
    await app.tap('重新测速');
    await sent();
    return app;
  },
  // The whole test of the speed and the demo fit into 300 MB, and nothing is left behind
  async room() {
    const app = await open(phone(300, 'full'));
    await app.sees('可以运行 RIFE'); // the button waits for the GPU
    const begin = performance.now();
    await app.tap('测速');
    await app.sees('重新测速', 200);
    const [{ sizes }] = Object.values(JSON.parse(await app.page.evaluate(`localStorage.getItem('rife-kit')`)).speed);
    const items = sizes[0].items.map((i) => `${i.level} ${i.gpu_mean_ms.toFixed(2)} / ${i.gpu_p99_ms.toFixed(2)}`);
    console.log(`the test took ${((performance.now() - begin) / 1000).toFixed(1)} s; ms, mean / P99: ${items.join(', ')}`);
    const test = await app.page.evaluate('({ ...gpu })');
    assert.equal(test.used, 0);
    await app.tap('播放器');
    await app.tap('播放演示');
    await app.until(frames, 'a new frame', 120);
    await sleep(9000);
    const { used, most, refused } = await app.page.evaluate('({ ...gpu })');
    console.log(`at most ${mb(test.most)} while the speed is tested; ${mb(used)} with the demo, at most ${mb(most)}`);
    assert.equal(refused, 0);
    return app;
  },
  // Without room for all levels the test still says what the others are, and the demo goes on with what fits
  // The button of the log that says where the time goes
  async why() {
    const app = await open('', '?log');
    const all = `document.querySelector('#log pre').textContent`;
    await app.until(`[...document.querySelectorAll('#log button')].find((b) => b.textContent === '为什么慢')?.click() ?? true`, 'the button');
    await app.until(`/page: done\\n| error: /.test(${all})`, 'the last line', 240);
    const said = await app.page.evaluate(all);
    console.log(said.slice(said.indexOf('why ')).replace(/^.*  \+ .*\n/gm, ''));
    assert.doesNotMatch(said, / error: /);
    return app;
  },
  // Where the memory of a group is slow, what its lanes share lies in a buffer; else in that memory. That is measured once for all visits, and again with a whole test
  async sharing() {
    for (const [browser, wanted] of [
      [zeroing, true],
      [zeroing.replace('20000u', '0u'), false],
    ]) {
      const app = await open(browser);
      const measured = () => app.page.evaluate(`[...asked].some((name) => name.startsWith('sharing'))`);
      await app.sees('可以运行 RIFE');
      assert(await measured());
      await app.page.send('Page.navigate', { url: `${home}data/kit/index.html?again` });
      await app.ready();
      await app.tap('播放器');
      await app.tap('播放演示');
      await app.until(frames, 'a new frame', 120);
      assert(!(await measured()), 'it is known from the visit before');
      const asked = await app.page.evaluate('[...asked]');
      const shared = asked.filter((name) => /^(correct|plain_\w*_in_buffer)/.test(name));
      assert(shared.length && shared.every((name) => /_in_buffer/.test(name) === wanted), shared.join(', '));
      if (wanted) {
        await app.page.close();
        continue;
      }
      await app.page.send('Page.navigate', { url: `${home}data/kit/index.html` });
      await app.ready();
      await app.tap('测速');
      await app.sees('重新测速', 300);
      assert(await measured());
      return app;
    }
  },
  // A compiler that fails at 16-bit arithmetic: the kernels without it take their place
  async plain() {
    const app = await open(refusing(`d.compute.module.code.includes('enable f16')`));
    await app.sees('可以运行 RIFE');
    await app.tap('测速');
    await app.sees('重新测速', 300);
    assert((await app.page.evaluate('refused.size')) > 5);
    return app;
  },
  // One that fails at a kernel of the best levels: the others are measured and used
  async level() {
    const app = await open(refusing("d.label.startsWith('b4_')"), '?log');
    await app.tap('收起', 60, LAST);
    await app.sees('可以运行 RIFE');
    await app.tap('测速');
    await app.sees('重新测速', 300);
    const said = await app.page.evaluate(`document.querySelector('#log pre').textContent`);
    assert.match(said, /b4_\w+ .*\(internal\): refused/);
    await app.shot('phone_7_level');
    await app.tap('播放器');
    await app.tap('播放演示');
    await app.until(frames, 'a new frame', 120);
    await sleep(9000);
    await app.until(frames, 'new frames after the better levels', 2);
    return app;
  },
  full: () => tight('full'),
  lost: () => tight('lost'),
  // The GPU goes away in the middle of a film
  async again() {
    const app = await open(phone(1000, 'full'));
    await app.tap('播放器');
    await app.tap('播放演示');
    await app.until(frames, 'a new frame', 120);
    await sleep(3000);
    await app.page.evaluate('gpu.lose()');
    await app.until(`!${frames}`, 'the film as it is');
    await app.until(`document.body.innerText.includes('已切换到更省资源的方式')`, 'what happened');
    await app.shot('phone_5_again');
    await app.until(frames, 'a new frame after that', 120);
    return app;
  },
};
const mb = (bytes) => `${Math.round(bytes / 2 ** 20)} MB`;
async function tight(way) {
  const app = await open(phone(90, way));
  await app.sees('可以运行 RIFE'); // the button waits for the GPU
  await app.tap('测速');
  await app.sees('重新测速', 200);
  assert(!(await app.page.evaluate(app.place('显存不足'))));
  const [test] = Object.values(JSON.parse(await app.page.evaluate(`localStorage.getItem('rife-kit')`)).speed);
  console.log(way, JSON.stringify(test.sizes));
  await app.shot(`phone_6_${way}`);
  assert(await app.page.evaluate('gpu.refused'));
  await app.tap('播放器');
  await app.tap('播放演示');
  await app.until(frames, 'a new frame', 120);
  await sleep(12000);
  await app.until(frames, 'new frames after the better levels', 2);
  console.log(await app.page.evaluate('JSON.stringify(gpu)'));
  return app;
}

let code = 0;
const chosen = process.env.RIFE_TESTS && process.env.RIFE_TESTS.split(',');
for (const [name, test] of Object.entries(TESTS)) {
  if (chosen && !chosen.includes(name)) continue;
  try {
    const app = await test();
    console.log(`${name} ok`);
    await app.page.close();
  } catch (e) {
    console.error(name, e);
    code = 1;
  }
}
await chrome.stop();
server.closeAllConnections();
server.close();
process.exitCode = code;
