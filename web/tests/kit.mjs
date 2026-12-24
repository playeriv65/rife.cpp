// RIFE Kit as a web page, the folder that app/tool/build_web.sh writes, in a real browser with mouse and files: node tests/kit.mjs FOLDER VIDEO [SHOTS]
// With RIFE_CHROME_WINDOW and a GPU it also waits for new frames; without a window Chrome shows none (README.md).
import assert from 'node:assert/strict';
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { basename, join, resolve } from 'node:path';
import { free, Page, start } from '../tools/browser.mjs';
import { serve } from '../tools/serve.mjs';

const [page_, video, shots] = process.argv.slice(2).map((p) => resolve(p));
const plays = !!process.env.RIFE_CHROME_WINDOW;
const sleep = (ms) => new Promise((done) => setTimeout(done, ms));
const port = free();
const server = await serve(port, page_);
const chrome = await start(['--window-size=1280,800']);
const files = mkdtempSync(join(tmpdir(), 'rife-kit-'));
const log = [];

class App {
  static async open(language, { width, height }) {
    const app = new App();
    app.page = await Page.open(chrome.port, `http://localhost:${port}/empty`, { log: (...all) => log.push(all.join(' ')) });
    const { page } = app;
    app.requests = [];
    const receive = page.receive.bind(page);
    page.receive = (message) => {
      if (message.method === 'Network.requestWillBeSent') app.requests.push(message.params.request.url);
      if (message.method === 'Page.fileChooserOpened') app.chooser?.(message.params);
      return receive(message);
    };
    await page.send('Network.enable');
    await page.send('Page.setInterceptFileChooserDialog', { enabled: true });
    await page.send('Emulation.setDeviceMetricsOverride', { width, height, deviceScaleFactor: 1, mobile: false });
    await page.evaluate(`localStorage.setItem('rife-kit', JSON.stringify({ language: '${language}' }))`);
    page.loaded = () => {};
    const began = Date.now();
    await page.send('Page.navigate', { url: `http://localhost:${port}/data/kit/index.html` });
    await app.until(`document.querySelector('flt-semantics-placeholder')`, 'the first frame');
    app.took = Date.now() - began;
    // Flutter names what it draws once this is clicked, as a screen reader does
    await page.evaluate(`document.querySelector('flt-semantics-placeholder').click()`);
    return app;
  }

  async until(expression, what, seconds = 60) {
    for (let i = 0; i < 4 * seconds; ++i) {
      const value = await this.page.evaluate(`(() => { const v = ${expression}; return v instanceof Object ? true : v; })()`).catch(() => false);
      if (value) return value;
      await sleep(250);
    }
    await this.shot('failed');
    throw new Error(`${what} did not come\n${log.slice(-12).join('\n')}`);
  }

  // The middle of what has this name
  place(name) {
    return `(() => {
      const all = [...document.querySelectorAll('flt-semantics, flt-semantics *')];
      const text = (e) => (e.getAttribute('aria-label') ?? (e.children.length ? '' : e.textContent)).trim();
      const name = ${JSON.stringify(name)};
      const found = all.findLast((e) => text(e) === name) ?? all.findLast((e) => text(e).startsWith(name));
      const r = found?.getBoundingClientRect();
      return r && r.width ? JSON.stringify([r.x + r.width / 2, r.y + r.height / 2]) : '';
    })()`;
  }
  sees(name, seconds) {
    return this.until(this.place(name), `"${name}"`, seconds);
  }
  async mouse(type, x, y, more = {}) {
    await this.page.send('Input.dispatchMouseEvent', { type, x, y, ...more });
  }
  async click(name, seconds) {
    const [x, y] = JSON.parse(await this.sees(name, seconds));
    await this.mouse('mouseMoved', x, y);
    await this.mouse('mousePressed', x, y, { button: 'left', clickCount: 1 });
    await this.mouse('mouseReleased', x, y, { button: 'left', clickCount: 1 });
    await sleep(300);
  }
  async wake() {
    this.at = this.at === 300 ? 320 : 300;
    await this.mouse('mouseMoved', this.at, 200);
    await sleep(300);
  }
  async key(key, code = key) {
    for (const type of ['keyDown', 'keyUp'])
      await this.page.send('Input.dispatchKeyEvent', { type, key, code, ...(key.length === 1 && type === 'keyDown' && { text: key }) });
    await sleep(300);
  }
  async choose(name, ...files) {
    const chosen = new Promise((done) => (this.chooser = done));
    await this.click(name);
    const { backendNodeId } = await chosen;
    await this.page.send('DOM.setFileInputFiles', { files, backendNodeId });
  }
  // Onto the middle of the page, from another window
  async drop(file) {
    const data = { items: [], files: [file], dragOperationsMask: 1 };
    for (const type of ['dragEnter', 'dragOver', 'drop']) await this.page.send('Input.dispatchDragEvent', { type, x: 600, y: 300, data });
    await sleep(300);
  }
  async shot(name) {
    if (!shots) return;
    await sleep(700);
    const { data } = await this.page.send('Page.captureScreenshot', { format: 'png' });
    mkdirSync(shots, { recursive: true });
    writeFileSync(join(shots, `${name}.png`), Buffer.from(data, 'base64'));
  }
}

