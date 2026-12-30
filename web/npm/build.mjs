// Puts the package for npm together: node npm/build.mjs, after `npm run build`. It writes package/, which `npm pack ./package` packs. Same sources and same kernels as the extension and RIFE Kit
import { execFileSync } from 'node:child_process';
import { copyFileSync, existsSync, mkdirSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';

const from = import.meta.dirname;
const [web, root] = [join(from, '..'), join(from, '../..')];
const to = join(web, 'package');
const dist = join(to, 'dist');
rmSync(to, { recursive: true, force: true });
mkdirSync(join(to, 'src'), { recursive: true });
execFileSync(process.execPath, [join(web, 'node_modules/typescript/bin/tsc'), '-p', from], { stdio: 'inherit' });

for (const name of ['kernels', 'rgb', 'rates', 'opponents']) {
  const numbers = new Map(); // of lines
  const number = (line) => numbers.get(line) ?? (numbers.set(line, numbers.size), numbers.size - 1);
  const { kernels } = await import(`../dist/${name}.js`);
  const all = Object.entries(await kernels()).map(([name, kernel]) => [name, { ...kernel, wgsl: kernel.wgsl.split('\n').map(number) }]);
  writeFileSync(join(dist, `${name}.json`), JSON.stringify({ lines: [...numbers.keys()], kernels: Object.fromEntries(all) }));
  writeFileSync(join(dist, `${name}.js`), readFileSync(join(from, 'kernels.js'), 'utf8').replace('kernels.json', `${name}.json`));
}
for (const file of ['plan.wasm', 'mediabunny.js', 'mediabunny-LICENSE.txt']) copyFileSync(join(web, 'dist', file), join(dist, file));

// Declarations that those of the entries lead to, each with its source, which editors open
const about = JSON.parse(readFileSync(join(from, 'package.json'), 'utf8'));
const needed = new Set(Object.values(about.exports).flatMap(({ types }) => (types ? [/(\w+)\.d\.ts$/.exec(types)[1]] : [])));
const read = (name) => readFileSync(join(dist, name), 'utf8');
for (const name of needed) {
  const own = join(web, `src/${name}.d.ts`); // written by hand, which tsc does not copy
  if (existsSync(own)) copyFileSync(own, join(dist, `${name}.d.ts`));
  for (const [, other] of read(`${name}.d.ts`).matchAll(/(?:from |import\()['"]\.\/(\w+)\.js['"]/g)) needed.add(other);
}
for (const file of readdirSync(dist)) {
  const [, name, map] = /^(\w+)\.d\.ts(\.map)?$/.exec(file) ?? [];
  if (!name) continue;
  if (!needed.has(name)) rmSync(join(dist, file));
  else if (map) {
    writeFileSync(join(dist, file), read(file).replace(`"../../src/${name}.ts"`, `"../src/${name}.ts"`));
    copyFileSync(join(web, `src/${name}.ts`), join(to, `src/${name}.ts`));
  }
}

const header = readFileSync(join(root, 'include/rife.h'), 'utf8');
const version = ['MAJOR', 'MINOR', 'PATCH'].map((part) => new RegExp(`RIFE_VERSION_${part} (\\d+)`).exec(header)[1]).join('.');
writeFileSync(join(to, 'package.json'), `${JSON.stringify({ ...about, version }, null, 2)}\n`);
for (const file of ['LICENSE', 'NOTICE']) copyFileSync(join(root, file), join(to, file));
// Name, address and checksum of the model stand in the catalog alone
const { models } = JSON.parse(readFileSync(join(root, 'models/models.json'), 'utf8'));
const model = models.find(({ tags }) => tags.includes('recommended'));
const values = { ...model, publisher: model.publisher.name };
const readme = readFileSync(join(from, 'README.md'), 'utf8').replace(/MODEL_([A-Z0-9]+)/g, (_, name) => values[name.toLowerCase()]);
if (readme.includes('undefined')) throw new Error('models/models.json lacks something that npm/README.md names');
writeFileSync(join(to, 'README.md'), readme);
