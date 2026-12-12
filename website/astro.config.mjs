import { defineConfig } from 'astro/config';
export default defineConfig({
  site: 'https://getboji.com',
  output: 'static',
  trailingSlash: 'always',
  build: { assets: 'assets', inlineStylesheets: 'never' },
  vite: { build: { assetsInlineLimit: 0 } },
  devToolbar: { enabled: false },
});
