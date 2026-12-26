// RIFE Kit as a web page (the folder that app/tool/build_web.sh writes) on what looks like a phone: 390 x 844 with 3 pixels per point, fingers, no full screen.
// node tests/phone.mjs FOLDER [SHOTS]. It needs a GPU and RIFE_CHROME_WINDOW, as tests/kit.mjs
import assert from 'node:assert/strict';
import { resolve } from 'node:path';
import { free, Page, start } from '../tools/browser.mjs';
import { serve } from '../tools/serve.mjs';
import { App } from './app.mjs';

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
const frames = `document.querySelector('canvas[style*="visible"]')`;

// The button of the log that folds it
const LAST = `(() => { const b = [...document.querySelectorAll('#log button')].at(-1)?.getBoundingClientRect(); return b && JSON.stringify([b.x + 9, b.y + 9]); })()`;

const TESTS = {
  // The choice of the quality is one tap away while a film plays, and the log says what the page holds
  async quality() {
    const app = await open('', '?log');
    await app.tap('收起', 60, LAST);
    await app.tap('测速');
    await app.sees('重新测', 200);
    await app.shot('phone_1_measured');
    console.log(await app.page.evaluate(`document.querySelector('#log pre').textContent`));
    await app.tap('播放器');
    await app.tap('看演示');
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
};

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
