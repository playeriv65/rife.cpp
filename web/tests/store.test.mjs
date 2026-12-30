import assert from 'node:assert/strict';
import { afterEach, test } from 'node:test';
import { has, load, remove } from '../dist/store.js';

afterEach(() => {
  delete globalThis.location;
  delete globalThis.caches;
});

test('a file of the extension is there already and is not kept a second time', async (t) => {
  globalThis.location = new URL('chrome-extension://abc/index.html');
  globalThis.caches = { open: () => assert.fail('the Cache API takes no address of an extension') };
  t.mock.method(globalThis, 'fetch', async (url) => {
    assert.equal(String(url), 'chrome-extension://abc/files/model.gguf');
    return new Response('model');
  });
  const file = { url: 'chrome-extension://abc/files/model.gguf', sha256: '' };
  assert.equal(await has(file), true);
  assert.equal(new TextDecoder().decode(await load(file)), 'model');
});

test('a model that is in the browser stays there when its file gets another address', async (t) => {
  globalThis.location = new URL('https://a.example/kit/');
  const kept = new Map([['https://a.example/files/models-1/old.gguf?abc', 'model']]);
  const cache = {
    keys: async () => [...kept.keys()].map((url) => ({ url })),
    match: async (key) => kept.has(key.url ?? key) && new Response(kept.get(key.url ?? key)),
    delete: async (key) => kept.delete(key.url ?? key),
  };
  globalThis.caches = { open: async () => cache };
  t.mock.method(globalThis, 'fetch', () => assert.fail('it is there'));
  const file = { url: '../files/models-2/new.gguf', sha256: 'abc' };
  assert.equal(await has(file), true);
  assert.equal(new TextDecoder().decode(await load(file)), 'model');
  assert.equal(await has({ ...file, sha256: 'def' }), false);
  await remove(file);
  assert.equal(await has(file), false);
});
