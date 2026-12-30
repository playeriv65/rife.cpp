import sitemap from '@astrojs/sitemap';
import { defineConfig } from 'astro/config';

export default defineConfig({
  site: 'https://rifecpp.playeriv65.com',
  i18n: { locales: ['zh', 'en'], defaultLocale: 'zh' },
  integrations: [sitemap({ i18n: { locales: { zh: 'zh-CN', en: 'en' }, defaultLocale: 'zh' } })],
  markdown: { syntaxHighlight: false }, // code looks like the rest of the page
  build: { inlineStylesheets: 'always' }, // one page, one request
  vite: { build: { cssMinify: false } }, // the minifier puts animation-timeline into the shorthand `animation`, which browsers then drop whole
  devToolbar: { enabled: false },
});
