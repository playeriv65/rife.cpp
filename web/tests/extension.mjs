// The extension in a browser of its own, on pages like those of others: node tests/extension.mjs MODEL.gguf VIDEO.webm. Prints what a click on its button did on each.
import { copyFileSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { free, Page, start } from '../tools/browser.mjs';
import { serve } from '../tools/serve.mjs';

const [model, video] = process.argv.slice(2);
const folder = mkdtempSync(join(tmpdir(), 'rife-extension-'));
execFileSync(process.execPath, [join(import.meta.dirname, '../extension/build.mjs'), folder, model]);
// No test can click on the button, which is what lets the extension into a page
const manifest = JSON.parse(readFileSync(join(folder, 'manifest.json')));
writeFileSync(join(folder, 'manifest.json'), JSON.stringify({ ...manifest, host_permissions: ['<all_urls>'] }));

const pages = mkdtempSync(join(tmpdir(), 'rife-pages-'));
copyFileSync(video, join(pages, 'video.webm'));
const [here, elsewhere] = [free(), free()];
const player = (source) =>
  `<!doctype html><title>page</title><div style="position:relative;margin:40px"><video muted loop autoplay style="width:320px" src="${source}"></video></div>`;
const cases = {
  own: player('video.webm'),
  // The strictest rules that a site can give its own scripts
  strict: player('video.webm').replace(
    '<title>',
    `<meta http-equiv="Content-Security-Policy" content="default-src 'none'; media-src 'self'; style-src 'unsafe-inline'"><title>`,
  ),
  component: `<!doctype html><title>page</title><div id="a"></div><script>a.attachShadow({mode:'open'}).innerHTML=${JSON.stringify(player('video.webm').slice(30))}</script>`,
  elsewhere: player(`http://localhost:${elsewhere}/data/video.webm`), // another origin that does not allow others to read
  none: '<!doctype html><title>page</title>',
};
for (const [name, html] of Object.entries(cases)) writeFileSync(join(pages, `${name}.html`), html);
const servers = await Promise.all([here, elsewhere].map((port) => serve(port, pages)));
const flags = [`--load-extension=${folder}`, `--disable-extensions-except=${folder}`, '--disable-features=DisableLoadExtensionCommandLineSwitch'];
// Chrome makes the name of an unpacked extension from where it lies
const id = createHash('sha256')
  .update(folder)
  .digest('hex')
  .slice(0, 32)
  .replace(/./g, (d) => 'abcdefghijklmnop'[parseInt(d, 16)]);
const chrome = await start(flags);
const results = {};
try {
  const worker = await Page.find(chrome.port, (t) => t.type === 'service_worker' && t.url.startsWith(`chrome-extension://${id}/`), { log: console.error });
  for (const name of Object.keys(cases)) {
    const url = `http://localhost:${here}/data/${name}.html`;
    const page = await Page.open(chrome.port, url, { log: console.error });
    const find = `(document.querySelector('#a')?.shadowRoot ?? document)`;
    if (name !== 'none')
      await page.evaluate(`new Promise((done) => { const v = ${find}.querySelector('video'); v.readyState > 1 ? done() : (v.onloadeddata = () => done()); })`);
    const click = () =>
      worker.evaluate(`(async () => {
        const [tab] = await chrome.tabs.query({ url: ${JSON.stringify(url)} });
        await chrome.action.setBadgeText({ tabId: tab.id, text: '?' });
        chrome.action.onClicked.dispatch(tab);
        for (let i = 0; i < 600; ++i) {
          const text = await chrome.action.getBadgeText({ tabId: tab.id });
          if (text !== '?') return { badge: text, title: await chrome.action.getTitle({ tabId: tab.id }) };
          await new Promise((done) => setTimeout(done, 200));
        }
        return { badge: 'nothing in two minutes' };
      })()`);
    results[name] = await click();
    if (results[name].badge !== 'on') continue;
    results[name].covered = await page.evaluate(`(() => {
      const [v, c] = ['video', 'canvas'].map((n) => ${find}.querySelector(n).getBoundingClientRect());
      return ['x', 'y', 'width', 'height'].every((k) => Math.abs(v[k] - c[k]) < 1);
    })()`);
    results[name].again = await click();
    results[name].left = await page.evaluate(`${find}.querySelectorAll('canvas').length`);
    await page.close();
  }
} finally {
  await chrome.stop();
  for (const s of servers) (s.closeAllConnections(), s.close());
  for (const f of [folder, pages]) rmSync(f, { recursive: true, force: true });
}
console.log(JSON.stringify(results, null, 1));
