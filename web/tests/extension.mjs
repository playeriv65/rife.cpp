// The extension in a browser of its own, on pages like those of others, with the popup of its button: node tests/extension.mjs MODEL.gguf [NAME...]. Needs a GPU, a screen (RIFE_CHROME_WINDOW, DISPLAY; Xvfb
// will do) and ffmpeg (RIFE_FFMPEG). What the network draws is dyed magenta, so that a picture of the page tells what lies on top where.
// With RIFE_PLAYERS, a folder with node_modules of the players in tests/players.mjs, the pages with these too
import { execFileSync } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { free, Page, start } from '../tools/browser.mjs';
import { serve } from '../tools/serve.mjs';
import { App } from './app.mjs';
import { Bar, Popup } from './extension_parts.mjs';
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
  edit('popup.js', (s) => s.replace(`'https:'`, `'http:'`)); // the pages of this test
  edit('engine/bar.js', (s) => s.replace(`mode: 'closed'`, `mode: 'open'`));
  // A page of this name has a GPU that is too slow
  edit('engine/cover.js', (s) =>
    s.replace('this.second(player, status, level)', `this.second(player, document.title === 'slow' ? { ...status, late: 0.3, ms: 30 } : status, level)`),
  );
  if (!process.env.RIFE_AS_IT_IS)
    // for pictures to look at
    edit('engine/screen.js', (s) => s.replace(/return vec4f\(r, .*;/, 'return vec4f(1.0, 0.0, 1.0, 1.0);'));
  return folder;
}
const folders = [
  extension({ optional_host_permissions: ['http://127.0.0.1/*'] }),
  extension({ host_permissions: ['http://127.0.0.1/*', 'http://localhost/*'] }),
]; // before and after the user has said yes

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
const timed = Object.entries({ '360/3': 4, '480/3': 9, '720/3': 12 }).map(([level, ms]) => ({ level, gpu_mean_ms: ms, gpu_p99_ms: ms }));
const presets = [{ fps: 60, smooth: '360/3', balanced: '480/3', quality: '720/3' }];
const speed = { a: { at: '2026', sizes: [{ lines: 1080, items: timed, presets }] } }; // of a test in RIFE Kit
const cases = {
  bar: {
    page: html(
      `${box(video() + bar)}<input id="i"><script>window.got = []; for (const e of ['click', 'dblclick', 'keydown', 'keyup', 'wheel']) document.addEventListener(e, (x) => got.push(e + ' ' + (x.key ?? '')))</script>`,
    ),
    async early({ popup }) {
      await popup.says(/^Preparing new frames · Compiling \d+ \/ \d+$/, 5);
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
      await bar.seen(false, 5);
      await bar.move(300, 300);
      await bar.seen(true, 0.5);
      await bar.seen(false, 4);
      // A click opens the panel and reaches nothing of the page; beside the bar everything does
      await bar.move(300, 300);
      await bar.press('.bar');
      await bar.shot('panel');
      if (await got()) throw new Error('the page got a click on the bar');
      await bar.press('Smooth');
      await bar.says(/ · Smooth · /, 2);
      if ((await kept()).level !== 'smooth') throw new Error('the choice is not kept');
      await kept({ level: '360/3' }); // by hand, in RIFE Kit
      for (let i = 0; i < 40 && (await level()) !== '360/3'; ++i) await sleep(250);
      await bar.says(/ · By hand · 360 lines, block 3 · /, 5);
      if (!(await bar.panel()).startsWith('By hand · 360 lines, block 3')) throw new Error(`the panel says ${await bar.panel()}`);
      // Why new frames are missing, and what helps
      await kept({ level: '720/4' });
      await bar.press('.bar'); // the open panel says enough
      await page.evaluate(`document.title = 'slow'`);
      await bar.until(bar.note, (now) => now === 'This level is more than the GPU has time for, so some new frames are left out.Switch to Smooth', 20);
      await bar.shot('missing');
      await bar.press('Switch to Smooth');
      await page.evaluate(`document.title = 'page'`);
      await bar.until(bar.note, (now) => !now, 1);
      await bar.says(/ · Smooth · /, 3);
      await bar.press('.bar');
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
      await bar.says(/ · Balanced · /, 3);
      await bar.press('Turn off');
      for (let i = 0; i < 20 && (await bar.there()); ++i) await sleep(50);
      await see([[...middle, `!${ours}`]], 1);
      return 'off';
    },
  },
  // The popup, with two videos of which the larger one is meant
  popup: {
    page: html(`<video muted loop autoplay style="width:240px" src="small.webm"></video>${box(video() + bar)}`),
    see: [
      [480, 400, ours],
      [100, 60, `!${ours}`],
    ],
    async then({ bar, level, kept, popup, badge }) {
      await kept({ level: 'balanced' });
      await popup.open();
      await popup.says(/^24 → [3-6]\d fps · \d+ lines, block [34]( · Too slow)?$/, 5);
      if (!/^\d+\.\d of 1[67]\.\d ms$/.test(await popup.text('#ms'))) throw new Error(`the time is ${await popup.text('#ms')}`);
      await popup.press('#presets button');
      for (let i = 0; i < 40 && (await level()) !== '360/3'; ++i) await sleep(250);
      if ((await kept()).level !== 'smooth') throw new Error('the choice is not kept');
      await popup.press('#halves button');
      await bar.until(bar.halves, (now) => now.length === 2, 3);
      await popup.close();
      // Opened again it shows what is
      await popup.open();
      const all = `$('#on').ariaChecked + $('#halves button').ariaChecked + $('[aria-pressed=true]').textContent`;
      await popup.until(all, (now) => /^truetrueSmooth/.test(now), 2);
      await popup.says(/^24 → [3-6]\d fps · 360 lines, block 3/, 2);
      // Both follow whoever was last. The browser closes the popup when somebody clicks in the page
      await popup.close();
      await bar.move(300, 400);
      await bar.press('.bar');
      await bar.press('Quality');
      await popup.open();
      await popup.until(`$('[aria-pressed=true]')?.textContent`, (now) => now?.startsWith('Quality'), 2);
      await popup.press('#presets button');
      await bar.until(bar.pressed, (now) => now.startsWith('Smooth'), 2);
      await kept({ level: '720/4' }); // by hand, in RIFE Kit
      await popup.until(`$('#manual').textContent + !$('[aria-pressed=true]')`, (now) => now === 'By hand · 720 lines, block 4true', 2);
      await kept({ level: 'balanced' });
      await popup.press('#on');
      for (let i = 0; i < 20 && (await bar.there()); ++i) await sleep(50);
      await popup.until(`$('#on').ariaChecked`, (now) => now === 'false', 2);
      if (await badge()) throw new Error('the badge stays');
      // On, and the popup is closed at once by a click elsewhere
      void popup.page.evaluate(`$('#on').click(); setTimeout(close)`).catch(() => {});
      for (let i = 0; i < 40 && !(await bar.there()); ++i) await sleep(50);
      if (!(await bar.there())) throw new Error('nothing starts if the popup closes at once');
      popup.page = undefined;
      await popup.open();
      await popup.until(`$('#on').ariaChecked`, (now) => now === 'true', 2);
      await popup.press('#on');
      for (let i = 0; i < 20 && (await bar.there()); ++i) await sleep(50);
      return 'off';
    },
  },
  protected: {
    page: html(
      `<video id="v" muted loop style="width:960px;height:540px"></video><script>navigator.requestMediaKeySystemAccess('org.w3.clearkey', [{ initDataTypes: ['keyids'], videoCapabilities: [{ contentType: 'video/webm; codecs="vp9"' }] }]).then((a) => a.createMediaKeys()).then((k) => v.setMediaKeys(k)).then(() => { v.src = 'film.webm'; return v.play(); })</script>`,
    ),
    ready: 'v.currentTime > 0',
    badge: '',
    starts: false,
    line: /^This video is protected against copying, no new frames$/,
  },
  // Sites that the user has chosen. The second extension has the permission already, so the browser asks nothing
  site: {
    page: html(box(video() + bar)),
    starts: false,
    badge: '',
    async then({ page, see, popup, kept, badge, registered }) {
      const again = async () => {
        await page.send('Page.reload');
        await sleep(1000);
      };
      const next = () => page.evaluate(`document.querySelector('video').outerHTML = ${JSON.stringify(video('', 'small.webm'))}`);
      const switched = (wanted) => popup.until(`$('#site button').ariaChecked`, (now) => now === `${wanted}`, 2);
      await kept({ speed: undefined, sites: undefined, level: 'balanced' }, 1);
      await popup.open(1);
      if ((await popup.text('#itself')).replace(/\s/g, '') !== 'Startbyitselfonthissitelocalhost') throw new Error(await popup.text('#itself'));
      if (!(await popup.shows('#unmeasured'))) throw new Error('the popup does not say that nothing was measured');
      // Refused
      await popup.page.evaluate(`void (globalThis.really = chrome.permissions.request, chrome.permissions.request = async () => false)`);
      await popup.press('#site button');
      await sleep(700);
      await switched(false);
      if ((await registered()).length || (await kept()).sites) throw new Error('kept without a permission');
      await popup.page.evaluate(`void (chrome.permissions.request = really)`);
      // Allowed, but the device was never measured
      await popup.press('#site button');
      await switched(true);
      await sleep(1000);
      if (await badge()) throw new Error('it starts on a device that was never measured');
      await popup.press('#site button');
      await switched(false);
      await kept({ speed });
      await popup.press('#site button');
      await see([[...middle, ours]], 8); // the present page too
      await popup.close();
      if ((await registered()).join() !== 'http://localhost/*') throw new Error(`registered for ${await registered()}`);
      await again();
      await see([[...middle, ours]], 10);
      await next();
      await see([[...middle, `!${ours}`]], 1);
      await see([[...middle, ours]], 8);
      // Off by hand: until the page is loaded again
      await popup.open(1);
      await popup.until(`$('#on').ariaChecked`, (now) => now === 'true', 2);
      await popup.press('#on');
      await popup.close();
      await next();
      await sleep(4000);
      await see([[...middle, `!${ours}`]], 0.5);
      await again();
      await see([[...middle, ours]], 10);
      // Taken from the list, as the settings of the home page do: this page goes on, the next one is left alone
      await kept({ sites: {} });
      await sleep(1000);
      await see([[...middle, ours]], 0.5);
      if ((await registered()).length) throw new Error('still registered');
      await again();
      await sleep(4000);
      await see([[...middle, `!${ours}`]], 0.5);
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
  // The player has a button in the corner, which comes with the mouse
  corner: {
    page: html(
      box(
        video() +
          '<div id="more" style="position:absolute;top:18px;right:12px;width:36px;height:24px;cursor:pointer;display:none"></div>' +
          `<script>addEventListener('mousemove', () => (more.style.display = 'block'))</script>`,
      ),
    ),
    see: [[...middle, ours]],
    async then({ bar }) {
      await bar.says(/fps/, 5);
      await bar.move(300, 300);
      await sleep(700);
      await bar.free();
      await bar.press('.bar');
      if (!(await bar.open())) throw new Error('the bar does not open below the button');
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
    badge: '',
    line: /^There is no video on this page$/,
    async then({ page, see }) {
      await page.evaluate(`f.contentDocument.body.innerHTML = ${JSON.stringify(video())}`);
      await see([[...middle, ours]], 8);
    },
  },
  closed: {
    page: html(video('', `http://localhost:${elsewhere}/data/film.webm`)),
    badge: '', // another site that does not allow others to read
    line: /^The site does not let other pages read this video/,
    async then({ bar }) {
      await bar.says(/^RIFEThe site does not let other pages read this video/, 1);
      await bar.shot('closed');
    },
  },
  // No https, so the browser offers no WebGPU
  insecure: {
    page: html(video()),
    host: 'insecure.test',
    badge: '',
    async then({ bar }) {
      await bar.says(/^RIFEThis page does not use https/, 1);
    },
  },
  // The click comes before the video
  later: {
    page: html(box('')),
    badge: '',
    line: /^There is no video on this page$/,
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
    badge: '',
    starts: false,
    line: /^The video belongs to another site, 127\.0\.0\.1$/,
    async then({ click, see, page, popup }) {
      if (!(await popup.shows('#allow'))) throw new Error('the popup does not offer to allow the site');
      await popup.close();
      if ((await click({ which: 1, seconds: 10 })) !== 'on') throw new Error('not on after the user has said yes');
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
const flags = [
  '--enable-unsafe-extension-debugging',
  '--window-size=1920,1080',
  '--autoplay-policy=no-user-gesture-required',
  '--mute-audio',
  '--host-resolver-rules=MAP insecure.test 127.0.0.1',
];
let chrome = await start(flags);
const failed = [];

// Attached all the time, else the browser ends it
const workers = new Map();
async function inWorker(id, expression) {
  if (workers.get(id)?.socket.readyState !== 1)
    workers.set(id, await Page.find(chrome.port, (t) => t.type === 'service_worker' && t.url.includes(id), { seconds: 10, log: () => {} }));
  return workers.get(id).evaluate(expression);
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
    const popup = new Popup(chrome, [id], targetInfos.find((t) => t.url.endsWith('/own.html')).targetId);
    await popup.open();
    await popup.press('#on');
    await popup.close();
    const level = levelIn(`http://localhost:${here}/data/own.html`);
    const uses = async (wanted, seconds) => {
      let now;
      for (let i = 0; i < 4 * seconds; ++i, await sleep(250)) if ((now = await inWorker(id, level)) === wanted) return;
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
    await bar.press('Settings');
    await (await Page.find(chrome.port, isHome(id), { seconds: 5 })).close();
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
  await inWorker(ids[1], '0'); // while it is there
  for (const name of names.length ? names.filter((name) => cases[name]) : Object.keys(cases)) {
    const { ready, badge: wanted = 'on', starts = true, line, host = 'localhost', see: first = [], early, then } = cases[name];
    const page = await Page.open(chrome.port, `http://${host}:${here}/data/${name}.html`, { log: () => {} });
    await page.send('Page.bringToFront');
    const { targetInfos } = await chrome.call('Target.getTargets', { filter: [{ type: 'tab' }] });
    const targetId = targetInfos.find((t) => t.url.endsWith(`/${name}.html`)).targetId;
    const seconds = {};
    let used = 0;
    const popup = new Popup(chrome, ids, targetId);
    const worker = (expression) => inWorker(ids[used], expression);
    const badge = () => worker(`chrome.tabs.query({ active: true }).then(([t]) => chrome.action.getBadgeText({ tabId: t.id }))`);
    // The switch in the popup, as people use it. Returns the badge of the button
    const click = async ({ which = 0, during, seconds = wanted ? 10 : 1 } = {}) => {
      used = which;
      await popup.open(which);
      await popup.press('#on');
      await during?.({ popup });
      let now;
      for (let i = 0; i < 10 * seconds && !(now = await badge()); ++i) await sleep(100);
      await popup.close();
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
    const level = () => worker(levelIn(targetInfos.find((t) => t.targetId === targetId).url));
    // What RIFE Kit keeps, and what it writes
    const kept = async (more, which = used) => {
      used = which;
      const all = JSON.parse((await worker(`chrome.storage.local.get('rife-kit').then((all) => all['rife-kit'])`)) ?? '{}');
      if (!more) return all;
      const { language, ...rest } = all;
      return worker(`chrome.storage.local.set({ 'rife-kit': ${JSON.stringify(JSON.stringify({ ...rest, ...more }))} })`);
    };
    const registered = () => worker(`chrome.scripting.getRegisteredContentScripts().then((all) => all.flatMap((s) => s.matches))`);
    const bar = new Bar(page, name);
    try {
      await page.evaluate(
        `new Promise((done) => { const f = () => (${ready ?? `[...document.querySelectorAll('video')].every((v) => !v.src || v.readyState > 1)`} ? done() : setTimeout(f, 50)); f(); })`,
      );
      const from = performance.now();
      if (line) {
        await popup.open();
        await popup.says(line, 2);
      }
      const text = starts ? await click({ during: early }) : '';
      if (text !== wanted) throw new Error(`the button says "${text}", not "${wanted}"`);
      if (first.length) await see(first, 8);
      seconds.first = +((performance.now() - from) / 1000).toFixed(1);
      if ((await then?.({ page, see, click, bar, level, kept, popup, badge, registered })) !== 'off' && wanted === 'on') await click(); // off again: nothing stays in the page
      if (wanted === 'on') {
        const left = () => page.evaluate(`document.querySelectorAll('rife-frames, rife-bar').length`);
        for (let i = 0; i < 20 && (await left()); ++i) await sleep(50);
        if (await left()) throw new Error('something stays in the page');
      }
      console.log(`ok     ${name} ${JSON.stringify(seconds)}`);
    } catch (e) {
      failed.push(name);
      console.log(`FAILED ${name}: ${e.message}`);
    }
    await popup.close();
    await page.close();
  }

  // Where no extension may be
  if (!names.length || names.includes('browser')) {
    const page = await Page.open(chrome.port, 'chrome://version', { log: () => {} });
    await page.send('Page.bringToFront');
    const { targetInfos } = await chrome.call('Target.getTargets', { filter: [{ type: 'tab' }] });
    const popup = new Popup(chrome, ids, targetInfos.find((t) => t.url.startsWith('chrome://version')).targetId);
    await popup.open();
    await popup.says(/^Does not work on this page$/, 2);
    if (!(await popup.page.evaluate(`$('#on').disabled`)) || (await popup.shows('#site'))) throw new Error('the switches can be used where they do nothing');
    await popup.close();
    await page.close();
    console.log(`ok     browser, the popup was there after ${Math.round(popup.opened)} ms`);
  }

  // The browser started again keeps the sites. An extension that came through the debugging port is gone then, so here it is one of the command line
  if (!names.length || names.includes('restart')) {
    await chrome.stop();
    workers.clear();
    const again = [...flags, `--load-extension=${folders[1]}`, '--disable-features=DisableLoadExtensionCommandLineSwitch'];
    chrome = await start(again);
    const kept = JSON.stringify(JSON.stringify({ speed, sites: { localhost: ['http://localhost/*'] } }));
    await inWorker(ids[1], `chrome.storage.local.set({ 'rife-kit': ${kept} })`);
    await sleep(1000);
    await chrome.stop(true);
    workers.clear();
    chrome = await start(again, chrome.profile);
    const page = await Page.open(chrome.port, `http://localhost:${here}/data/own.html`, { log: () => {} });
    await page.send('Page.bringToFront');
    let on;
    for (let i = 0; i < 60 && !(on = await page.evaluate(`!!document.querySelector('rife-frames')`)); ++i) await sleep(250);
    if (!on) throw new Error('nothing starts after the browser was started again');
    console.log('ok     restart');
  }
} catch (e) {
  failed.push('browser');
  console.log(`FAILED ${e.message}`);
} finally {
  await chrome.stop();
  for (const s of servers) (s.closeAllConnections(), s.close());
  for (const f of [...folders, pages]) rmSync(f, { recursive: true, force: true });
}
process.exitCode = failed.length ? 1 : 0;
