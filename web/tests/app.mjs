// RIFE Kit in a page of a browser (tools/browser.mjs), used with mouse, keys and files
import { mkdirSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';

const sleep = (ms) => new Promise((done) => setTimeout(done, ms));

// Takes the report instead of the server that the page was built with
export const receiver = `(() => {
  const { fetch } = window;
  window.fetch = async (to, init) => {
    if (init?.method !== 'POST') return fetch(to, init);
    window.address = to;
    window.report = await new Response(new Blob([init.body]).stream().pipeThrough(new DecompressionStream('gzip'))).json();
    return new Response('{"number": "K7Q2MX"}');
  };
})()`;

export class App {
  // log: what the page has written so far. shots: a folder for pictures. declines: the button that says no when a build with an address for reports asks
  // for one, whenever that is
  constructor(page, { log = [], shots, declines } = {}) {
    Object.assign(this, { page, log, shots, declines });
    const receive = page.receive.bind(page);
    page.receive = (message) => {
      if (message.method === 'Page.fileChooserOpened') this.chooser?.(message.params);
      return receive(message);
    };
  }

  // Until the app has drawn itself. Flutter names what it draws once this is clicked, as a screen reader does
  async ready() {
    await this.until(`document.querySelector('flt-semantics-placeholder')`, 'the first frame');
    await this.page.evaluate(`document.querySelector('flt-semantics-placeholder').click()`);
  }

  async until(expression, what, seconds = 60) {
    for (let i = 0; i < 4 * seconds; ++i) {
      const value = await this.page.evaluate(`(() => { const v = ${expression}; return v instanceof Object ? true : v; })()`).catch(() => false);
      if (value) return value;
      if (this.declines && (await this.page.evaluate(this.place(this.declines)).catch(() => ''))) await this.click(this.declines);
      await sleep(250);
    }
    await this.shot('failed');
    throw new Error(`${what} did not come\n${this.log.slice(-12).join('\n')}`);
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
  sees(name, seconds, place = this.place(name)) {
    return this.until(place, `"${name}"`, seconds);
  }
  async mouse(type, x, y, more = {}) {
    await this.page.send('Input.dispatchMouseEvent', { type, x, y, ...more });
  }
  async click(name, seconds, place) {
    const [x, y] = JSON.parse(await this.sees(name, seconds, place));
    await this.mouse('mouseMoved', x, y);
    await this.mouse('mousePressed', x, y, { button: 'left', clickCount: 1 });
    await this.mouse('mouseReleased', x, y, { button: 'left', clickCount: 1 });
    await sleep(300);
  }
  // To a page of RIFE Kit. The settings have choices with the same names: the bar at the side says "Tab 1 of 4" after the name, and the one below comes last
  go(name) {
    return this.click(name, 60, `${this.place(`${name}\n`)} || ${this.place(name)}`);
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
    if (!this.shots) return;
    await sleep(700);
    const { data } = await this.page.send('Page.captureScreenshot', { format: 'png' });
    mkdirSync(this.shots, { recursive: true });
    writeFileSync(join(this.shots, `${name}.png`), Buffer.from(data, 'base64'));
  }
}
