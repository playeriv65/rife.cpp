// Drives a Chrome that listens on a debugging port: opens a page, passes on what it writes to the console, returns what an expression in it evaluates to.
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

export class Page {
  static async open(port, url, { seconds = 90, log = console.log } = {}) {
    await endpoint(port, seconds);
    const target = await (await fetch(`http://127.0.0.1:${port}/json/new?${encodeURIComponent('about:blank')}`, { method: 'PUT' })).json();
    const socket = new WebSocket(`ws://127.0.0.1:${port}/devtools/page/${target.id}`);
    await new Promise((done, failed) => ((socket.onopen = done), (socket.onerror = failed)));
    const page = new Page(socket, port, target.id);
    page.log = log;
    await page.send('Runtime.enable');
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
