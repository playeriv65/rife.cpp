import { defineConfig } from 'astro/config';

export default defineConfig({
  site: 'https://rifecpp.playeriv65.com',
  i18n: { locales: ['zh', 'en'], defaultLocale: 'zh' },
  build: { inlineStylesheets: 'always' }, // one page, one request
  vite: { build: { cssMinify: false } }, // the minifier puts animation-timeline into the shorthand `animation`, which browsers then drop whole
  devToolbar: { enabled: false },
});
