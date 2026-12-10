import { defineConfig } from "vite";
import tailwindcss from "@tailwindcss/vite";
import { octane } from "octane/compiler/vite";

export default defineConfig({
  plugins: [octane(), tailwindcss()],
  build: { target: "esnext" },
  server: {
    proxy: {
      "/api/v1/comparisons": { target: "http://127.0.0.1:8090", changeOrigin: false },
      "/api/v1/benchmarks": { target: "http://127.0.0.1:8090", changeOrigin: false },
      "/api": { target: "http://127.0.0.1:8080", changeOrigin: false },
    },
  },
});
