import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";

// Dev server on port 3000 to match the architecture (Vite's default is 5173).
// host: true listens on all network interfaces, so the Windows browser can
// reach the dev server running inside WSL.
// proxy: during "npm run dev", requests to /api are forwarded to the backend
// on localhost:8080, the same job nginx does in docker compose and the ALB
// does in AWS. The browser only ever talks to localhost:3000 (same origin).
export default defineConfig({
  plugins: [react()],
  server: {
    port: 3000,
    strictPort: true,
    host: true,
    proxy: {
      "/api": "http://localhost:8080"
    }
  },
  preview: {
    port: 3000,
    strictPort: true,
    host: true
  }
});