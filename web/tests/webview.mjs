// What RIFE Kit for Android puts into the pages of other sites, without a phone: this program plays the app (PageLink.kt), a world of its own in Chrome is that of the WebView, and the pages are as strict as those of large sites.
//   node tests/webview.mjs FOLDER MODEL [NAME]...      FOLDER: what webview/build.mjs wrote
// Needs RIFE_FFMPEG, openssl, and what web/README.md says of a Chrome for tests.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { createServer } from 'node:https';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { free, Page, start } from '../tools/browser.mjs';

const [folder, model, ...names] = process.argv.slice(2);
if (!model) throw new Error('usage: node tests/webview.mjs FOLDER MODEL [NAME]...');
const work = mkdtempSync(join(tmpdir(), 'rife-webview-'));
const text = (name) => readFileSync(join(folder, name), 'utf8');
const wait = (ms) => new Promise((done) => setTimeout(done, ms));
async function until(what, name, seconds = 60) {
  let last;
  for (const end = Date.now() + 1000 * seconds; Date.now() < end; await wait(250)) if ((last = await what())) return last;
  throw new Error(`${name}: not within ${seconds} s`);
}

execFileSync(
  process.env.RIFE_FFMPEG ?? 'ffmpeg',
  [
    ...['-v', 'error', '-f', 'lavfi', '-i', 'testsrc2=size=320x192:rate=24', '-t', '20', '-c:v', 'libx264', '-pix_fmt', 'yuv420p', '-g', '24'],
    ...['-movflags', 'frag_keyframe+empty_moov+default_base_moof', join(work, 'film.mp4')],
  ],
  { stdio: 'inherit' },
);
execFileSync(process.env.RIFE_FFMPEG ?? 'ffmpeg', [
  ...['-v', 'error', '-i', join(work, 'film.mp4'), '-c:v', 'libvpx-vp9', '-deadline', 'realtime', '-cpu-used', '8', '-g', '24'],
  ...['-cluster_time_limit', '1000', join(work, 'film.webm')],
]);
// As it comes from sites that cut the stream where the network does: 0.4 s each, the key frames anywhere in them, pictures out of their order
execFileSync(process.env.RIFE_FFMPEG ?? 'ffmpeg', [
  ...['-v', 'error', '-f', 'lavfi', '-i', 'testsrc2=size=320x192:rate=24', '-t', '20', '-c:v', 'libx264', '-pix_fmt', 'yuv420p', '-g', '55', '-bf', '3'],
  ...['-frag_duration', '400000', '-movflags', 'empty_moov+default_base_moof', join(work, 'small.mp4')],
]);
// Short films held upright, of the sizes and rates that one follows on another in: the second does with the network of the first, the last does not
const SHORT = [
  [180, 320, 24],
  [144, 256, 30],
  [180, 320, 30],
  [270, 480, 24],
];
SHORT.forEach(([width, height, rate], n) =>
  execFileSync(process.env.RIFE_FFMPEG ?? 'ffmpeg', [
    ...['-v', 'error', '-f', 'lavfi', '-i', `testsrc2=size=${width}x${height}:rate=${rate}`, '-t', '20', '-c:v', 'libx264', '-pix_fmt', 'yuv420p'],
    ...['-movflags', '+faststart', join(work, `short${n}.mp4`)],
  ]),
);
writeFileSync(join(work, 'req'), '[req]\ndistinguished_name = name\n[name]\n');
execFileSync(
  'openssl',
  [
    'req',
    '-x509',
    '-newkey',
    'rsa:2048',
    '-nodes',
    '-days',
    '2',
    '-subj',
    '/CN=localhost',
    ...['-config', '-keyout', '-out'].flatMap((o) => [o, join(work, { '-config': 'req', '-keyout': 'key', '-out': 'cert' }[o])]),
  ],
  { stdio: 'ignore' },
);

// Two sites: another port is another origin
const [port, beside] = [free(), free()];
const [here, there] = [`https://localhost:${port}`, `https://localhost:${beside}`];
const codec = 'video/mp4; codecs="avc1.64000d"';
const parts = `const m = new MediaSource(); v.src = URL.createObjectURL(m); m.onsourceopen = async () => { const b = m.addSourceBuffer('${codec}'); b.appendBuffer(await (await fetch('/film.mp4')).arrayBuffer()); };`;
const page = (script, video = '') =>
  `<!doctype html><title>x</title><body style="margin:0"><div id="box"><video id="v" muted loop autoplay playsinline style="width:640px" ${video}></video></div><script nonce="n">document.adoptedStyleSheets = []; const v = document.getElementById('v'); ${script}</script>`;
const strict = (wasm) =>
  `default-src 'none'; script-src 'nonce-n' ${wasm}; media-src blob:; connect-src 'self'; style-src 'unsafe-inline'; require-trusted-types-for 'script'`;
