// The extension in a browser of its own, on pages like those of others: node tests/extension.mjs MODEL.gguf [NAME...]. Needs a GPU, a screen (RIFE_CHROME_WINDOW, DISPLAY; Xvfb
// will do) and ffmpeg (RIFE_FFMPEG). What the network draws is dyed magenta, so that a picture of the page tells what lies on top where.
// With RIFE_PLAYERS, a folder with node_modules of the players in tests/players.mjs, the pages with these too
import { execFileSync } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { free, Page, start } from '../tools/browser.mjs';
import { serve } from '../tools/serve.mjs';
import { App } from './app.mjs';
import { players } from './players.mjs';

const [model, ...names] = process.argv.slice(2);
const sleep = (ms) => new Promise((done) => setTimeout(done, ms));
const [here, elsewhere] = [free(), free()];

function extension(sites) {
  const folder = mkdtempSync(join(tmpdir(), 'rife-extension-'));
  execFileSync(process.execPath, [join(import.meta.dirname, '../extension/build.mjs'), folder, model]);
  const edit = (name, change) => writeFileSync(join(folder, name), change(readFileSync(join(folder, name), 'utf8')));
  edit('manifest.json', (m) => JSON.stringify({ ...JSON.parse(m), ...sites }));
  edit('content.js', (s) => `${s}\nexport const level = () => cover?.player?.status().level;`); // what no page needs to know
  edit('engine/bar.js', (s) => s.replace(`mode: 'closed'`, `mode: 'open'`));
  if (!process.env.RIFE_AS_IT_IS)
    // for pictures to look at
    edit('engine/screen.js', (s) => s.replace(/return vec4f\(r, .*;/, 'return vec4f(1.0, 0.0, 1.0, 1.0);'));
  return folder;
}
const folders = [extension({ optional_host_permissions: ['http://127.0.0.1/*'] }), extension({ host_permissions: ['http://127.0.0.1/*'] })]; // before and after the user has said yes

const pages = mkdtempSync(join(tmpdir(), 'rife-pages-'));
const film = (name, size, more = []) =>
  execFileSync(process.env.RIFE_FFMPEG ?? 'ffmpeg', [
    ...['-v', 'error', '-f', 'lavfi', '-i', `testsrc2=size=${size}:rate=24:duration=12,eq=saturation=0.4`, '-pix_fmt', 'yuv420p', '-threads', '4'],
    ...['-c:v', 'libvpx-vp9', '-deadline', 'realtime', '-cpu-used', '8', '-b:v', '2M', '-g', '48', ...more, join(pages, name)],
  ]);
film('film.webm', '1280x720', ['-dash', '1']);
film('small.webm', '640x360', ['-dash', '1']);
film('film.m3u8', '1280x720', ['-f', 'hls', '-hls_segment_type', 'fmp4', '-hls_time', '2', '-hls_playlist_type', 'vod']);
writeFileSync(join(pages, 'words.vtt'), 'WEBVTT\n\n00:00.000 --> 01:00.000\nSubtitles of the browser\n');

const video = (more = '', source = 'film.webm') => `<video muted loop autoplay style="width:960px;height:540px" ${more} src="${source}"></video>`;
const html = (body, head = '') =>
  `<!doctype html><title>page</title>${head}<style>body{margin:0}video{display:block}.bar{height:40px;width:960px;background:#0f0}</style>${body}`;
const bar = '<div class="bar" style="position:absolute;bottom:0;left:0"></div>';
const box = (inside) => `<div id="box" style="position:relative;width:960px;height:540px">${inside}</div>`;
const [middle, low, right] = [
  [480, 270],
  [480, 520],
  [1700, 270],
];
const wide = /^RIFE24 → [3-6]\d fps · Balanced · \d+ lines, block [34] · \d+\.\d ms( · Too slow)?$/;
const ours = 'magenta';
const green = 'green';

// On full screen the bar lies above everything, and can be pressed
async function overFull(bar, page) {
  await bar.move(600, 400);
  await bar.seen(true, 0.5);
  await bar.press('.bar');
  if (!(await bar.open())) throw new Error('the bar cannot be pressed on full screen');
  await bar.shot(`full_${await page.evaluate('document.fullscreenElement.localName')}`);
  await bar.press('.bar');
}

// see(points, seconds): waits until the page looks like that, [x, y, colour]..., y below 0 from the bottom; a colour that begins with ! must not be there. [x, y, 'covered', width, height]: in this part of
// the page something lies over our picture
const cases = {
  bar: {
    page: html(
      `${box(video() + bar)}<input id="i"><script>window.got = []; for (const e of ['click', 'dblclick', 'keydown', 'keyup', 'wheel']) document.addEventListener(e, (x) => got.push(e + ' ' + (x.key ?? '')))</script>`,
    ),
    async early({ bar }) {
      await bar.says(/^RIFEPreparing new frames · Compiling \d+ \/ \d+$/, 5);
    },
    see: [[...middle, ours]],
    async then({ page, see, bar, level, kept }) {
      await kept({ level: 'balanced' });
      const got = () => page.evaluate('got.splice(0).join()');
      for (let i = 0; i < 10; ++i, await sleep(1000)) await bar.move(300, 300 + (i % 2)); // the better levels are ready by then
      await bar.says(wide, 5);
      const [lines, block] = (await level()).split('/');
      await bar.says(new RegExp(` · ${lines} lines, block ${block} · `), 1);
      await bar.shot('wide');
      await bar.seen(false, 20); // after the levels have stopped changing
      await bar.move(300, 300);
      await bar.seen(true, 0.5);
      await bar.seen(false, 4);
      // A click opens the panel and reaches nothing of the page; beside the bar everything does
      await bar.move(300, 300);
      await bar.press('.bar');
      await bar.shot('panel');
      if (await got()) throw new Error('the page got a click on the bar');
      await bar.press('360 lines, block 3');
      for (let i = 0; i < 40 && (await level()) !== '360/3'; ++i) await sleep(250);
      await bar.says(/ · By hand · 360 lines, block 3 · /, 5);
      if ((await kept()).level !== '360/3') throw new Error('the level is not kept');
      await bar.press('Balanced');
      await bar.says(/ · Balanced · /, 2);
      // The original beside the new frames
      await bar.press('Split view');
      await bar.until(bar.halves, (now) => now.join() === 'New frames,Original', 3);
      await bar.shot('halves');
      await page.evaluate(`document.querySelector('video').pause()`);
      await bar.says(/^RIFEPaused, original picture$/, 2);
      await bar.until(bar.halves, (now) => !now.length, 0);
      await page.evaluate(`document.querySelector('video').play()`);
      await bar.says(wide, 3);
      await bar.press('Split view');
      await bar.until(bar.halves, (now) => !now.length, 3);
      if (await got()) throw new Error('the page got what was meant for the panel');
      await bar.click(300, 200, 2);
      if ((await got()) !== 'click ,click ,dblclick ') throw new Error('clicks beside the bar do not reach the page');
      if (await bar.open()) throw new Error('the panel stays open');
      // By keys: the bar comes after everything of the page
      await page.evaluate('i.focus()');
      await bar.key('Tab');
      await got();
      await bar.seen(true, 0.5);
      for (const key of ['Enter', 'Tab', 'Tab', 'Tab', 'Enter']) await bar.key(key);
      await bar.says(/ · Quality · /, 3);
      await bar.key('Escape');
      if (await bar.open()) throw new Error('Escape does not close the panel');
      if (await got()) throw new Error('the page got the keys');
      await kept({ level: 'balanced' });
      await bar.says(/ · Balanced · /, 3); // from the home page
      await kept({ level: 'balanced', language: 'zh' });
      await bar.says(/^RIFE24 → [3-6]\d 帧\/秒 · 平衡 · \d+ 行 [34] 级 · [\d.]+ 毫秒( · 跟不上)?$/, 3);
      await bar.press('.bar');
      await bar.shot('panel_zh');
      await kept({ level: 'balanced' });
      await bar.press('Turn off');
      for (let i = 0; i < 20 && (await bar.there()); ++i) await sleep(50);
      await see([[...middle, `!${ours}`]], 1);
      return 'off';
    },
  },
  bar_small: {
    page: html(video().replace('width:960px;height:540px', 'width:320px;height:180px')),
    see: [[160, 90, ours]],
    async then({ bar }) {
      await bar.says(/^RIFE24 → [3-6]\d fps( · Too slow)?$/, 5);
      await bar.press('.bar');
      await bar.shot('small');
    },
  },
  own: {
    page: html(box(video() + bar)),
    see: [
      [...middle, ours],
      [...low, green],
    ],
  },
  // The strictest rules that a site can give its own scripts
  strict: {
    page: html(
      video(),
      `<meta http-equiv="Content-Security-Policy" content="default-src 'none'; media-src 'self'; style-src 'unsafe-inline'; require-trusted-types-for 'script'">`,
    ),
    see: [[...middle, ours]],
  },
  component: {
    page: html(`<div id="a"></div><script>a.attachShadow({mode:'open'}).innerHTML=${JSON.stringify(box(video() + bar))}</script>`),
    see: [[...middle, ours]],
  },
  slot: {
    page: html(
      `<div id="a" style="display:block;position:relative;width:960px;height:540px">${video('slot="media"')}</div><script>a.attachShadow({mode:'open'}).innerHTML='<slot name="media"></slot><div style="position:absolute;bottom:0;height:40px;width:960px;background:#0f0"></div>'</script>`,
    ),
    see: [
      [...middle, ours],
      [...low, green],
    ],
  },
  later_in_frame: {
    page: html('<iframe id="f" src="none.html" style="width:1000px;height:600px;border:0"></iframe>'),
    badge: '…',
    async then({ page, see }) {
      await page.evaluate(`f.contentDocument.body.innerHTML = ${JSON.stringify(video())}`);
      await see([[...middle, ours]], 8);
    },
  },
  closed: {
    page: html(video('', `http://localhost:${elsewhere}/data/film.webm`)),
    badge: '!', // another site that does not allow others to read
    async then({ bar }) {
      await bar.says(/^RIFEThe site does not let other pages read this video/, 1);
      await bar.shot('closed');
    },
  },
  // No https, so the browser offers no WebGPU
  insecure: {
    page: html(video()),
    host: 'insecure.test',
    badge: '!',
    async then({ bar }) {
      await bar.says(/^RIFEThis page does not use https/, 1);
    },
  },
  // The click comes before the video
  later: {
    page: html(box('')),
    badge: '…',
    async then({ page, see, bar: their }) {
      await their.says(/^RIFEWaiting for a video on this page$/, 1);
      await page.evaluate(`box.innerHTML = ${JSON.stringify(video() + bar)}`);
      await see(
        [
          [...middle, ours],
          [...low, green],
        ],
        8,
      );
    },
  },
  // Controls that stand in front of the video in the document, and rules of the page for everything
  before: {
    page: html(box(bar + video()), '<style>#box *{outline:0;opacity:1}#box>:not(video):not(.bar){display:none!important}</style>'),
    see: [
      [...middle, ours],
      [...low, green],
    ],
  },
  before_wrapped: {
    page: html(box(`${bar}<div>${video()}</div>`)),
    see: [
      [...middle, ours],
      [...low, green],
    ],
  },
  turned: {
    page: html(`<div style="position:relative;left:200px">${video('id="v"').replace('height:540px', 'height:540px;transform:scale(0.5) rotate(90deg)')}</div>`),
    see: [
      [680, 270, ours],
      [680, 480, ours],
      [480, 270, 'white'],
    ],
  },
  moved: {
    page: html(box(video() + bar)),
    see: [[...middle, ours]],
    async then({ page, see }) {
      await page.evaluate(`box.style.marginLeft = '300px'; document.querySelector('video').style.width = '600px'`);
      await see(
        [
          [700, 270, ours],
          [200, 270, 'white'],
          [1000, 270, 'white'],
        ],
        1,
      );
    },
  },
  container_full: {
    page: html(box(video().replace('width:960px;height:540px', 'width:100%;height:100%') + bar)),
    see: [[...middle, ours]],
    async then({ page, see, bar: their }) {
      await page.evaluate('box.requestFullscreen()');
      await see(
        [
          [...right, ours],
          [480, -10, green],
        ],
        2,
      );
      await overFull(their, page);
      await page.evaluate('document.exitFullscreen()');
      await see(
        [
          [...middle, ours],
          [...right, 'white'],
        ],
        2,
      );
    },
  },
  video_full: {
    page: html(box(video() + bar)),
    see: [[...middle, ours]],
    async then({ page, see, bar: their }) {
      await page.evaluate(`document.querySelector('video').requestFullscreen()`);
      await see(
        [
          [...right, ours],
          [480, -10, ours],
        ],
        2,
      );
      await overFull(their, page);
      await page.evaluate('document.exitFullscreen()');
      await see(
        [
          [...middle, ours],
          [...low, green],
          [...right, 'white'],
        ],
        2,
      );
    },
  },
  // The browser draws its controls and subtitles into the video
  controls: {
    page: html(video('controls')),
    see: [
      [...middle, ours],
      [...low, ours],
    ],
    async then({ page, see }) {
      await page.send('Input.dispatchMouseEvent', { type: 'mouseMoved', x: 300, y: 300 });
      await see(
        [
          [...middle, ours],
          [...low, `!${ours}`],
        ],
        1,
      );
      await see(
        [
          [...middle, ours],
          [...low, ours],
        ],
        6,
      );
      await page.evaluate(`document.querySelector('video').requestFullscreen()`);
      await see([[...right, ours]], 2);
      await page.send('Input.dispatchMouseEvent', { type: 'mouseMoved', x: 500, y: 300 });
      await see(
        [
          [...right, ours],
          [480, -20, `!${ours}`],
        ],
        1,
      );
    },
  },
  subtitles: {
    page: html(video().replace('></video>', '><track default src="words.vtt"></video>')),
    see: [
      [...middle, ours],
      [480, 500, `!${ours}`],
    ],
  },
  frame: {
    page: html('<iframe src="own.html" style="width:1000px;height:600px;border:0"></iframe>'),
    see: [
      [...middle, ours],
      [...low, green],
    ],
  },
  frame_elsewhere: {
    page: html(
      `<video muted loop autoplay style="width:320px" src="film.webm"></video><iframe allow="fullscreen" src="http://127.0.0.1:${elsewhere}/data/own.html" style="width:1000px;height:600px;border:0"></iframe>`,
    ),
    badge: '?',
    async then({ click, see, page }) {
      if ((await click(1)) !== 'on') throw new Error('not on after the user has said yes');
      await see(
        [
          [480, 450, ours],
          [100, 100, `!${ours}`],
        ],
        5,
      );
      await page.evaluate(`document.querySelector('iframe').remove()`);
      await see([[480, 450, 'white']], 2);
    },
  },
  // Pages that go on to another video
  replaced: {
    page: html(box(video() + bar)),
    see: [[...middle, ours]],
    async then({ page, see }) {
      await page.evaluate(`document.querySelector('video').outerHTML = ${JSON.stringify(video('', 'small.webm'))}`);
      await see([[...middle, `!${ours}`]], 1);
      await see(
        [
          [...middle, ours],
          [...low, green],
        ],
        6,
      );
      await page.evaluate(`document.querySelector('video').src = 'film.webm'`);
      await see([[...middle, `!${ours}`]], 1);
      await see(
        [
          [...middle, ours],
          [...low, green],
        ],
        6,
      );
      await page.evaluate(`box.innerHTML = ''`);
      await see([[...middle, 'white']], 1);
    },
  },
  feed: {
    page: html(
      `<div id="list" style="height:600px;width:960px;overflow-y:scroll">${[0, 1, 2].map((i) => `<div style="position:relative;height:600px">${video(`id="v${i}"`).replace('autoplay', i ? '' : 'autoplay')}</div>`).join('')}</div>`,
    ),
    see: [[...middle, ours]],
    async then({ page, see }) {
      await page.evaluate(`v0.pause(); list.scrollTop = 600; v1.play()`);
      await see([[...middle, ours]], 6);
      await page.evaluate(`list.scrollTop = 1200; v1.pause(); v2.play()`);
      await see([[...middle, `!${ours}`]], 1);
      await see([[...middle, ours]], 6);
    },
  },
  // Media Source Extensions: the size changes on the way, then nothing comes any more
  steps: {
    page: html(`${video('', '')}<script>
      const v = document.querySelector('video'); v.loop = false; const m = new MediaSource(); v.src = URL.createObjectURL(m);
      const wait = (o, e) => new Promise((d) => o.addEventListener(e, d, { once: true }));
      m.onsourceopen = async () => { const b = m.addSourceBuffer('video/webm; codecs="vp9"');
        const add = async (name, at, from, to) => { const d = await (await fetch(name)).arrayBuffer(); b.timestampOffset = at; b.appendWindowEnd = Infinity; b.appendWindowStart = 0; b.appendWindowEnd = to; b.appendWindowStart = from; b.appendBuffer(d); await wait(b, 'updateend'); };
        await add('film.webm', 0, 0, 6); await add('small.webm', 6, 6, 12); window.ready = true; v.play(); }; </script>`),
    ready: `v.currentTime > 0`,
    see: [[...middle, ours]],
    async then({ page, see }) {
      await page.evaluate(`v.currentTime < 5.8 && (v.currentTime = 5)`);
      await see([[...middle, ours]], 1.2);
      await page.evaluate(`new Promise((d) => { const f = () => (v.videoWidth === 640 ? d() : requestAnimationFrame(f)); f(); })`);
      await see([[...middle, `!${ours}`]], 1);
      await see([[...middle, ours]], 5);
      await page.evaluate(`v.currentTime = 11`);
      await page.evaluate(`new Promise((d) => { const f = () => (v.currentTime > 11.9 ? d() : requestAnimationFrame(f)); f(); })`);
      await see([[...middle, `!${ours}`]], 1.5); // it waits for more, and the element shows its last frame itself
    },
  },
  live: {
    page: html(
      `<canvas id="c" width="1280" height="720" hidden></canvas>${video('', '')}<script>const x = c.getContext('2d'); let n = 0; setInterval(() => { x.fillStyle = '#888'; x.fillRect(0, 0, 1280, 720); x.fillStyle = '#fff'; x.fillRect(n += 5, 300, 90, 90); }, 33); document.querySelector('video').srcObject = c.captureStream(30);</script>`,
    ),
    see: [[...middle, ours]],
  },
  rates: {
    page: html(video('id="v"')),
    see: [[...middle, ours]],
    async then({ page, see }) {
      for (const [rate, colour] of [
        [1.5, ours],
        [0.5, ours],
        [0.25, `!${ours}`],
        [1, ours],
      ]) {
        // 36, 12, 6 and 24 frames per second
        await page.evaluate(`v.playbackRate = ${rate}`);
        await see([[...middle, colour]], 2.5);
        await sleep(700);
        await see([[...middle, colour]], 0.3);
      }
    },
  },
  paused: {
    page: html(video('id="v"')),
    see: [[...middle, ours]],
    async then({ page, see }) {
      await page.evaluate(`v.pause()`);
      await see([[...middle, `!${ours}`]], 0.5);
      await page.evaluate(`v.play()`);
      await see([[...middle, ours]], 1);
      await page.evaluate(`v.currentTime = 7`);
      await see([[...middle, ours]], 1);
    },
  },
  small_window: {
    page: html(video('id="v"')),
    see: [[...middle, ours]],
    async then({ page, see }) {
      await page.evaluate(`v.requestPictureInPicture()`);
      await see([[...middle, `!${ours}`]], 1);
      await page.evaluate(`document.exitPictureInPicture()`);
      await see([[...middle, ours]], 5);
    },
  },
  ...(process.env.RIFE_PLAYERS ? players(html) : {}),
};
writeFileSync(join(pages, 'none.html'), html(''));
for (const [name, { page }] of Object.entries(cases)) writeFileSync(join(pages, `${name}.html`), page);

const servers = await Promise.all([here, elsewhere].map((port) => serve(port, pages, process.env.RIFE_PLAYERS)));
const chrome = await start([
  '--enable-unsafe-extension-debugging',
  '--window-size=1920,1080',
  '--autoplay-policy=no-user-gesture-required',
  '--mute-audio',
  '--host-resolver-rules=MAP insecure.test 127.0.0.1',
]);
const failed = [];

// The bar over the video, used with mouse and keys
const root = `(document.querySelector('rife-bar') ?? document.fullscreenElement?.shadowRoot?.querySelector('rife-bar'))?.shadowRoot`;
class Bar {
  constructor(page, name) {
    Object.assign(this, { page, name });
  }
  halves = `[...${root}.querySelectorAll('.half:not([hidden])')].map((e) => e.textContent)`;
  async until(expression, wanted, seconds) {
    let now;
    for (let i = 0; i <= 20 * seconds; ++i, await sleep(50)) {
      const found = await this.page.evaluate(expression);
      if (wanted(found)) return;
      now = found ?? now;
    }
    throw new Error(`the bar: ${JSON.stringify(now)} after ${seconds} s`);
  }
  says(text, seconds) {
    return this.until(`${root}?.querySelector('.seen .bar')?.textContent`, (now) => text.test(now ?? ''), seconds);
  }
  seen(wanted, seconds) {
    return this.until(`!!${root}?.querySelector('.seen')`, (now) => now === wanted, seconds);
  }
  there = () => this.page.evaluate(`!!document.querySelector('rife-bar')`);
  open = () => this.page.evaluate(`!${root}.querySelector('.panel').hidden`);
  async move(x, y) {
    await this.page.send('Input.dispatchMouseEvent', { type: 'mouseMoved', x, y });
  }
  async click(x, y, times = 1) {
    await this.move(x, y);
    for (let clickCount = 1; clickCount <= times; ++clickCount)
      for (const type of ['mousePressed', 'mouseReleased']) await this.page.send('Input.dispatchMouseEvent', { type, x, y, button: 'left', clickCount });
  }
  // A class, or the text that a button begins with. The mouse has to find it
  async press(what) {
    const found =
      what[0] === '.' ? `${root}.querySelector('${what}')` : `[...${root}.querySelectorAll('.panel button')].find((e) => e.textContent.startsWith('${what}'))`;
    const at = await this.page.evaluate(
      `(() => { const e = ${found}; e?.scrollIntoView({ block: 'nearest' }); const r = e?.getBoundingClientRect(); return r && [r.x + r.width / 2, r.y + r.height / 2]; })()`,
    );
    if (!at) throw new Error(`the bar has no ${what}`);
    await this.move(...at);
    await this.seen(true, 0.5);
    await this.click(...at);
    await sleep(100);
  }
  async key(key) {
    const code = { Tab: 9, Enter: 13, Escape: 27 }[key];
    for (const type of ['keyDown', 'keyUp'])
      await this.page.send('Input.dispatchKeyEvent', {
        type,
        key,
        code: key,
        windowsVirtualKeyCode: code,
        ...(key === 'Enter' && type === 'keyDown' && { text: '\r' }),
      });
    await sleep(100);
  }
  // Nothing of the page that can be pressed lies below it
  async free() {
    const below = await this.page.evaluate(`(() => {
      const { x, y, width, height } = ${root}.querySelector('.bar').getBoundingClientRect();
      const found = new Set();
      for (let i = 0; i <= 20; ++i)
        for (let j = 0; j <= 4; ++j)
          for (const e of document.elementsFromPoint(x + (i / 20) * width, y + (j / 4) * height))
            if (e.matches('button, a, input, [role=button], [role=slider], [role=menuitem]') && e.checkVisibility({ opacityProperty: true })) found.add(e.outerHTML.slice(0, 80));
      return [...found];
    })()`);
    if (below.length) throw new Error(`below the bar are ${below}`);
    await this.shot('player');
  }
  async shot(what) {
    if (!process.env.RIFE_PICTURES) return;
    const { data } = await this.page.send('Page.captureScreenshot', { format: 'png' });
    writeFileSync(join(process.env.RIFE_PICTURES, `bar_${this.name}_${what}.png`), Buffer.from(data, 'base64'));
  }
}
const levelIn = (url) => `chrome.tabs.query({}).then((tabs) => chrome.scripting.executeScript({
  target: { tabId: tabs.find((t) => t.url === '${url}').id }, args: [chrome.runtime.getURL('content.js')], func: (url) => import(url).then((content) => content.level()) })).then(([{ result }]) => result)`;

// The home page: it prepares itself for this GPU, and what is chosen there is what videos on other pages get, at once
const isHome =
  (id) =>
  ({ type, url }) =>
    type === 'page' && url === `chrome-extension://${id}/index.html`;
async function home(app, [id, other]) {
  if (process.env.NOHOME) return app.page.close();
  try {
    await app.page.send('Page.enable');
    await app.page.send('Page.bringToFront');
    await app.ready();
    await app.sees('Measure again', 120);
    await app.shot('home');
    const kept = async () => JSON.parse(await app.page.evaluate(`chrome.storage.local.get('rife-kit').then((all) => all['rife-kit'])`));
    const found = Object.values((await kept()).speed)[0].sizes[0].presets.find(({ fps }) => fps === 60);
    if (!found || found.smooth === found.quality) throw new Error(`the presets are ${JSON.stringify(found)}`);
    const said = await app.page.evaluate(`[...document.querySelectorAll('flt-semantics')].map((e) => e.getAttribute('aria-label') ?? '').join(' ')`);
    for (const preset of ['smooth', 'balanced', 'quality'])
      if (!new RegExp(`${preset}\\s.*?${found[preset].split('/')[0]} lines, block.*?[0-9.]+ / 20.8 ms`, 'is').test(said))
        throw new Error(`no figures of ${preset} in ${said}`);

    await app.click('Smooth');
    const page = await Page.open(chrome.port, `http://localhost:${here}/data/own.html`, { log: () => {} });
    await page.send('Page.bringToFront');
    const { targetInfos } = await chrome.call('Target.getTargets', { filter: [{ type: 'tab' }] });
    await chrome.call('Extensions.triggerAction', { id, targetId: targetInfos.find((t) => t.url.endsWith('/own.html')).targetId });
    const worker = await Page.find(chrome.port, (t) => t.type === 'service_worker' && t.url.includes(id), { log: () => {} });
    const level = levelIn(`http://localhost:${here}/data/own.html`);
    const uses = async (wanted, seconds) => {
      let now;
      for (let i = 0; i < 4 * seconds; ++i, await sleep(250)) if ((now = await worker.evaluate(level)) === wanted) return;
      throw new Error(`the video has ${now} and not ${wanted}`);
    };
    await uses(found.smooth, 15);
    await sleep(8000); // the better levels are ready by then
    await uses(found.smooth, 0.25);
    await app.page.send('Page.bringToFront');
    await app.click('By hand');
    await app.click('All lines, block 4');
    await app.shot('home_by_hand');
    await page.send('Page.bringToFront');
    await uses('all/4', 15);
    await app.page.send('Page.bringToFront');
    await app.click('Quality');
    await page.send('Page.bringToFront');
    await uses(found.quality, 40); // a better level is tried after 10 s in which the one before kept up
    if ((await kept()).level !== 'quality') throw new Error('the choice is not kept');
    // The other way round: the home page follows the bar over the video, which opens it when none is there
    const bar = new Bar(page, 'home');
    await bar.move(300, 300);
    await bar.press('.bar');
    await bar.press('Smooth');
    await uses(found.smooth, 5);
    const chosen = `[...document.querySelectorAll('flt-semantics[aria-checked=true]')].map((e) => e.getAttribute('aria-label') ?? e.textContent).join()`;
    await app.page.send('Page.bringToFront');
    await app.until(`/^Smooth/.test(${chosen})`, 'the choice of the bar on the home page', 5);
    await app.page.close();

    await page.send('Page.bringToFront');
    await bar.press('Open RIFE');
    await (await Page.find(chrome.port, isHome(id), { seconds: 5 })).close();
    worker.socket.close();
    await chrome.call('Extensions.loadUnpacked', { path: folders[1] }); // an update opens nothing
    await sleep(2000);
    const pages = await (await fetch(`http://127.0.0.1:${chrome.port}/json/list`)).json();
    if (pages.some(isHome(other))) throw new Error('the home page opens after an update');
    await page.close();
    console.log(`ok     home ${JSON.stringify(found)}`);
  } catch (e) {
    failed.push('home');
    console.log(`FAILED home: ${e.message}`);
  }
}
try {
  await Page.open(chrome.port, `http://localhost:${here}/empty`); // a tab that stays: with the last one Chrome ends, and the home page takes the empty one
  const ids = [];
  const homes = []; // which open by themselves
  for (const path of folders) {
    ids.push((await chrome.call('Extensions.loadUnpacked', { path })).id);
    homes.push(await Page.find(chrome.port, isHome(ids.at(-1)), { seconds: 10, log: () => {} }));
  }
  await homes[1].close();
  await home(new App(homes[0], { shots: process.env.RIFE_PICTURES }), ids);
  for (const name of names.length ? names : Object.keys(cases)) {
    const { ready, badge = 'on', host = 'localhost', see: first = [], early, then } = cases[name];
    const page = await Page.open(chrome.port, `http://${host}:${here}/data/${name}.html`, { log: () => {} });
    await page.send('Page.bringToFront');
    const { targetInfos } = await chrome.call('Target.getTargets', { filter: [{ type: 'tab' }] });
    const targetId = targetInfos.find((t) => t.url.endsWith(`/${name}.html`)).targetId;
    const seconds = {};
    let used = 0;
    const button = async (what) => {
      const worker = await Page.find(chrome.port, (t) => t.type === 'service_worker' && t.url.includes(ids[used]), { log: () => {} });
      const text = await worker.evaluate(`chrome.tabs.query({ active: true }).then(([t]) => chrome.action.get${what}({ tabId: t.id }))`);
      worker.socket.close();
      return text;
    };
    const click = async (which = 0) => {
      used = which;
      await chrome.call('Extensions.triggerAction', { id: ids[which], targetId }).catch(() => {});
      let now;
      for (let i = 0; i < (badge === '…' ? 5 : 100) && ['', '…'].includes((now = await button('BadgeText'))); ++i) await sleep(100);
      return now;
    };
    const see = async (points, limit) => {
      const from = performance.now();
      for (;;) {
        const { data } = await page.send('Page.captureScreenshot', { format: 'png' });
        const at = performance.now() - from;
        const names = await page.evaluate(`(async () => {
          const picture = await createImageBitmap(await new Blob([Uint8Array.from(atob('${data}'), (c) => c.charCodeAt(0))], { type: 'image/png' }));
          const c = new OffscreenCanvas(picture.width, picture.height).getContext('2d');
          c.drawImage(picture, 0, 0);
          const name = ([r, g, b]) => (r > 230 && g < 40 && b > 230 ? 'magenta' : r < 40 && g > 230 && b < 40 ? 'green' : r + g + b === 765 ? 'white' : [r, g, b].join(' '));
          return ${JSON.stringify(points)}.map(([x, y, , w = 1, h = 1]) => {
            const { data } = c.getImageData(x, y < 0 ? picture.height + y : y, w, h);
            let ours = 0;
            for (let i = 0; i < data.length; i += 4) ours += name(data.subarray(i, i + 3)) === 'magenta';
            return w * h > 1 && ours < 0.998 * w * h ? 'covered' : name(data.subarray(0, 3));
          });
        })()`);
        if (points.every(([, , want], i) => (want[0] === '!' ? names[i] !== want.slice(1) : names[i] === want))) return at / 1000;
        if (at > limit * 1000) {
          if (process.env.RIFE_PICTURES) writeFileSync(join(process.env.RIFE_PICTURES, `${name}.png`), Buffer.from(data, 'base64'));
          throw new Error(`${JSON.stringify(points)} within ${limit} s, but there is ${names.join(', ')}`);
        }
        await sleep(50);
      }
    };
    const inWorker = async (expression) => {
      const worker = await Page.find(chrome.port, (t) => t.type === 'service_worker' && t.url.includes(ids[used]), { log: () => {} });
      const result = await worker.evaluate(expression);
      worker.socket.close();
      return result;
    };
    const level = () => inWorker(levelIn(targetInfos.find((t) => t.targetId === targetId).url));
    // What RIFE Kit keeps, and what it writes
    const kept = async (more) => {
      const all = JSON.parse((await inWorker(`chrome.storage.local.get('rife-kit').then((all) => all['rife-kit'])`)) ?? '{}');
      if (!more) return all;
      const { language, ...rest } = all;
      return inWorker(`chrome.storage.local.set({ 'rife-kit': ${JSON.stringify(JSON.stringify({ ...rest, ...more }))} })`);
    };
    const bar = new Bar(page, name);
    try {
      await page.evaluate(
        `new Promise((done) => { const f = () => (${ready ?? `[...document.querySelectorAll('video')].every((v) => !v.src || v.readyState > 1)`} ? done() : setTimeout(f, 50)); f(); })`,
      );
      const from = performance.now();
      const pressed = click();
      await early?.({ bar });
      const text = await pressed;
      if (text !== badge) throw new Error(`the button says "${text}", not "${badge}"`);
      if (first.length) await see(first, 8);
      seconds.first = +((performance.now() - from) / 1000).toFixed(1);
      if ((await then?.({ page, see, click, bar, level, kept })) !== 'off' && badge === 'on') await click(); // off again: nothing stays in the page
      if (badge === 'on') {
        const left = () => page.evaluate(`document.querySelectorAll('rife-frames, rife-bar').length`);
        for (let i = 0; i < 20 && (await left()); ++i) await sleep(50);
        if (await left()) throw new Error('something stays in the page');
      }
      console.log(`ok     ${name} ${JSON.stringify(seconds)}`);
    } catch (e) {
      failed.push(name);
      console.log(`FAILED ${name}: ${e.message}; the button says "${await button('Title')}"`);
    }
    await page.close();
  }
} finally {
  await chrome.stop();
  for (const s of servers) (s.closeAllConnections(), s.close());
  for (const f of [...folders, pages]) rmSync(f, { recursive: true, force: true });
}
process.exitCode = failed.length ? 1 : 0;
