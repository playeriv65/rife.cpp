// A click on the button turns the new frames of a page on, the next one off. The extension sees a page only after such a click (activeTab)
chrome.action.onClicked.addListener(async (tab) => {
  const show = (text, title) => {
    void chrome.action.setBadgeText({ tabId: tab.id, text });
    void chrome.action.setTitle({ tabId: tab.id, title });
  };
  try {
    const results = await chrome.scripting.executeScript({
      target: { tabId: tab.id, allFrames: true }, // players often sit in a frame of their own; those of other sites are left out by the browser
      func: (url) => import(url).then((content) => content.toggle()).catch((e) => ({ problem: e.message })),
      args: [chrome.runtime.getURL('content.js')],
    });
    const states = results.map((r) => r.result).filter(Boolean);
    const state = states.find((s) => s.on) ?? states.find((s) => s.problem) ?? states[0] ?? { problem: 'There is no video on this page' };
    show(state.on ? 'on' : state.problem ? '!' : '', state.problem ?? (state.on ? 'New frames are on' : 'More frames for the video on this page'));
  } catch (e) {
    show('!', e.message);
  }
});
