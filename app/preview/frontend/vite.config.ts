import { defineConfig } from 'vite'

// One self-contained script and stylesheet, which the Go server embeds and
// serves at static/preview.js and static/preview.css.
export default defineConfig({
  build: {
    outDir: 'dist',
    emptyOutDir: true,
    lib: {
      entry: 'src/main.ts',
      formats: ['iife'],
      name: 'DeepscapePreview',
      fileName: () => 'preview.js',
      cssFileName: 'preview',
    },
  },
})
