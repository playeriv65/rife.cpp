// The badge, the home page, and the sites on which videos get new frames by themselves
import { measured } from './engine/choice.js';
import { change, kept, onChange } from './settings.js';
import { send, start, stop } from './tab.js';

const all = (sites = {}) => [...new Set(Object.values(sites).flat())];
const allowed = (origins) => chrome.permissions.contains({ origins });
let last = Promise.resolve(); // one after the other
const then = (what) => (last = last.then(what).catch(console.warn));

// The script for the chosen sites is registered as they are kept. The browser keeps it over a restart, not over an update of the extension
async function register() {
  const matches = [];
  for (const site of all((await kept()).sites)) if (await allowed([site])) matches.push(site);
  const [there] = await chrome.scripting.getRegisteredContentScripts({ ids: ['sites'] });
  if (!matches.length) return there && chrome.scripting.unregisterContentScripts({ ids: ['sites'] });
  const script = { id: 'sites', js: ['sites.js'], matches, allFrames: true };
  return there ? chrome.scripting.updateContentScripts([script]) : chrome.scripting.registerContentScripts([script]);
}
onChange(({ sites }, before) => {
  const gone = all(before.sites).filter((site) => !all(sites).includes(site));
  if (JSON.stringify(sites) === JSON.stringify(before.sites)) return;
  void then(register);
  if (gone.length) void then(() => chrome.permissions.remove({ origins: gone }));
});
chrome.permissions.onRemoved.addListener(() =>
  then(async () => {
    const { sites = {} } = await kept();
    const left = [];
    for (const [host, needed] of Object.entries(sites)) if (await allowed(needed)) left.push([host, needed]);
    if (left.length < Object.keys(sites).length) await change({ sites: Object.fromEntries(left) });
  }),
);

// The question of the browser may close the popup that has asked. So what is to be done after a yes is written down before (popup.js), and done here
const answered = () =>
  then(async () => {
    const { asked } = await chrome.storage.session.get('asked');
    if (!asked || !(await allowed(asked.origins))) return;
    await chrome.storage.session.remove('asked');
    const { tab, host, origins } = asked;
    const { sites, ...settings } = await kept();
    if (host) await change({ sites: { ...sites, [host]: origins } });
    else await stop(tab); // a smaller video of the page
    if (!host || measured(settings)) await start(tab);
  });
chrome.permissions.onAdded.addListener(answered);

chrome.runtime.onInstalled.addListener(({ reason }) => {
  if (reason === 'install') void chrome.runtime.openOptionsPage();
  void then(register);
});
chrome.runtime.onStartup.addListener(() => then(register)); // a permission may have gone while the browser was closed
// What new frames in the other tabs take of the GPU: a share of its time. A tab without any never answers
async function busyBeside(tab) {
  const tabs = (await chrome.tabs.query({ active: true })).filter(({ id }) => id !== tab);
  const all = tabs.map(async ({ id }) => ((await chrome.action.getBadgeText({ tabId: id })) && (await send(id, 'busy'))) || 0);
  return (await Promise.all(all)).reduce((x, y) => x + y, 0);
}
chrome.runtime.onMessage.addListener(({ ask, on, of }, { tab }, answer) => {
  if (ask === 'open') void chrome.runtime.openOptionsPage();
  if (ask === 'answered') void answered();
  if (ask === 'start') void then(() => start(of)).then(() => answer());
  if (ask === 'off') void stop(tab.id);
  if (ask === 'quiet') void send(tab.id, 'quiet', undefined, { frameId: 0 }).then((quiet) => answer(!!quiet));
  if (ask === 'busy') void busyBeside(tab.id).then(answer);
  if (on !== undefined) void chrome.action.setBadgeText({ tabId: tab.id, text: on ? 'on' : '' }).catch(() => {}); // the tab may be gone
  return ['quiet', 'start', 'busy'].includes(ask); // the answer comes later
});
