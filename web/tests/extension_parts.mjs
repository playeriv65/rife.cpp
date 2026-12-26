// What the extension shows, used with mouse and keys (tests/extension.mjs)
import { writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { Page } from '../tools/browser.mjs';

const sleep = (ms) => new Promise((done) => setTimeout(done, ms));

// The ball at the side of the window and its panel, used with mouse, finger and keys
const root = `(document.querySelector('rife-ball') ?? document.fullscreenElement?.shadowRoot?.querySelector('rife-ball'))?.shadowRoot`;
export class Ball {
  constructor(page, name) {
    Object.assign(this, { page, name });
  }
  async until(expression, wanted, seconds) {
    let now;
    for (let i = 0; i <= 20 * seconds; ++i, await sleep(50)) {
      const found = await this.page.evaluate(expression);
      if (wanted(found)) return found;
      now = found || now;
    }
    throw new Error(`the ball: ${JSON.stringify(now)} after ${seconds} s`);
  }
  // Where it stands, once it stands
  async place() {
    const now = () =>
      this.page.evaluate(
        `(() => { const { x, y, width } = ${root}.querySelector('.ball').getBoundingClientRect(); return { x: Math.round(x), y: Math.round(y), width }; })()`,
      );
    let [before, place] = [undefined, undefined];
    for (let i = 0; i < 20 && (i < 3 || JSON.stringify(place) !== JSON.stringify(before)); ++i, await sleep(150)) [before, place] = [place, await now()];
    return place;
  }
  // `out`, `away` (at the side, a third is seen), `gone`, or `none` without an element
  state = (wanted, seconds = 0.5) =>
    this.until(
      `(() => { const b = ${root}?.querySelector('.ball'); return !b ? 'none' : b.matches('.gone') ? 'gone' : b.matches('.away') ? 'away' : 'out'; })()`,
      (now) => [wanted].flat().includes(now),
      seconds,
    );
  shows = (what) => this.page.evaluate(`!!${root}?.querySelector('${what}')?.checkVisibility({ opacityProperty: true })`);
  text = (what) => this.page.evaluate(`${root}?.querySelector('${what}')?.textContent`);
  open = () => this.page.evaluate(`!!${root}?.querySelector('.whole:not([hidden])')`); // it comes softly
  notes = (wanted, seconds) => this.until(`${root}?.querySelector('.note:not([hidden])')?.textContent ?? ''`, (now) => wanted.test(now), seconds);
  says = (wanted, seconds) => this.until(`${root}?.querySelector('.whole:not([hidden]) #line')?.textContent ?? ''`, (now) => wanted.test(now), seconds);
  on = `${root}?.querySelector('#on').ariaChecked`;
  pressed = `${root}?.querySelector('[aria-pressed=true]')?.textContent ?? ''`;
  mouse = (type, x, y, more) => this.page.send('Input.dispatchMouseEvent', { type, x, y, ...more });
  move = (x, y) => this.mouse('mouseMoved', x, y);
  async click(x, y, times = 1, button = 'left') {
    await this.move(x, y);
    for (let clickCount = 1; clickCount <= times; ++clickCount)
      for (const type of ['mousePressed', 'mouseReleased']) await this.mouse(type, x, y, { button, clickCount });
  }
  async middle(what) {
    const at = await this.page.evaluate(
      `(() => { const e = ${root}?.querySelector('${what}'); e?.scrollIntoView({ block: 'nearest' }); const r = e?.getBoundingClientRect(); return r?.width && [r.x + r.width / 2, r.y + r.height / 2]; })()`,
    );
    if (!at) throw new Error(`the ball has no ${what}`);
    return at;
  }
  // Brings the mouse to it first, which lets it out
  async reach() {
    const [x, y] = await this.middle('.main');
    const width = await this.page.evaluate('innerWidth');
    await this.move(Math.min(Math.max(x, 2), width - 2), y); // most of it is outside of the window
    await this.state('out');
    await sleep(300);
    return this.middle('.main');
  }
  async press(what = '.main', times = 1, button = 'left') {
    if (what === '.main' || what === '.close') await this.reach();
    await this.click(...(await this.middle(what)), times, button);
    await sleep(100);
  }
  async drag(x, y, then) {
    const [from, down] = await this.reach();
    await this.mouse('mousePressed', from, down, { button: 'left', clickCount: 1 });
    for (let i = 1; i <= 10; ++i, await sleep(16)) await this.mouse('mouseMoved', from + ((x - from) * i) / 10, down + ((y - down) * i) / 10, { buttons: 1 });
    await then?.();
    await this.mouse('mouseReleased', x, y, { button: 'left', clickCount: 1 });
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
  async touch(ms) {
    const [x, y] = await this.middle('.main');
    await this.page.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: [{ x, y }] });
    await sleep(ms);
    await this.page.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] });
    await sleep(100);
  }
  async shot(what) {
    if (!process.env.RIFE_PICTURES) return;
    const { data } = await this.page.send('Page.captureScreenshot', { format: 'png' });
    writeFileSync(join(process.env.RIFE_PICTURES, `ball_${this.name}_${what}.png`), Buffer.from(data, 'base64'));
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
