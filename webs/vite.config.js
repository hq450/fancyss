import { defineConfig } from 'vite';
import vue from '@vitejs/plugin-vue';
import crypto from 'node:crypto';
import path from 'node:path';

function stampCssFingerprint() {
  return {
    name: 'stamp-css-fingerprint',
    enforce: 'post',
    generateBundle(_options, bundle) {
      const items = Object.values(bundle);
      const css = items.find((item) => item.type === 'asset' && item.fileName.endsWith('.css'));
      const js = items.find((item) => item.type === 'chunk' && item.fileName.endsWith('.js'));
      if (!css || !js) return;
      const cssStr = typeof css.source === 'string' ? css.source : Buffer.from(css.source).toString('utf8');
      const fp = crypto.createHash('sha256').update(cssStr).digest('hex').slice(0, 12);
      css.source = cssStr.replaceAll('__FSS_CSS_FINGERPRINT__', fp);
      js.code = js.code.replaceAll('__FSS_CSS_FINGERPRINT__', fp);
    },
  };
}

export default defineConfig({
  plugins: [vue(), stampCssFingerprint()],
  define: {
    'process.env.NODE_ENV': JSON.stringify('production'),
    __VUE_OPTIONS_API__: 'false',
    __VUE_PROD_DEVTOOLS__: 'false',
    __VUE_PROD_HYDRATION_MISMATCH_DETAILS__: 'false',
  },
  server: {
    host: '0.0.0.0',
    port: 5179,
    strictPort: true,
  },
  build: {
    outDir: path.resolve(__dirname, 'dist'),
    emptyOutDir: true,
    cssCodeSplit: false,
    minify: 'esbuild',
    lib: {
      entry: path.resolve(__dirname, 'src/entries/shunt-v2.js'),
      name: 'FssShuntV2',
      formats: ['iife'],
      fileName: () => 'shunt-v2.js',
    },
    rollupOptions: {
      output: {
        assetFileNames: (assetInfo) => {
          if (assetInfo.name && assetInfo.name.endsWith('.css')) {
            return 'shunt-v2.css';
          }
          return '[name][extname]';
        },
      },
    },
  },
});
