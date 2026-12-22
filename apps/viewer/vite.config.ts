import { defineConfig } from 'vite';

export default defineConfig({
  build: {
    // The policy of the page allows no script or font inside the HTML or the styles.
    assetsInlineLimit: 0,
    modulePreload: { polyfill: false },
    // The compiled Dart is larger than what Vite warns about. It comes from this computer.
    chunkSizeWarningLimit: 1000,
  },
});
