// What RIFE Kit keeps, for the pages with videos, the popup and the service worker
const NAME = 'rife-kit'; // as JSON (app/lib/start_web.dart)

const read = (text) => JSON.parse(text ?? '{}');
export const kept = async () => read((await chrome.storage.local.get(NAME))[NAME]);
export const change = async (values) => chrome.storage.local.set({ [NAME]: JSON.stringify({ ...(await kept()), ...values }) });
export const onChange = (told) => chrome.storage.local.onChanged.addListener(({ [NAME]: all }) => all && void told(read(all.newValue), read(all.oldValue)));

// `sites` of these settings: by host, on whose pages videos get new frames by themselves, the addresses that this needs: that of the page and that of the frame with the video
export const address = (url) => {
  const { protocol, hostname } = new URL(url);
  return `${protocol}//${hostname}/*`;
};

// What new frames took on this device (Times in src/player.ts), by GPU, browser, size of the video and version of the extension; the newest ones
const TIMES = 'rife-times';
const MOST = 30;
const timed = async () => (await chrome.storage.local.get(TIMES))[TIMES] ?? {};
const key = (of) => `${chrome.runtime.getManifest().version} ${of}`;
export const times = {
  get: async (of) => (await timed())[key(of)],
  async keep(of, value) {
    const all = Object.entries({ ...(await timed()), [key(of)]: value }); // the storage has them by name, not by time
    await chrome.storage.local.set({ [TIMES]: Object.fromEntries(all.sort(([, a], [, b]) => b.at - a.at).slice(0, MOST)) });
  },
};
