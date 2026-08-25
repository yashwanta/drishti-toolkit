/*
 * Drishti Windows Repair Toolkit
 * Copyright (c) Lexington PC Clinic. All rights reserved.
 * Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
 * Product: Drishti NOC - https://www.drishtinoc.com
 * Proprietary and confidential. Unauthorised copying, distribution or
 * rebranding is prohibited. This notice is part of the Software; do not remove.
 */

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
