// What background.js asks of a tab. Its state is in the page alone (content.js)

// To the frames in which content.js is loaded, also when the browser no longer lets the extension into them. The first answer
export const send = (tab, name, value, options = {}) => chrome.tabs.sendMessage(tab, { name, value }, options).catch(() => undefined);
export const toTop = (tab, name, value) => send(tab, name, value, { frameId: 0 });

// Calls a function of content.js in all frames that the browser lets the extension into, or in one
async function call(tab, name, frame) {
  const results = await chrome.scripting.executeScript({
    target: { tabId: tab, ...(frame === undefined ? { allFrames: true } : { frameIds: [frame] }) },
    func: (url, name) => import(url).then((content) => content[name]()),
    args: [chrome.runtime.getURL('content.js'), name],
  });
  return results.filter((r) => r.result).map((r) => ({ frame: r.frameId, ...r.result }));
}
const largest = (all) => all.reduce((x, y) => (y.area > (x?.area ?? 0) ? y : x), undefined);

// Of the frame with the video that is meant what `look` of content.js says (src/panel.ts, Page). elsewhere: a larger frame belongs to this site, which has to be allowed first. closed: no extension may be here
async function video(tab) {
  const seen = await send(tab, 'look');
  if (seen) return seen;
  const there = await call(tab, 'look').catch(() => []);
  if (!there.length) return { closed: true };
  const closed = [];
  for (const f of there.flatMap((f) => f.frames)) if (!(await chrome.permissions.contains({ origins: [f.address] }))) closed.push(f);
  const video = largest(there);
  const frame = largest(closed);
  return { ...(there.find((f) => f.on) ?? there[0]), ...video, elsewhere: frame?.area > (video?.area ?? 0) ? frame.address : undefined };
}
export async function look(tab) {
  const page = await video(tab);
  return { ...page, top: page.closed ? undefined : await toTop(tab, 'top') };
}

// New frames for the largest video. Without one all frames of the page wait for theirs
export async function start(tab) {
  const { on, area, frame, closed } = await video(tab);
  if (closed || (on && area)) return;
  await call(tab, 'allow');
  await call(tab, 'start', area ? frame : undefined);
}
export const stop = (tab) => send(tab, 'stop');
// The ball, in the page itself. hand: also where it was closed
export const show = async (tab, hand = false) => {
  await call(tab, 'show', 0).catch(() => {});
  if (hand) await toTop(tab, 'show', true);
};
