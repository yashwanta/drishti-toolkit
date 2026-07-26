import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";

// Everything is inlined into the Go binary, so there is no CDN and no code
// splitting: the app must work on a machine with no network at all.
export default defineConfig({
  plugins: [react()],
  build: {
    outDir: "dist",
    emptyOutDir: true,
    assetsInlineLimit: 100_000_000,
    chunkSizeWarningLimit: 4000,
    rollupOptions: {
      output: {
        manualChunks: undefined,
        inlineDynamicImports: true,
      },
    },
  },
});