// As the sites with short videos do it: one fills the window, a swipe brings the next, and only the one that is seen plays
const swipe = `<!doctype html><title>x</title><style>body{margin:0}#all{height:100vh;overflow-y:scroll;scroll-snap-type:y mandatory}video{display:block;height:100vh;width:100%;scroll-snap-align:start}</style>
<div id="all">${SHORT.map((_, n) => `<video src="/short${n}.mp4" muted loop playsinline preload="auto"></video>`).join('')}</div>
<script nonce="n">const seen = new IntersectionObserver((all) => all.forEach(({ target, isIntersecting }) => (isIntersecting ? target.play() : target.pause())), { threshold: 0.6 });
document.querySelectorAll('video').forEach((v) => seen.observe(v));</script>`;
const PAGES = {
  '/open': [page(parts)],
  '/strict': [page(parts), strict("'wasm-unsafe-eval'")],
  '/no_wasm': [page(parts), strict('')],
  '/frame': [`<!doctype html><title>x</title><body><iframe src="${there}/open" allow="autoplay" width="700" height="500"></iframe>`],
  '/foreign': [page('', `src="${there}/film.mp4"`)],
  '/swipe': [swipe],
  '/empty': ['<!doctype html><title>x</title><p>no video'],
  '/narrow': [
    '<!doctype html><title>x</title><meta name="viewport" content="width=device-width, initial-scale=1"><script>const first = innerWidth;</script><p>no video',
  ],
  '/plain': ['<!doctype html><title>x</title><p>no video'],
};
const answers = (request, answer) => {
  if (/^\/\w+\.(mp4|webm)$/.test(request.url)) {
    const all = readFileSync(join(work, request.url));
    const [, from] = /bytes=(\d+)-$/.exec(request.headers.range) ?? [];
    answer.setHeader('content-type', `video/${request.url.split('.')[1]}`);
    if (from) answer.writeHead(206, { 'content-range': `bytes ${from}-${all.length - 1}/${all.length}`, 'accept-ranges': 'bytes' });
    return answer.end(all.subarray(Number(from ?? 0)));
  }
  const [html, rules] = PAGES[request.url] ?? [];
  if (!html) return answer.writeHead(404).end();
  if (rules) answer.setHeader('content-security-policy', rules);
  answer.setHeader('content-type', 'text/html').end(html);
};
const servers = [port, beside].map((at) => createServer({ key: readFileSync(join(work, 'key')), cert: readFileSync(join(work, 'cert')) }, answers).listen(at));

// Three rules that a page may have around its video, controls over it, and the fragments of a player cut anywhere
const pieces = `const m = new MediaSource(); v.src = URL.createObjectURL(m); m.onsourceopen = async () => { const b = m.addSourceBuffer('${codec}'); const all = await (await fetch('/film.mp4')).arrayBuffer();
  for (let at = 0; at < all.byteLength; at += 50000) { b.appendBuffer(all.slice(at, at + 50000)); await new Promise((done) => (b.onupdateend = done)); } m.endOfStream(); };`;
const around = (video, script) =>
  `<!doctype html><title>x</title><style>body{margin:0;background:#123456;height:3000px}#a{background:#000;width:700px;height:500px;position:relative}#b{position:absolute;inset:0;background:#222}
#behind{position:absolute;inset:0;background:#f0f}video{position:absolute;left:20px;top:30px;width:640px;height:384px}#over{position:absolute;left:300px;top:200px;width:50px;height:50px;background:#ff0}</style>
<div id="a"><div id="b"><div id="behind"></div><video id="v" ${video} muted loop autoplay playsinline></video><div id="over"></div></div></div><script nonce="n">const v = document.getElementById('v'); ${script}</script>`;
const webm = pieces.replace(codec, 'video/webm; codecs="vp9"').replace('/film.mp4', '/film.webm');
const two = `<!doctype html><title>x</title><style>body{margin:0}video{display:block;width:640px;height:384px}</style>
<video id="v" src="/film.mp4" muted autoplay playsinline></video><video id="w" src="/short0.mp4" muted playsinline style="width:320px;height:192px"></video>`;
Object.assign(PAGES, {
  '/film_webm': [around('', webm)],
  '/film_controls': [around('src="/film.mp4" controls', '')],
  '/film_two': [two],
  // A page that ends all timers, of which all scripts of a page share the numbers, before there is a video
  '/film_timers': [around('', "setTimeout(() => { for (let i = 0; i < 1000; ++i) clearInterval(i); v.src = '/film.mp4'; }, 1500);")],
  // A picture smaller than its element, as short videos have it, with things of the page behind it: one that fills all, one at the edge
  '/film_behind': [
    around('src="/film.mp4" style="height:480px"', '').replace(
      '<video',
      '<div style="position:absolute;left:0;top:0;width:45px;height:500px;background:#0ff"></div><video',
    ),
  ],
  '/film_turned': [around('src="/film.mp4" style="transform:scaleX(-1)"', '')],
});
// VP9 for the first seconds, then the same buffer goes on with H.264, as YouTube does it when the quality changes
const changes = `const m = new MediaSource(); v.src = URL.createObjectURL(m); m.onsourceopen = async () => { const b = m.addSourceBuffer('video/webm; codecs="vp9"'); const get = async (url) => (await fetch(url)).arrayBuffer();
  const add = async (all) => { b.appendBuffer(all); await new Promise((done) => (b.onupdateend = done)); }; const all = await get('/film.webm'); await add(all.slice(0, all.byteLength / 4)); b.abort(); await new Promise((done) => setTimeout(done, 1500));
  b.changeType('${codec}'); await add(await get('/film.mp4')); };`;
