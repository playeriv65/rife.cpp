// Drives a Chrome that listens on a debugging port: opens a page, passes on what it writes to the console, returns what an expression in it evaluates to.
import { spawn } from 'node:child_process';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const sleep = (ms) => new Promise((done) => setTimeout(done, ms));

async function endpoint(port, seconds) {
  for (let i = 0; i < seconds * 4; ++i) {
    try {
      return await (await fetch(`http://127.0.0.1:${port}/json/version`)).json();
    } catch {
      await sleep(250);
    }
  }
  throw new Error(`no browser on port ${port}`);
}

export const free = () => 20000 + Math.floor(Math.random() * 20000);

// The browser RIFE_CHROME with a profile of its own and the flags of RIFE_CHROME_FLAGS; without those WebGPU runs on the processor. It has a window if RIFE_CHROME_WINDOW is
// set (then DISPLAY names the screen), else none. `stop(true)` keeps the profile, for another start
export async function start(more = [], profile = mkdtempSync(join(tmpdir(), 'rife-chrome-'))) {
  const port = free();
  const software = '--enable-unsafe-webgpu --enable-unsafe-swiftshader --use-webgpu-adapter=swiftshader --use-gl=angle --use-angle=swiftshader';
  const flags = (process.env.RIFE_CHROME_FLAGS ?? software).split(' ').filter(Boolean);
  const own = [
    ...(process.env.RIFE_CHROME_WINDOW ? ['--window-position=0,0'] : ['--headless=new', '--mute-audio']),
    '--no-sandbox',
    '--no-first-run',
    `--user-data-dir=${profile}`,
    `--remote-debugging-port=${port}`,
    '--remote-debugging-pipe',
  ];
  const chrome = spawn(process.env.RIFE_CHROME ?? 'google-chrome', [...own, ...flags, ...more, 'about:blank'], {
    stdio: [...Array(3).fill(process.env.RIFE_CHROME_LOG ? 'inherit' : 'ignore'), 'pipe', 'pipe'],
  });
  // A second way in, for what the port does not offer: `call(method, params)`
  let last = 0;
  let rest = '';
  const waiting = new Map();
  chrome.stdio[4].on('data', (data) => {
    const all = (rest + data).split('\0');
    rest = all.pop();
    for (const { id, result, error } of all.map((m) => JSON.parse(m))) {
      const [done, failed] = waiting.get(id) ?? [];
      if (error) failed?.(new Error(error.message));
      else done?.(result);
    }
  });
  const call = (method, params = {}) => {
    chrome.stdio[3].write(`${JSON.stringify({ id: ++last, method, params })}\0`);
    return new Promise((...both) => waiting.set(last, both));
  };
  // Nobody else ends it when this program is stopped
  const end = () => (chrome.kill(), process.exit(1));
  for (const signal of ['SIGINT', 'SIGTERM', 'SIGHUP']) process.once(signal, end);
  const stop = async (keep = false) => {
    const gone = new Promise((done) => chrome.once('exit', done));
    chrome.kill();
    await gone;
    if (!keep) rmSync(profile, { recursive: true, force: true, maxRetries: 20, retryDelay: 200 });
  };
  return { port, stop, call, profile };
}

export class Page {
  // A page or worker that is there already; `matches` gets what the browser says of each
  static async find(port, matches, { seconds = 90, log = console.log } = {}) {
    await endpoint(port, seconds);
    for (let i = 0; i < seconds * 4; ++i) {
      const target = (await (await fetch(`http://127.0.0.1:${port}/json/list`)).json()).find(matches);
      if (target) return Page.attach(port, target, log);
      await sleep(250);
    }
    throw new Error('no such page');
  }
  static async attach(port, target, log) {
    const socket = new WebSocket(`ws://127.0.0.1:${port}/devtools/page/${target.id}`);
    await new Promise((done, failed) => ((socket.onopen = done), (socket.onerror = failed)));
    const page = new Page(socket, port, target.id);
    page.log = log;
    await page.send('Runtime.enable');
    return page;
  }

  static async open(port, url, { seconds = 90, log = console.log } = {}) {
    await endpoint(port, seconds);
    const target = await (await fetch(`http://127.0.0.1:${port}/json/new?${encodeURIComponent('about:blank')}`, { method: 'PUT' })).json();
    const page = await Page.attach(port, target, log);
    await page.send('Log.enable');
    await page.send('Page.enable');
    const loaded = new Promise((done) => (page.loaded = done));
    await page.send('Page.navigate', { url });
    await loaded;
    return page;
  }

  constructor(socket, port, id) {
    Object.assign(this, { socket, port, id, next: 1, waiting: new Map() });
    socket.onmessage = ({ data }) => this.receive(JSON.parse(data));
    socket.onclose = () => this.waiting.forEach(([, failed]) => failed(new Error('the browser has closed the page')));
  }

  receive({ id, method, params, result, error }) {
    if (id) {
      const [done, failed] = this.waiting.get(id);
      this.waiting.delete(id);
      return error ? failed(new Error(error.message)) : done(result);
    }
    if (method === 'Page.loadEventFired') this.loaded();
    if (method === 'Runtime.consoleAPICalled') this.log(...params.args.map((a) => a.value ?? a.description));
    if (method === 'Log.entryAdded') this.log(`[${params.entry.level}] ${params.entry.text}`);
    if (method === 'Runtime.exceptionThrown') this.log(params.exceptionDetails.exception?.description ?? params.exceptionDetails.text);
    if (method === 'Inspector.targetCrashed') this.socket.close();
  }

  send(method, params = {}) {
    const id = this.next++;
    this.socket.send(JSON.stringify({ id, method, params }));
    return new Promise((...both) => this.waiting.set(id, both));
  }

  async evaluate(expression) {
    const { result, exceptionDetails: e } = await this.send('Runtime.evaluate', { expression, awaitPromise: true, returnByValue: true, userGesture: true });
    if (e) throw new Error(e.exception?.description ?? e.text);
    return result.value;
  }

  async close() {
    await fetch(`http://127.0.0.1:${this.port}/json/close/${this.id}`).catch(() => {});
    this.socket.close();
  }
}
