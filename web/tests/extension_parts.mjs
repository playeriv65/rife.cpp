// What the extension shows, used with mouse and keys (tests/extension.mjs)
import { Page } from '../tools/browser.mjs';

const sleep = (ms) => new Promise((done) => setTimeout(done, ms));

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
