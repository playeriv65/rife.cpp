// In the place of ../extension/files.js: the app sends the files, because the rules of a page (CSP) also hold for a fetch of ours. Compiling is up to these rules too
import { app } from './app.js';

export const files = {
  model: () => app.ask('file', 'model'),
  plan: async () => WebAssembly.compile(await app.ask('file', 'plan')),
  worker: () => app.ask('text', 'worker'),
};
