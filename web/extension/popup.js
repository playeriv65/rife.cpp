// The popup of the toolbar's button: the panel of src/panel.ts. It asks what the page does twice a second; opening it starts nothing, but puts the ball into a page that has a video
import { Panel, sheet } from './engine/panel.js';
import { reports } from './reports.js';
import { kept } from './settings.js';

const [{ id }] = await chrome.tabs.query({ active: true, currentWindow: true });
const ask = (name, value) => chrome.runtime.sendMessage({ ask: name, value, of: id });
const act = async (name, value) => {
  await ask(name, value);
  if (name === 'settings' || name === 'report') close();
  else await refresh();
};
const panel = new Panel(act, true, reports);
let page = {}; // what `look` said last
async function refresh() {
  const [now, settings] = await Promise.all([ask('look'), kept()]);
  panel.draw((page = now ?? page), settings);
}

document.adoptedStyleSheets = [sheet];
panel.draw(page, await kept()); // at once, before the page has answered
document.body.append(panel.element);
document.body.classList.add('ready');
void ask('show');
for (;;) {
  await refresh();
  await new Promise((done) => setTimeout(done, 500));
}