const WORDS = {
  en: {
    open: 'Open file',
    videos: 'Videos',
    close: 'Close the video',
    device: 'This device',
    settings: 'Settings',
    player: 'Player',
    smooth: 'Smooth motion',
    subtitles: 'Subtitles',
    add: 'Add a subtitle file',
    measure: 'Measure',
    again: 'Measure again',
    more: 'More',
    tools: 'Tools',
    interpolate: 'Frame interpolation',
    slow: 'Slow motion',
    choose: 'Choose files',
    save: 'Save',
    compare: 'Compare',
    remove: 'Remove',
    cancel: 'Cancel',
    back: 'Back',
    close_: 'Close',
  },
  zh: {
    open: '打开文件',
    videos: '视频列表',
    close: '关闭视频',
    device: '本机',
    settings: '设置',
    player: '播放器',
    smooth: '补帧',
    subtitles: '字幕',
    add: '添加字幕文件',
    measure: '测速',
    again: '重新测速',
    more: '更多',
    tools: '工具',
    interpolate: '补帧',
    slow: '慢动作',
    choose: '选择文件',
    save: '保存',
    compare: '对比',
    remove: '移除',
    cancel: '取消',
    back: '返回',
    close_: '关闭',
  },
};
const SIZES = { wide: { width: 1280, height: 800 }, narrow: { width: 420, height: 800 } };
const film = (expression) => `(() => { const v = document.querySelector('video'); return ${expression}; })()`;

// What one language and size are enough for
async function more(app, words, name) {
  const bad = join(files, '旧片 a.avi');
  writeFileSync(bad, 'no video');
  await app.drop(bad);
  await app.sees('这个浏览器放不了这种格式');
  await app.shot(`${name}_8_unknown`);
  const second = join(files, '第二集：开始 b.mp4');
  copyFileSync(video, second);
  await app.drop(second);
  await app.until(film('v.currentTime > 0.3'), 'the dropped film');
  await app.key('f', 'KeyF');
  await app.until('document.fullscreenElement', 'full screen');
  await app.key('f', 'KeyF');
  await app.until('!document.fullscreenElement', 'the window');
  await app.wake();
  await app.click(words.videos);
  await app.sees('small.mp4');
  await app.shot(`${name}_9_list`);
  await app.key('Escape');
  await app.mouse('mousePressed', 500, 300, { button: 'right', buttons: 2, clickCount: 1 });
  await app.mouse('mouseReleased', 500, 300, { button: 'right', clickCount: 1 });
  await app.sees('复制画面');
  await app.shot(`${name}_10_menu`);
  await app.key('Escape');
  await app.key('q', 'KeyQ');
  await app.click(words.settings);
  await app.click('下载');
  await app.sees('使用', 90);
  await app.shot(`${name}_11_models`);
  await app.click('移除');
  await app.sees('下载');
  await app.click(words.player);
}

