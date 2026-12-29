// What RIFE Kit for Android puts into the pages of other sites: node webview/build.mjs FOLDER, after `npm run build`. Each script is one file, because a page may forbid every other way to load code
import { copyFileSync, existsSync, mkdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { build } from 'esbuild';

const from = import.meta.dirname;
const [to, sites = join(from, 'sites')] = process.argv.slice(2);
if (!to) throw new Error('usage: node webview/build.mjs FOLDER [SITES]');
const dist = join(from, '../dist');
const [, version] = /^version: (.*)$/m.exec(readFileSync(join(from, '../../app/pubspec.yaml'), 'utf8'));
mkdirSync(to, { recursive: true });

// The extension's own files name the engine as it lies in its package
const places = {
  name: 'places',
  setup(on) {
    on.onResolve({ filter: /^\.\/engine\// }, ({ path }) => ({ path: join(dist, path.slice('./engine/'.length)) }));
    on.onResolve({ filter: /^\.\/files\.js$/ }, () => ({ path: join(from, 'files.js') }));
  },
};
const script = (file, name, more) =>
  build({
    entryPoints: [file],
    outfile: join(to, `${name}.js`),
    bundle: true,
    minifySyntax: true,
    minifyWhitespace: true,
    format: 'iife',
    target: 'chrome146',
    legalComments: 'none',
    define: { VERSION: JSON.stringify(version) },
    external: ['./opponents.js'],
    logOverride: { 'empty-import-meta': 'silent' }, // only for files beside the script, which are not asked for here
    plugins: [places],
    ...more,
  });
await script(join(from, 'start.js'), 'start');
await script(join(from, 'wide.js'), 'wide');
await script(join(from, 'native/tap.js'), 'tap');
await script(join(from, 'native/monitor.js'), 'monitor');
await script(join(from, 'page.js'), 'page', { inject: [join(from, 'chrome.js')] });
await script(join(dist, 'drawing_worker.js'), 'worker');
copyFileSync(join(dist, 'plan.wasm'), join(to, 'plan.wasm'));

// The sites of the first page, and what some of them wear (sites/README.md)
const list = join(sites, 'sites.json');
for (const { folder } of JSON.parse(readFileSync(list, 'utf8'))) {
  if (!folder) continue;
  const own = join(sites, folder);
  const parts = [join(own, 'script.js')].filter(existsSync).map((path) => `import ${JSON.stringify(path)};`);
  await build({
    stdin: { contents: `import ${JSON.stringify(join(from, 'adapt.js'))};${parts.join('')}`, resolveDir: from },
    outfile: join(to, `site_${folder}.js`),
    bundle: true,
    minifySyntax: true,
    minifyWhitespace: true,
    format: 'iife',
    target: 'chrome146',
    alias: { site: own },
    loader: { '.css': 'text' },
  });
}
copyFileSync(list, join(to, 'sites.json'));
