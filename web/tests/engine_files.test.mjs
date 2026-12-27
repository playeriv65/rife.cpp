import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';

const read = (name) => readFileSync(new URL(`../${name}`, import.meta.url), 'utf8');

test('the page of RIFE Kit gets every file of the engine that the others load', () => {
  const names = /dist\/\{(causes[^}]*)\}\.js/.exec(read('../app/tool/build_web.sh'))[1].split(',');
  for (const name of names.filter((name) => name !== 'mediabunny'))
    for (const [, needed] of read(`dist/${name}.js`).matchAll(/(?:from|import\()\s*['"]\.\/(\w+)\.js/g))
      assert(names.includes(needed), `${name}.js loads ${needed}.js`);
});
