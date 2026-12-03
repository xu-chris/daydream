import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'

// Relative paths, so the page works at any address GitHub Pages gives it
// (https://<owner>.github.io/daydream/ or a custom domain).
export default defineConfig({
  base: './',
  plugins: [react()],
  server: { port: 4810, strictPort: true },
})
