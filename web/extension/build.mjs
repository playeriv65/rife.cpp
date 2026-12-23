// Puts the extension together: node extension/build.mjs FOLDER MODEL.gguf, after `npm run build`. The folder can then be loaded in chrome://extensions
import { cpSync, mkdirSync, readdirSync } from 'node:fs';
import { join } from 'node:path';

const [to, model] = process.argv.slice(2);
if (!model) throw new Error('usage: node extension/build.mjs FOLDER MODEL.gguf');
const from = import.meta.dirname;
mkdirSync(join(to, 'dist'), { recursive: true });
for (const name of ['manifest.json', 'background.js', 'content.js']) cpSync(join(from, name), join(to, name));
const dist = join(from, '../dist');
for (const name of readdirSync(dist)) cpSync(join(dist, name), join(to, 'dist', name), { recursive: true });
cpSync(model, join(to, 'model.gguf'));