// A live stream: its times are those of the day, and the browser itself brings them to where the page is
const live = pieces.replace('const all =', "b.mode = 'sequence'; const all =").replace('/film.mp4', '/small.mp4');
// Films for the thumb: the page lies behind the player, but its header and buttons over it; a black layer that no finger finds; the picture is larger than the window
const thumb = `<!doctype html><title>x</title><style>body{margin:0;background:#fff}#app{position:relative;height:600px;background:#000}#dark{position:absolute;inset:0;background:#000;pointer-events:none}
header{position:fixed;left:0;top:0;width:100%;height:48px;background:#08f;z-index:3}#player{position:absolute;left:0;top:-12px;width:800px;height:624px;overflow:hidden}video{width:100%;height:100%;object-fit:cover;pointer-events:none}</style>
<div id="app"><header></header><div id="dark"></div></div><div id="player"><video id="v" src="/film.mp4" muted loop autoplay playsinline></video></div>`;
Object.assign(PAGES, { '/film_changes': [around('', changes)], '/film_live': [around('', live)], '/film_thumb': [thumb] });
Object.assign(PAGES, { '/film': [around('src="/film.mp4"', '')], '/film_parts': [around('', pieces), strict('')] });

const LINK =
  'globalThis.rifeParts = []; globalThis.rifeKit = { postMessage: (all) => (typeof all === "string" ? rifeKitSays(all) : rifeParts.push({ ...JSON.parse(new TextDecoder().decode(new Uint8Array(all, 4, new DataView(all).getUint32(0, true)))), length: all.byteLength })) }; globalThis.rifeKitHears = (data, base64) => rifeKit.onmessage({ data: base64 ? Uint8Array.from(atob(data), (c) => c.charCodeAt(0)).buffer : data });';

// A <video> whose picture is out of the way
const OPEN = "[...document.querySelectorAll('video')].some((v) => v.style.objectPosition.startsWith('100000px'))";

