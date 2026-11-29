import path from "node:path";
import tailwindcss from "@tailwindcss/vite";
import react from "@vitejs/plugin-react";
import { defineConfig } from "vite";

export default defineConfig({
  plugins: [react(), tailwindcss()],
  resolve: {
    alias: {
      "@": path.resolve(__dirname, "./src"),
    },
  },
  server: {
    host: "127.0.0.1",
    port: 5174,
    strictPort: true,
    origin: "http://127.0.0.1:5174",
  },
  build: {
    outDir: "../public",
    emptyOutDir: false,
    manifest: "manifest.json",
    assetsDir: "assets",
    rollupOptions: {
      input: "src/main.tsx",
    },
  },
});
