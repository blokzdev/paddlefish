import { defineConfig } from 'astro/config';
import sitemap from '@astrojs/sitemap';

export default defineConfig({
  site: 'https://www.paddlefish.app',
  trailingSlash: 'never',
  // Styles and scripts stay files of their own, so that vercel.json can forbid everything else.
  build: { format: 'file', inlineStylesheets: 'never' },
  vite: { build: { assetsInlineLimit: 0 } },
  integrations: [sitemap()],
});