// The app. What it does with a question is what PageLink.kt does
class App {
  static async open(chrome, url, { starts = true, more = [], film = false } = {}) {
    const app = new App();
    Object.assign(app, { starts, url, film, films: [], kept: {}, times: {}, frames: new Map(), asked: [], workers: 0, log: [] });
    app.page = await Page.open(chrome.port, 'about:blank', { log: (...all) => app.log.push(all.join(' ')) });
    const { page } = app;
    const { receive } = page;
    page.receive = (message) => {
      const { method, params } = message;
      if (method === 'Runtime.bindingCalled') void app.says(params.executionContextId, JSON.parse(params.payload));
      if (method === 'Target.attachedToTarget' && params.targetInfo.type === 'worker') ++app.workers;
      if (method === 'Runtime.executionContextsCleared') app.frames.clear();
      if (!message.id || page.waiting.has(message.id)) receive.call(page, message);
    };
    await page.send('Target.setAutoAttach', { autoAttach: true, waitForDebuggerOnStart: false, flatten: true });
    await page.send('Runtime.addBinding', { name: 'rifeKitSays', executionContextName: 'rife' });
    for (const source of [LINK, text('start.js'), ...more]) await page.send('Page.addScriptToEvaluateOnNewDocument', { source, worldName: 'rife' });
    if (film) {
      await page.send('Emulation.setDeviceMetricsOverride', { width: 800, height: 600, deviceScaleFactor: 1, mobile: false });
      await page.send('Page.addScriptToEvaluateOnNewDocument', { source: text('tap.js') });
      await page.send('Emulation.setDefaultBackgroundColorOverride', { color: { r: 0, g: 255, b: 0, a: 1 } }); // what lies below the page
    }
    await page.send('Page.navigate', { url });
    return app;
  }
  run = (contextId, expression) => this.page.send('Runtime.evaluate', { contextId, expression }).catch(() => {});
  tell = (context, all) => this.run(context, `rifeKitHears(${JSON.stringify(JSON.stringify(all))})`);
  async says(context, { ask, value, id }) {
    this.asked.push(ask === 'wide' ? [ask, value] : ask);
    if (ask === 'button') this.lit = value;
    const send = (value) => this.tell(context, { answer: id, value });
    if (ask === 'here') this.frames.set(context, true);
    if (ask === 'engine') await this.run(context, text('page.js'));
    if (ask === 'monitor') await this.run(context, text('monitor.js'));
    if (ask === 'text') return send(text(`${value}.js`));
    if (ask === 'file') {
      const number = Buffer.alloc(4);
      number.writeUInt32LE(id);
      const all = Buffer.concat([number, readFileSync(value === 'model' ? model : join(folder, 'plan.wasm'))]);
      return this.run(context, `rifeKitHears('${all.toString('base64')}', true)`);
    }
    if (ask === 'starts') return send(this.starts);
    if (ask === 'film') return send(this.film);
    if (/^film\./.test(ask)) this.films.push([ask.slice(5), value]);
    if (ask === 'get') return send(value === 'rife-kit' ? JSON.stringify(this.kept) : this.times);
    if (ask === 'set' && value['rife-times']) this.times = value['rife-times'];
    return send(null);
  }
  say(name, value) {
    for (const frame of this.frames.keys()) void this.tell(frame, { name, value });
  }
  // What every frame has
  async all() {
    const expression = 'rifeApp.content?.look()';
    const found = [...this.frames.keys()].map((contextId) =>
      this.page.send('Runtime.evaluate', { contextId, expression, returnByValue: true }).catch(() => {}),
    );
    return (await Promise.all(found)).map((all) => all?.result.value);
  }
  look = async () => (await this.all()).find((value) => value?.on);
  state = (is, seconds) =>
    until(async () => ((await this.look())?.now?.is === is ? this.look() : undefined), is, seconds).catch(async (e) => {
      throw new Error(`${e.message}; now ${JSON.stringify(await this.all())}; ${this.log.join('\n')}`);
    });
  // What is seen at these places; green: what lies below the page
  async colors(places) {
    const { data } = await this.page.send('Page.captureScreenshot', { format: 'png' });
    return this.page
      .evaluate(`(async () => { const i = new Image(); i.src = 'data:image/png;base64,${data}'; await i.decode(); const c = new OffscreenCanvas(i.width, i.height).getContext('2d'); c.drawImage(i, 0, 0);
      return ${JSON.stringify(places)}.map(([x, y]) => [...c.getImageData(x, y, 1, 1).data].slice(0, 3).join()); })()`);
  }
  // The next question about a film after what was heard until now
  next = (name, is = () => true, seconds = 10) => until(() => this.films.find(([what, value]) => what === name && is(value))?.[1], name, seconds);
  // The pieces of a stream that the app has got
  async pieces(are, seconds = 10) {
    const [contextId] = this.frames.keys();
    const all = async () => (await this.page.send('Runtime.evaluate', { contextId, expression: 'rifeParts', returnByValue: true })).result.value;
    return until(async () => ((found) => are(found) && found)(await all()), 'the pieces', seconds).catch(async (e) => {
      throw new Error(`${e.message}; ${JSON.stringify((await all()).slice(-3))}`);
    });
  }
  // The player has the picture: the hole opens
  async shows({ n, place }) {
    this.say('film', { n, state: 'shows', place });
    await until(() => this.page.evaluate(OPEN), 'the hole', 5);
    await wait(200);
  }
  close = () => this.page.close();
}

