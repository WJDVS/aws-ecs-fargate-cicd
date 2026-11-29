import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";

// Dev server on port 3000 to match the architecture (Vite's default is 5173).
// host: true listens on all network interfaces, so the Windows browser can
// reach the dev server running inside WSL, and containers can later too.
export default defineConfig({
  plugins: [react()],
  server: {
    port: 3000,
    strictPort: true,
    host: true
  },
  preview: {
    port: 3000,
    strictPort: true,
    host: true
  }
});