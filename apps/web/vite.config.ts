import path from "node:path"
import tailwindcss from "@tailwindcss/vite"
import react from "@vitejs/plugin-react"
import { defineConfig } from "vite"

import { courses } from "./vite/courses.ts"

export default defineConfig({
  plugins: [courses(), react(), tailwindcss()],
  resolve: {
    alias: {
      "@": path.resolve(import.meta.dirname, "./src"),
    },
    dedupe: ["react", "react-dom"],
  },
  // lessons, diagrams and shared packages live outside apps/web
  server: { fs: { allow: [path.resolve(import.meta.dirname, "../..")] } },
  build: {
    chunkSizeWarningLimit: 700,
  },
})
