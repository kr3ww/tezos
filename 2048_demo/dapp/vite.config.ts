import { defineConfig, mergeConfig } from "vite";
import path from "path";
import { svelte } from "@sveltejs/vite-plugin-svelte";

export default ({ command }) => {
    const isBuild = command === "build";

    return defineConfig({
        plugins: [svelte()],
        define: {
            global: {}
        },
        build: {
            target: "esnext",
            commonjsOptions: {
                transformMixedEsModules: true
            }
        },
        server: {
            port: 4000,
            // Served behind a reverse proxy under an arbitrary domain; do not
            // restrict the accepted Host header.
            allowedHosts: true
        },
        preview: {
            allowedHosts: true
        },
        resolve: {
            alias: {
                // polyfills
                "readable-stream": "vite-compatible-readable-stream",
                stream: "vite-compatible-readable-stream"
            }
        }
    });
};
