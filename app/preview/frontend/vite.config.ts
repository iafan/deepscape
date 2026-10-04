import { defineConfig } from 'vite'

// One self-contained script and stylesheet, which the Go server embeds and
// serves at static/markdown.js and static/markdown.css.
export default defineConfig({
  build: {
    outDir: 'dist',
    emptyOutDir: true,
    lib: {
      entry: 'src/main.ts',
      formats: ['iife'],
      name: 'DeepscapePreview',
      fileName: () => 'markdown.js',
      cssFileName: 'markdown',
    },
  },
})
