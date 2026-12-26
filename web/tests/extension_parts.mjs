// What the extension shows, used with mouse and keys (tests/extension.mjs)
import { writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { Page } from '../tools/browser.mjs';

const sleep = (ms) => new Promise((done) => setTimeout(done, ms));

// The bar over the video, used with mouse and keys
const root = `(document.querySelector('rife-bar') ?? document.fullscreenElement?.shadowRoot?.querySelector('rife-bar'))?.shadowRoot`;
export class Bar {
  constructor(page, name) {
    Object.assign(this, { page, name });
  }
  panel = () => this.page.evaluate(`${root}.querySelector('.panel').textContent`);
  pressed = `${root}.querySelector('.panel [aria-pressed=true]')?.textContent ?? ''`;
  halves = `[...${root}.querySelectorAll('.half:not([hidden])')].map((e) => e.textContent)`;
  note = `${root}?.querySelector('.note:not([hidden])')?.textContent ?? ''`;
  async until(expression, wanted, seconds) {
    let now;
    for (let i = 0; i <= 20 * seconds; ++i, await sleep(50)) {
      const found = await this.page.evaluate(expression);
      if (wanted(found)) return;
      now = found || now;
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
      what[0] === '.'
        ? `${root}.querySelector('${what}')`
        : `[...${root}.querySelectorAll('.panel button, .note button')].find((e) => e.textContent.startsWith('${what}'))`;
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
            if ((e.matches('button, a, input, [role=button], [role=slider], [role=menuitem]') || (e.localName !== 'rife-bar' && e.offsetHeight < 60 && getComputedStyle(e).cursor === 'pointer')) && e.checkVisibility({ opacityProperty: true })) found.add(e.outerHTML.slice(0, 80));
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

// The popup of the toolbar's button, which the browser opens as for a click on it
export class Popup {
  constructor(chrome, ids, targetId) {
    Object.assign(this, { chrome, ids, targetId });
  }
  async open(which = 0) {
    await this.close();
    const { chrome, ids, targetId } = this;
    const started = performance.now();
    await chrome.call('Extensions.triggerAction', { id: ids[which], targetId });
    this.page = await Page.find(chrome.port, (t) => t.url === `chrome-extension://${ids[which]}/popup.html`, { seconds: 5, log: () => {} });
    await this.page.evaluate(`void (globalThis.$ = (s) => document.querySelector(s))`);
    await this.until(`document.body.classList.contains('ready')`, (now) => now, 3);
    this.opened = performance.now() - started;
  }
  async close() {
    if (!this.page) return;
    void this.page.evaluate('close()').catch(() => {});
    await sleep(200);
    this.page.socket.close();
    this.page = undefined;
  }
  async until(expression, wanted, seconds) {
    let now;
    for (let i = 0; i <= 20 * seconds; ++i, await sleep(50)) if (wanted((now = await this.page.evaluate(expression)))) return;
    throw new Error(`the popup: ${JSON.stringify(now)} after ${seconds} s`);
  }
  text = (what) => this.page.evaluate(`$('${what}').textContent`);
  shows = (what) => this.page.evaluate(`$('${what}').checkVisibility()`);
  says = (text, seconds) => this.until(`$('#line').textContent`, (now) => text.test(now), seconds);
  async press(what) {
    const [x, y] = await this.page.evaluate(`(() => { const r = $('${what}').getBoundingClientRect(); return [r.x + r.width / 2, r.y + r.height / 2]; })()`);
    for (const type of ['mouseMoved', 'mousePressed', 'mouseReleased'])
      await this.page.send('Input.dispatchMouseEvent', { type, x, y, ...(type !== 'mouseMoved' && { button: 'left', clickCount: 1 }) });
    await sleep(100);
  }
}
