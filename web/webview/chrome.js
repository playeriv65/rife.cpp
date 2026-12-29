// What content.js and settings.js of the extension use of a browser's `chrome`, with RIFE Kit for Android behind it. build.mjs puts it in the place of that name
import { app } from './app.js';

const changes = [];
app.told.changed = (all) => changes.forEach((told) => told(all));

export const chrome = {
  storage: {
    local: {
      get: async (name) => ({ [name]: await app.ask('get', name) }),
      set: (all) => app.ask('set', all),
      onChanged: { addListener: (told) => void changes.push(told) },
    },
  },
  runtime: {
    getManifest: () => ({ version: VERSION }),
    sendMessage: ({ ask, value }) => app.ask(ask, value),
    onMessage: { addListener() {} }, // start.js calls the functions of content.js itself
  },
};