const all = {
  async open(chrome) {
    const app = await App.open(chrome, `${here}/open`);
    await app.state('new');
    assert.equal(app.workers, 1, 'the page allows a worker');
    await until(() => Object.keys(app.times).length, 'the times are kept');
    assert.deepEqual(await app.page.evaluate("['rifeKit', 'rifeApp', 'rifeKitSays'].map((name) => typeof globalThis[name])"), Array(3).fill('undefined'));
    await app.page.send('Page.bringToFront');
    await app.page.evaluate("document.getElementById('box').requestFullscreen()");
    await until(() => app.asked.some((ask) => ask[0] === 'wide' && ask[1] === true), 'wide', 5);
    return app;
  },
  // No worker, no import, no fetch of ours, and trusted types
  async strict(chrome) {
    const app = await App.open(chrome, `${here}/strict`);
    await app.state('new');
    return app;
  },
  async no_wasm(chrome) {
    const app = await App.open(chrome, `${here}/no_wasm`);
    assert.match((await app.state('failed')).now.message, /WebAssembly/);
    return app;
  },
  // From one short video to the next the network stays open, unless the next one is larger
  async swipe(chrome) {
    const app = await App.open(chrome, `${here}/swipe`);
    await app.page.send('Page.bringToFront');
    await until(() => app.page.evaluate("document.querySelectorAll('video').length === 4"), 'the page', 10);
    const times = [];
    for (const [n, [width]] of SHORT.entries()) {
      const from = Date.now();
      await app.page.evaluate(`document.querySelectorAll('video')[${n}].scrollIntoView({ behavior: 'instant' })`);
      await until(async () => ((all) => all?.now?.is === 'new' && all.lines === width)(await app.look()), `video ${n}`, 60);
      times.push(Date.now() - from);
    }
    console.log(`  ms until new frames: ${times.join(', ')}`);
    assert.equal(app.workers, 2);
    return app;
  },
  async frame(chrome) {
    const app = await App.open(chrome, `${here}/frame`);
    await app.state('new');
    assert.equal(app.frames.size, 2);
    return app;
  },
  async foreign(chrome) {
    const app = await App.open(chrome, `${here}/foreign`);
    await app.state('unreadable');
    return app;
  },
  // Nothing of ours is loaded without a video, or where the user does not want it
  async idle(chrome) {
    const app = await App.open(chrome, `${here}/empty`);
    await wait(1500);
    assert.deepEqual(app.asked, ['here']);
    await app.close();
    const off = await App.open(chrome, `${here}/open`, { starts: false });
    await wait(2500);
    assert.deepEqual(off.asked, ['here', 'starts']);
    return off;
  },
  // The switch and the preset of the browser
  async told(chrome) {
    const app = await App.open(chrome, `${here}/open`, { starts: false });
    await until(() => app.asked.includes('starts'), 'starts', 10);
    app.say('start');
    await app.state('new');
    app.kept = { level: 'smooth' };
    app.say('changed', { 'rife-kit': { newValue: JSON.stringify(app.kept), oldValue: '{}' } });
    await until(async () => (await app.look())?.choice.chosen === 'smooth', 'the preset', 5);
    app.say('stop');
    await until(async () => !(await app.look()), 'off', 5);
    app.say('start');
    await app.state('new');
    app.say('rest');
    await until(() => app.page.evaluate("document.getElementById('v').paused"), 'the film waits', 5);
    return app;
  },
  // The page for computers on a phone 412 wide: also for the first script of the page, and where the page asks for nothing
  async wide(chrome) {
    const app = await App.open(chrome, `${here}/empty`, { more: [text('wide.js')] });
    await app.page.send('Emulation.setDeviceMetricsOverride', { width: 412, height: 915, deviceScaleFactor: 1, mobile: true });
    for (const [path, what] of [
      ['narrow', 'innerWidth'],
      ['narrow', 'first'],
      ['plain', 'innerWidth'],
    ]) {
      await app.page.send('Page.navigate', { url: `${here}/${path}` });
      await until(
        async () => (await app.page.evaluate(`location.pathname === '/${path}' && document.readyState === 'complete' ? ${what} : 0`)) >= 1280,
        `${path} ${what}`,
        5,
      );
    }
    return app;
  },
  // The app shows the video: the page has a hole in the right place, everything else stays, and it goes when the page moves
  async film(chrome) {
    const app = await App.open(chrome, `${here}/film`, { film: true });
    const [, open] = await until(() => app.films.find(([what]) => what === 'open'), 'open', 10);
    assert.equal(open.address, `${here}/film.mp4`);
    assert.equal(open.referrer, ''); // the page says nothing
    assert.deepEqual(open.place, { left: 20, top: 30, width: 640, height: 384, fit: 'contain' });
    assert.equal(open.clock.runs, true);
    assert.ok(Math.abs(open.clock.at - Date.now()) < 5000);
    const colors = (...places) => app.colors(places);
    const HERE = [
      [22, 32],
      [658, 412],
      [320, 220],
      [10, 10],
      [690, 450],
      [750, 300],
    ];
    const before = await colors(...HERE);
    assert.deepEqual(before.slice(2), ['255,255,0', '255,0,255', '255,0,255', '18,52,86']);
    const shows = () => app.say('film', { n: open.n, state: 'shows', place: open.place });
    shows();
    await wait(300);
    assert.deepEqual(await colors(...HERE), ['0,255,0', '0,255,0', ...before.slice(2)]);
    await app.page.evaluate('v.currentTime = 7');
    await until(() => app.films.some(([what, { clock }]) => what === 'clock' && clock.time >= 7), 'the jump', 5);
    app.say('film', { n: open.n, state: 'hidden' });
    await wait(300);
    assert.deepEqual((await colors(...HERE)).slice(2), before.slice(2));
    assert.equal(await app.page.evaluate("document.querySelectorAll('[style*=opacity], [style*=background], [style*=object]').length"), 0);
    // While the page moves the page's own picture is seen, then the place is another
    shows();
    await wait(300);
    app.films.length = 0;
    await app.page.evaluate('scrollTo(0, 50)');
    await wait(60);
    assert.equal(await app.page.evaluate(OPEN), false);
    const [, moved] = await until(() => app.films.find(([what]) => what === 'place'), 'the place', 5);
    assert.equal(moved.place.top, -20);
    app.say('film', { n: open.n, state: 'shows', place: moved.place });
    await wait(300);
    assert.equal(await app.page.evaluate(OPEN), true);
    // The next video of the same element
    app.films.length = 0;
    await app.page.evaluate("v.src = '/short0.mp4'");
    const next = await until(() => app.films.find(([what]) => what === 'open'), 'the next', 10);
    assert.deepEqual(
      app.films.map(([what]) => what).filter((what) => /open|close/.test(what)),
      ['close', 'open'],
    );
    assert.notEqual(next[1].n, open.n);
    // Does not work: the page makes the frames
    app.say('film', { n: next[1].n, state: 'failed', why: 'test' });
    await until(() => app.asked.includes('engine'), 'the way in the page', 5);
    assert.equal(await app.page.evaluate(OPEN), false);
    return app;
  },
  async film_parts(chrome) {
    const app = await App.open(chrome, `${here}/film_parts`, { film: true });
    const [, open] = await until(() => app.films.find(([what]) => what === 'open'), 'open', 10);
    assert.deepEqual([open.address, open.parts], [undefined, true]);
    const found = await app.pieces((all) => all.at(-1)?.end > 19.9);
    assert.equal(found[0].init, true);
    assert.deepEqual(
      found.filter((p) => p.key).map((p) => Math.round(p.start)),
      [...Array(20).keys()],
    );
    assert.ok(found.every((p) => p.n === open.n && p.length > 50));
    return app;
  },
  // Pieces of any size, wherever the page cuts them, follow each other by the time of the page, and begin at every key frame
  async film_live(chrome) {
    const app = await App.open(chrome, `${here}/film_live`, { film: true });
    await app.next('open');
    const found = await app.pieces((all) => all.at(-1)?.end > 19.9);
    assert.equal(found[0].init, true);
    const pieces = found.slice(1);
    pieces.forEach((p, n) => n && assert.ok(Math.abs(p.start - pieces[n - 1].end) < 0.01, `${p.start} after ${pieces[n - 1].end}`));
    assert.deepEqual(pieces.filter((p) => p.key).map((p) => Math.round((p.start * 24) / 55)), [...Array(9).keys()]); // prettier-ignore
    assert.ok(pieces[0].start < 0.2);
    return app;
  },
  // Another format in the same buffer
  async film_changes(chrome) {
    const app = await App.open(chrome, `${here}/film_changes`, { film: true });
    const { n } = await app.next('open');
    const found = await app.pieces((all) => all.at(-1)?.end > 19.9);
    assert.deepEqual([...new Set(found.filter((p) => !p.init).map((p) => p.webm))], [true, false]);
    assert.equal(found.filter((p) => p.init).length, 2);
    assert.ok(!app.films.some(([what]) => what === 'close') && found.every((p) => p.n === n));
    return app;
  },
  async film_thumb(chrome) {
    const app = await App.open(chrome, `${here}/film_thumb`, { film: true });
    const open = await app.next('open');
    assert.equal(open.place.top, -12);
    const HERE = [[400, 24], [10, 60], [400, 300], [700, 560]]; // prettier-ignore
    await app.shows(open);
    assert.deepEqual(await app.colors(HERE), ['0,136,255', '0,255,0', '0,255,0', '0,255,0']);
    return app;
  },
  async film_webm(chrome) {
    const app = await App.open(chrome, `${here}/film_webm`, { film: true });
    const { n } = await app.next('open');
    const found = await app.pieces((all) => all.at(-1)?.end > 19.9);
    assert.equal(found[0].init, true);
    assert.ok(found.slice(1).every((p) => p.n === n && p.webm && p.length > 50));
    return app;
  },
  // What the user does with the page's own video is what the player is told
  async film_follows(chrome) {
    const app = await App.open(chrome, `${here}/film_controls`, { film: true });
    const open = await app.next('open');
    assert.equal(app.lit, undefined);
    await app.shows(open);
    assert.equal(app.lit, true, 'the button of the browser');
    const clocks = (is) => ((app.films.length = 0), app.next('clock', ({ clock }) => is(clock), 3));
    await app.page.evaluate('v.pause()');
    await clocks((c) => !c.runs);
    assert.equal(await app.page.evaluate(OPEN), true, 'the picture stands');
    await app.page.evaluate('v.currentTime = 11');
    await clocks((c) => !c.runs && c.time === 11);
    assert.equal(await app.page.evaluate(OPEN), true, 'the player was not told to go away'); // the app says `hidden` while it jumps
    await app.page.evaluate('v.playbackRate = 2; v.play()');
    await clocks((c) => c.runs && c.rate === 2);
    // To the end, without a loop
    await app.page.evaluate('v.loop = false; v.currentTime = 19');
    const { clock } = await clocks((c) => !c.runs && c.time > 19.9);
    assert.ok(clock.time < 20.1);
    assert.equal(await app.page.evaluate('v.ended'), true);
    await app.page.evaluate('v.play()');
    await clocks((c) => c.runs && c.time < 5);
    assert.ok(!app.films.some(([what]) => what === 'open'), 'it is still the same film');
    return app;
  },
  // The browser's own controls and the words of a track stay over the film
  async film_controls(chrome) {
    const app = await App.open(chrome, `${here}/film_controls`, { film: true });
    const open = await app.next('open');
    await app.page.evaluate("v.pause(); const t = v.addTextTrack('subtitles'); t.mode = 'showing'; t.addCue(new VTTCue(0, 20, '\\u2588'.repeat(12)))");
    await wait(300);
    await app.shows(open);
    // Along the lower edge of the video: the controls; above them the words
    const row = (y) => Array.from({ length: 60 }, (_, i) => [30 + 10 * i, y]);
    const lower = await app.colors([...Array(14).keys()].flatMap((i) => row(404 - 6 * i)));
    assert.ok(lower.filter((c) => c !== '0,255,0').length > 100, 'the controls are seen');
    assert.deepEqual(await app.colors([[100, 100]]), ['0,255,0']);
    return app;
  },
  // Only the film and what lies over it are seen on full screen, in a box of the page and as a <video>
  async film_full(chrome) {
    for (const what of ['a', 'v']) {
      const app = await App.open(chrome, `${here}/film`, { film: true });
      await app.page.send('Page.bringToFront');
      const open = await app.next('open');
      await app.shows(open);
      await app.page.evaluate(
        `document.body.insertAdjacentHTML('beforeend', '<div style="position:fixed;inset:0;background:red;z-index:-1">x</div>'); document.getElementById('${what}').requestFullscreen()`,
      );
      const { place } = await app.next('place', ({ place }) => what === 'a' || place.width > 700);
      if (what === 'v') assert.equal(await app.page.evaluate(OPEN), false, 'it has moved');
      await app.shows({ n: open.n, place });
      const { left, top, width, height } = place;
      const inside = [0.03, 0.2, 0.8, 0.97].flatMap((x) => [0.1, 0.3, 0.8].map((y) => [Math.round(left + x * width), Math.round(top + y * height)]));
      assert.deepEqual([...new Set(await app.colors(inside))], ['0,255,0'], what);
      if (what === 'a') assert.deepEqual(await app.colors([[Math.round(left + 300), Math.round(top + 185)]]), ['255,255,0'], 'over it');
      app.films.length = 0;
      await app.page.evaluate('document.exitFullscreen()');
      const back = await app.next('place');
      await app.shows({ n: open.n, place: back.place });
      assert.deepEqual(
        await app.colors([
          [100, 100],
          [690, 450],
        ]),
        ['0,255,0', '255,0,255'],
      );
      assert.equal(await app.page.evaluate('document.adoptedStyleSheets.length'), 0);
      await app.close();
    }
    return { close() {} };
  },
  // The one that plays and is the largest has the player; another one gets it when it takes over
  async film_timers(chrome) {
    const app = await App.open(chrome, `${here}/film_timers`, { film: true });
    await app.next('open');
    return app;
  },
  async film_behind(chrome) {
    const app = await App.open(chrome, `${here}/film_behind`, { film: true });
    const open = await app.next('open');
    assert.equal(open.place.height, 480); // the player of the app fits the picture into the element itself
    await app.shows(open);
    // In the picture nothing of the page; around it, also within the element, all as the page has it
    const HERE = [
      [22, 270],
      [40, 82],
      [600, 458],
      [30, 40],
      [320, 40],
      [320, 490],
    ];
    assert.deepEqual(await app.colors(HERE), ['0,255,0', '0,255,0', '0,255,0', '0,255,255', '255,0,255', '255,0,255']);
    return app;
  },
  async film_two(chrome) {
    const app = await App.open(chrome, `${here}/film_two`, { film: true });
    const first = await app.next('open');
    assert.match(first.address, /film\.mp4/);
    await app.shows(first);
    await app.page.evaluate('w.play()');
    await wait(1500);
    assert.equal(app.films.filter(([what]) => what === 'open').length, 1, 'a small one beside it changes nothing');
    app.films.length = 0;
    await app.page.evaluate("v.pause(); v.style.height = '40px'; w.style.cssText = 'width:640px;height:384px'");
    const second = await app.next('open');
    assert.match(second.address, /short0\.mp4/);
    assert.deepEqual(
      app.films.filter(([what]) => /open|close/.test(what)).map(([what, { n }]) => [what, n]),
      [
        ['close', first.n],
        ['open', second.n],
      ],
    );
    assert.equal(await app.page.evaluate('v.style.objectPosition'), '');
    assert.equal(app.lit, false);
    return app;
  },
  // Another tab or app: the film waits, the player goes, and comes back when somebody plays the video again
  async film_rest(chrome) {
    const app = await App.open(chrome, `${here}/film`, { film: true });
    const open = await app.next('open');
    await app.shows(open);
    app.films.length = 0;
    app.say('rest');
    await app.next('close');
    assert.equal(await app.page.evaluate('v.paused'), true);
    assert.equal(await app.page.evaluate(OPEN), false);
    await wait(1200);
    assert.ok(!app.films.some(([what]) => what === 'open'));
    await app.page.evaluate('v.play()');
    assert.notEqual((await app.next('open')).n, open.n);
    assert.ok(!app.asked.includes('engine'));
    app.say('stop');
    await app.next('close', ({ n }) => n !== open.n);
    return app;
  },
  // What the player cannot show gets its frames in the page, at once; what needs none does not
  async film_refused(chrome) {
    const turned = await App.open(chrome, `${here}/film_turned`, { film: true });
    await until(() => turned.asked.includes('engine'), 'the way in the page', 10);
    assert.equal(turned.films.length, 0);
    await turned.close();
    const app = await App.open(chrome, `${here}/film`, { film: true });
    const open = await app.next('open');
    await app.shows(open);
    app.say('film', { n: open.n, state: 'failed', why: 'enough' });
    await wait(1000);
    assert.equal(await app.page.evaluate(OPEN), false);
    assert.ok(!app.asked.includes('engine'));
    assert.equal(app.films.filter(([what]) => what === 'open').length, 1);
    return app;
  },
  async film_monitor(chrome) {
    const app = await App.open(chrome, `${here}/film`, { film: true });
    const open = await app.next('open');
    await app.shows(open);
    const filter = { state: 'working', 'source-fps': '24.000', fps: '60.000', level: '720/3', 'frame-mean-ms': '4.20', 'left-out': '0' };
    const say = () => app.say('film', { n: open.n, state: 'measured', filter });
    const box = "document.querySelector('rife-frames')?.matches(':popover-open') ? document.querySelector('rife-frames').getBoundingClientRect().left : null";
    say();
    await wait(300);
    assert.equal(await app.page.evaluate(box), null, 'only where it is wanted');
    app.kept = { monitor: true };
    say();
    await until(async () => (await app.page.evaluate(box)) === 20, 'the monitor', 5);
    assert.notDeepEqual(await app.colors([[60, 60]]), ['0,255,0']);
    // On a small one, of which the upper edge is out of sight, it leaves the lower edge to the time bar of the page
    app.films.length = 0;
    await app.page.evaluate("document.getElementById('b').style.top = '-40px'; v.style.cssText = 'width: 302px; height: 170px'");
    await app.shows({ n: open.n, place: (await app.next('place', ({ place }) => place.height === 170)).place });
    say();
    await wait(300);
    const [upper, ...lower] = await app.colors([[60, 30], ...[110, 130, 150].map((y) => [200, y])]);
    assert.notEqual(upper, '0,255,0');
    assert.deepEqual(lower, Array(3).fill('0,255,0'));
    await app.page.evaluate('v.src = "/short0.mp4"');
    await until(async () => (await app.page.evaluate(box)) === null, 'gone with the film', 5);
    return app;
  },
  // What a site wears, against the rules of the page and also after this has set a list of its own
  async site(chrome) {
    const sites = join(work, 'sites');
    mkdirSync(join(sites, 'test'), { recursive: true });
    writeFileSync(join(sites, 'sites.json'), JSON.stringify([{ name: 'Test', address: here, folder: 'test', hosts: ['localhost'] }]));
    writeFileSync(join(sites, 'test/style.css'), 'video { outline: 3px solid red !important }');
    writeFileSync(join(sites, 'test/script.js'), "addEventListener('load', () => (document.title = 'worn'));");
    execFileSync('node', [join(import.meta.dirname, '../webview/build.mjs'), join(work, 'built'), sites]);
    const app = await App.open(chrome, `${here}/strict`, { more: [readFileSync(join(work, 'built/site_test.js'), 'utf8')] });
    await until(() => app.page.evaluate("document.title === 'worn'"), 'the script', 10);
    assert.equal(await app.page.evaluate("getComputedStyle(document.querySelector('video')).outlineWidth"), '3px');
    return app;
  },
};

const chrome = await start([
  '--ignore-certificate-errors',
  '--disable-features=IsolateOrigins,site-per-process',
  '--disable-site-isolation-trials',
  '--autoplay-policy=no-user-gesture-required',
]);
let failed = 0;
try {
  for (const name of names.length ? names : Object.keys(all)) {
    try {
      await (await all[name](chrome)).close();
      console.log(`ok ${name}`);
    } catch (e) {
      ++failed;
      console.log(`FAILED ${name}: ${e.stack}`);
    }
  }
} finally {
  await chrome.stop();
  servers.forEach((server) => (server.closeAllConnections(), server.close()));
  rmSync(work, { recursive: true });
}
process.exitCode = failed ? 1 : 0;
