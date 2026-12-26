// A click on the button turns the new frames of a page on, the next one off. The extension sees a page only after such a click (activeTab), and of its frames only those of the
// same site. If the video sits in a frame of another site, the next click asks for that one site: the browser lets an extension ask only at the very beginning of a click
const TITLE = 'More frames for the video on this page';

const show = (tabId, text, title = TITLE) => {
  void chrome.action.setBadgeText({ tabId, text }).catch(() => {}); // the tab may be gone
  void chrome.action.setTitle({ tabId, title }).catch(() => {});
};
const told = (tabId, { on, problem }) => {
  if (problem) show(tabId, '!', problem);
  else show(tabId, { yes: 'on', waiting: '…', no: '' }[on], { yes: 'New frames are on', waiting: 'Waiting for a video on this page', no: TITLE }[on]);
};

// Calls a function of content.js in all frames, or in those named
const asked = new Map(); // by tab: the site that the next click asks for

const call = async (tabId, name, frameIds) => {
  const results = await chrome.scripting.executeScript({
    target: { tabId, ...(frameIds ? { frameIds } : { allFrames: true }) }, // frames that it may not enter are left out by the browser
    func: (url, name) => import(url).then((content) => content[name]()),
    args: [chrome.runtime.getURL('content.js'), name],
  });
  return results.filter((r) => r.result).map((r) => ({ frame: r.frameId, ...r.result }));
};
const largest = (all) => all.reduce((x, y) => (y.area > (x?.area ?? 0) ? y : x), undefined);

async function off(id) {
  const late = Math.max(...(await call(id, 'stop')).map((f) => f.late));
  show(id, '', late > 0.08 ? 'New frames are off. The sound may stay late until the page is loaded again' : TITLE);
}

async function clicked({ id }) {
  const site = asked.get(id);
  asked.delete(id);
  if (site) await chrome.permissions.request({ origins: [site] });
  const there = await call(id, 'look');
  if (there.some((f) => f.on)) return off(id);
  const closed = [];
  for (const f of there.flatMap((f) => f.frames)) if (!(await chrome.permissions.contains({ origins: [f.site] }))) closed.push(f);
  const video = largest(there);
  const frame = largest(closed);
  if (frame && frame.area > (video?.area ?? 0) && frame.site !== site) {
    asked.set(id, frame.site);
    return show(id, '?', `The video belongs to ${new URL(frame.site).host}. Click again to let the extension into it`);
  }
  if (video) show(id, '…', 'Getting ready');
  await call(id, 'start', video && [video.frame]); // without one all frames wait for theirs
}

chrome.action.onClicked.addListener((tab) => clicked(tab).catch((e) => show(tab.id, '!', e.message)));
chrome.runtime.onInstalled.addListener(({ reason }) => void (reason === 'install' && chrome.runtime.openOptionsPage()));
chrome.runtime.onMessage.addListener(({ ask, ...state }, { tab }) => {
  if (ask === 'open') void chrome.runtime.openOptionsPage();
  else if (ask === 'off') void off(tab.id);
  else if (tab) told(tab.id, state);
});
