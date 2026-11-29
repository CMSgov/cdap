import tailwindcss from '@tailwindcss/vite'
import { defineConfig } from 'vite'

export default defineConfig({
    plugins: [tailwindcss()],
    build: {
        target: "esnext" // Needed so that build can occur with the top-level 'await' statements
    },
    devtool: 'source-map',
    optimizeDeps: {
        exclude: ['@duckdb/duckdb-wasm'],
    },
})