// A file with new frames, saved and beside the original; another one that is stopped
async function tools(app, words, name) {
  const into = join(files, name);
  mkdirSync(into);
  await app.page.send('Page.setDownloadBehavior', { behavior: 'allow', downloadPath: into });
  await app.click(words.tools);
  await app.click(words.interpolate);
  await app.shot(`${name}_12_tool`);
  await app.choose(words.choose, video);
  await app.sees(words.cancel);
  await app.shot(`${name}_13_running`);
  const began = Date.now();
  await app.sees(words.save, 400);
  console.log(`a file with new frames after ${((Date.now() - began) / 1000).toFixed(1)} s`);
  await app.click(words.save);
  const saved = join(into, `${basename(video, '.mp4')}_60fps.mp4`);
  for (let i = 0; i < 40 && !existsSync(saved); ++i) await sleep(250);
  assert(statSync(saved).size > statSync(video).size / 10);
  await app.shot(`${name}_14_made`);
  await app.click(words.compare);
  await sleep(3000);
  await app.shot(`${name}_15_compared`);
  await app.click(words.close_);
  await app.click(words.back);
  await app.click(words.slow);
  await app.choose(words.choose, video);
  await app.click(words.cancel);
  await app.mouse('mouseMoved', 640, 20); // else the name of the button that is there now lies over it
  await sleep(2000);
  assert(!(await app.page.evaluate(app.place(words.cancel))));
  await app.click(words.remove);
  await app.shot(`${name}_16_removed`);
  const kept = `(async () => {
    const names = [];
    for await (const folder of (await (await navigator.storage.getDirectory()).getDirectoryHandle('rife-kit')).values())
      for await (const [name, file] of folder.entries()) names.push([name, (await file.getFile()).size]);
    return names;
  })()`;
  for (let i = 0; i < 40 && (await app.page.evaluate(kept)).length; ++i) await sleep(250); // kernels that are being compiled come first
  assert.deepEqual(await app.page.evaluate(kept), []);
  await app.click(words.player);
}

let code = 0;
try {
  for (const [language, words] of Object.entries(WORDS))
    for (const [width, size] of Object.entries(SIZES)) {
      const name = `${language}_${width}`;
      const app = await App.open(language, size);
      await app.sees(words.open);
      await app.shot(`${name}_1_welcome`);
      await app.click(words.device);
      await app.shot(`${name}_2_device`);
      await app.click(words.settings);
      await app.sees('RIFE nightly');
      await app.shot(`${name}_3_settings`);
      await app.click(words.player);
      const srt = join(files, 'line.srt');
      writeFileSync(srt, '1\n00:00:00,000 --> 00:01:00,000\n<i>One line</i>\n第二行字幕\n');
      await app.choose(words.open, video);
      await app.until(film('v.videoWidth && v.currentTime > 0.5'), 'the film');
      await app.page.evaluate(film('(v.loop = true)')); // at the end of a film the space key plays it again, and a slow computer gets there before that key is tried
      if (plays) await app.until(`document.querySelector('canvas[style*="visible"]')`, 'a new frame', 90);
      if (size === SIZES.wide) {
        await app.wake();
        await app.click(words.subtitles);
        await app.choose(words.add, srt);
        await app.until(`document.body.innerText.includes('One line')`, 'the subtitle');
        await app.key('Escape');
      }
      await app.wake();
      await app.shot(`${name}_4_player`);
      if (plays) {
        await app.key('c', 'KeyC');
        await app.until(`document.querySelector('div[style*="display: block"] > div[style*="width: 2px"]')`, 'the line between the halves');
        await app.shot(`${name}_5_halves`);
        for (const method of ['DIS', 'MEMC']) {
          await app.key('c', 'KeyC');
          await app.until(`[...document.querySelectorAll('div[style*="display: block"] > div')].some((e) => e.textContent.startsWith('${method}'))`, method);
          await app.shot(`${name}_5_${method}`);
        }
        await app.key('c', 'KeyC');
      }
      await app.wake();
      await app.click(size === SIZES.wide ? words.smooth : words.more);
      await app.shot(`${name}_6_panel`);
      await app.key('Escape');
      await app.key(' ', 'Space');
      assert(await app.page.evaluate(film('v.paused')));
      await app.key('ArrowRight');
      await app.key('q', 'KeyQ');
      await app.sees(words.open);
      if (language === 'zh' && size === SIZES.wide) await more(app, words, name);
      if (size === SIZES.wide) await tools(app, words, name);
      if (plays && size === SIZES.wide) {
        await app.click(words.device);
        await app.click(words.measure);
        const began = Date.now();
        await app.sees(words.again, 120);
        console.log(`measured in ${Math.round((Date.now() - began) / 1000)} s`);
        await app.shot(`${name}_7_measured`);
      }
      assert.deepEqual(
        app.requests.filter((url) => !url.startsWith(`http://localhost:${port}/`) && !/^(blob|data):/.test(url)),
        [],
      );
      console.log(`${name}: first frame after ${app.took} ms`);
      await app.page.close();
    }
} catch (e) {
  console.error(e);
  code = 1;
}
for (const line of new Set(log)) console.error(line);
rmSync(files, { recursive: true });
await chrome.stop();
server.closeAllConnections();
server.close();
process.exitCode = code;
