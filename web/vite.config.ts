import react from '@vitejs/plugin-react'
import { defineConfig } from 'vite'

// https://vite.dev/config/
export default defineConfig({
  plugins: [react()],
  // GitHub Pages serves the site at https://chamatamu.github.io/Tontine/
  base: '/Tontine/',
  build: {
    chunkSizeWarningLimit: 2000,
  },
})
