import assert from 'node:assert/strict';
import { afterEach, test } from 'node:test';
import { has, load } from '../dist/store.js';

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
