// What the panel asks for, in the popup and at the ball (src/panel.ts); the icon of the button; the home page; and the scripts for the sites on which videos get new frames by themselves, or on which the ball shows
import { measured } from './engine/choice.js';
import { keep, records } from './records.js';
import { change, kept, onChange } from './settings.js';
import { look, show, start, stop, send, toTop } from './tab.js';

const ON = 'RIFE: on'; // the title of the button
const [EVERYWHERE] = chrome.runtime.getManifest().optional_host_permissions ?? [];
const all = (sites = {}) => [...new Set(Object.values(sites).flat())];
const allowed = (origins) => chrome.permissions.contains({ origins });
let last = Promise.resolve(); // one after the other
const then = (what) => (last = last.then(what).catch(console.warn));

// The browser keeps registered scripts over a restart, not over an update of the extension
async function register() {
  const { sites, ball, everywhere } = await kept();
  const matches = [];
  for (const site of all(sites)) if (await allowed([site])) matches.push(site);
  const put = async (id, matches) => {
    const [there] = await chrome.scripting.getRegisteredContentScripts({ ids: [id] });
    if (!matches.length) return there && chrome.scripting.unregisterContentScripts({ ids: [id] });
    const script = { id, js: [`${id}.js`], matches, allFrames: true };
    return there ? chrome.scripting.updateContentScripts([script]) : chrome.scripting.registerContentScripts([script]);
  };
  await put('sites', matches);
  await put('everywhere', everywhere && ball !== false && (await allowed([EVERYWHERE])) ? [EVERYWHERE] : []);
}
onChange((now, before) => {
  const of = ({ sites, ball, everywhere }) => JSON.stringify([sites, ball, everywhere]);
  if (of(now) === of(before)) return;
  const gone = all(before.sites).filter((site) => !all(now.sites).includes(site));
  void then(register);
  if (gone.length) void then(() => chrome.permissions.remove({ origins: gone }));
});
chrome.permissions.onRemoved.addListener(() =>
  then(async () => {
    const { sites = {}, everywhere } = await kept();
    const left = [];
    for (const [host, needed] of Object.entries(sites)) if (await allowed(needed)) left.push([host, needed]);
    if (left.length < Object.keys(sites).length) await change({ sites: Object.fromEntries(left) });
    if (everywhere && !(await allowed([EVERYWHERE]))) await change({ everywhere: false });
  }),
);

// The browser asks the user only if `request` is called at the very beginning of a click, which counts here too when its message arrives. The question may close the popup
const request = (origins) => chrome.permissions.request({ origins });
const acts = {
  look,
  start: (tab) => then(() => start(tab)),
  stop,
  level: (_, level) => change({ level }),
  settings: () => chrome.runtime.openOptionsPage(),
  report: () => chrome.tabs.create({ url: `${chrome.runtime.getManifest().options_ui.page}?report` }), // the home page, with the sheet open
  records,
  keep: (_, text) => keep(text),
  async allow(tab, origins) {
    if (!(await request(origins))) return;
    await stop(tab); // a smaller video of the page
    await then(() => start(tab));
  },
  // Without `origins` the site is taken back
  async site(tab, { host, origins }) {
    if (origins && !(await request(origins))) return;
    const { sites = {}, ...settings } = await kept();
    const { [host]: _, ...others } = sites;
    await change({ sites: origins ? { ...sites, [host]: origins } : others });
    if (origins && measured(settings)) await then(() => start(tab));
  },
  show: (tab) => show(tab),
  place: (_, ballAt) => change({ ballAt }),
  async ball(tab, on) {
    await change({ ball: on });
    if (on && tab) await show(tab, true);
  },
  async everywhere(_, on) {
    if (on) {
      if (!(await request([EVERYWHERE]))) return;
      await change({ everywhere: true, ball: true });
      for (const { id } of await chrome.tabs.query({ url: EVERYWHERE })) await show(id).catch(() => {}); // the pages that are open
      return;
    }
    const origins = all((await kept()).sites);
    await change({ everywhere: false });
    await chrome.permissions.remove({ origins: [EVERYWHERE] });
    if (origins.length) await request(origins); // the browser asked for these before, so it does not ask again
  },
  busy: (tab) => busyBeside(tab),
  quiet: (tab) => toTop(tab, 'quiet').then((quiet) => !!quiet),
  // The button has its colours while there are new frames, and is grey on all other tabs. The browser forgets both with the page
  async button(tab, on) {
    const path = Object.fromEntries([16, 32, 48, 128].map((size) => [size, `icons/${size}${on ? '' : '_off'}.png`]));
    const set = [chrome.action.setIcon({ tabId: tab, path }), chrome.action.setTitle({ tabId: tab, title: on ? ON : 'RIFE: off' })];
    await Promise.all(set).catch(() => {}); // the tab may be gone
  },
};
chrome.runtime.onMessage.addListener(({ ask, value, of }, { tab }, answer) => {
  void Promise.resolve(acts[ask]?.(of ?? tab?.id, value))
    .catch(console.warn)
    .then(answer);
  return true; // the answer comes later
});

chrome.runtime.onInstalled.addListener(({ reason }) => {
  if (reason === 'install') void chrome.runtime.openOptionsPage();
  void then(register);
});
chrome.runtime.onStartup.addListener(() => then(register)); // a permission may have gone while the browser was closed
// What new frames in the other tabs take of the GPU: a share of its time. A tab without any never answers
async function busyBeside(tab) {
  const tabs = (await chrome.tabs.query({ active: true })).filter(({ id }) => id !== tab);
  const all = tabs.map(async ({ id }) => ((await chrome.action.getTitle({ tabId: id })) === ON && (await send(id, 'busy'))) || 0);
  return (await Promise.all(all)).reduce((x, y) => x + y, 0);
}
