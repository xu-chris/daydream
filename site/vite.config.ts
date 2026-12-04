import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'

// Relative paths, so the page works at any address GitHub Pages gives it
// (https://<owner>.github.io/daydream/ or a custom domain). Two pages: the
// product page and getting started; the policies are a plain file in public/.
export default defineConfig({
  base: './',
  plugins: [react()],
  server: { port: 4810, strictPort: true },
  build: {
    rollupOptions: {
      input: {
        main: new URL('./index.html', import.meta.url).pathname,
        start: new URL('./getting-started.html', import.meta.url).pathname,
      },
    },
  },
})
