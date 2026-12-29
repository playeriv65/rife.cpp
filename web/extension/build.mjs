// Puts the extension together: node extension/build.mjs FOLDER MODEL.gguf, after `npm run build` and ../app/tool/build_page.sh. The folder can then be loaded in chrome://extensions.
// With RIFE_REPORTS_ADDRESS, the one that the page was built with, the popup has a button for a report (docs/release.md).
// Its home page is RIFE Kit as a web page, and the engine and the model are there once, for that page and for those with videos
import { createHash } from 'node:crypto';
import { cpSync, existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';

const [to, model] = process.argv.slice(2);
if (!model) throw new Error('usage: node extension/build.mjs FOLDER MODEL.gguf');
const from = import.meta.dirname;
const root = join(from, '../..');
const page = join(root, 'app/build/page');
if (!existsSync(page)) throw new Error('build the page first: app/tool/build_page.sh');
mkdirSync(join(to, 'files'), { recursive: true });
for (const name of ['manifest.json', 'popup.html', 'popup.js', 'background.js', 'content.js', 'files.js', 'sites.js', 'settings.js', 'tab.js', 'records.js'])
  cpSync(join(from, name), join(to, name));
writeFileSync(join(to, 'reports.js'), `export const reports = ${!!process.env.RIFE_REPORTS_ADDRESS};\n`);
cpSync(join(from, 'icons'), join(to, 'icons'), { recursive: true });
cpSync(join(from, '_locales'), join(to, '_locales'), { recursive: true });
cpSync(join(from, '../dist'), join(to, 'engine'), { recursive: true });

// Of the page what Chrome uses: WebAssembly and the smaller one of Flutter's renderers. Of the letters for names of files those of Chinese, which has nearly all of Japanese too, and of Korean
const CHROME = [
  'index.html',
  'icon.svg',
  'flutter_bootstrap.js',
  'main.dart.mjs',
  'main.dart.wasm',
  'canvaskit/skwasm.js',
  'canvaskit/skwasm.wasm',
  'assets',
  'fonts',
];
const OTHERS = /[\\/]fonts[\\/]notosans(tc|hk|jp|math)$/;
for (const name of CHROME) cpSync(join(page, name), join(to, name), { recursive: true, filter: (path) => !OTHERS.test(path) });
const { homepage_url } = JSON.parse(readFileSync(join(from, 'manifest.json'), 'utf8'));
const html = readFileSync(join(page, 'index.html'), 'utf8').replace(/<link rel="home" href="[^"]*">/, `<link rel="home" href="${homepage_url}">`);
writeFileSync(join(to, 'index.html'), html);

// The catalog of the page has the one model that is there
const sha256 = createHash('sha256').update(readFileSync(model)).digest('hex');
const catalog = JSON.parse(readFileSync(join(root, 'models/models.json'), 'utf8'));
const entry = catalog.models.find((m) => m.sha256 === sha256);
if (!entry) throw new Error(`models/models.json does not know ${model}`);
cpSync(model, join(to, 'files/model.gguf'));
writeFileSync(join(to, 'files/models.json'), JSON.stringify({ ...catalog, models: [{ ...entry, url: 'model.gguf' }] }));
