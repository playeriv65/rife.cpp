// For a report from the home page: what was written down about videos (src/record.ts), in the pages that are open and in those that are gone. The browser forgets the latter when it is closed
import { send } from './tab.js';

const NAME = 'records';
const PAGES = 5; // that are gone
const LETTERS = 100_000;
const gone = async () => (await chrome.storage.session.get(NAME))[NAME] ?? [];
let last = Promise.resolve();

export const keep = (text) =>
  (last = last.then(async () => chrome.storage.session.set({ [NAME]: [text.slice(-LETTERS / PAGES), ...(await gone())].slice(0, PAGES) })).catch(console.warn));

// The page that is looked at first. Frames without a video that was begun do not answer
export async function records() {
  const tabs = await chrome.tabs.query({});
  tabs.sort((a, b) => b.active - a.active || b.lastAccessed - a.lastAccessed);
  const open = await Promise.all(tabs.map(({ id }) => send(id, 'record')));
  return [...open.filter(Boolean), ...(await gone())].join('\n').slice(0, LETTERS);
}
