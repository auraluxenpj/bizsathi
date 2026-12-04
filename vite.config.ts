import { fileURLToPath } from "node:url";
import { cloudflare } from "@cloudflare/vite-plugin";
import tailwindcss from "@tailwindcss/vite";
import { tanstackStart } from "@tanstack/react-start/plugin/vite";
import react from "@vitejs/plugin-react";
import { defineConfig, loadEnv, type ConfigEnv } from "vite";
import tsconfigPaths from "vite-tsconfig-paths";
import { publicCloudDefines } from "./lib/public-cloud-env";

export default defineConfig((env: ConfigEnv) => {
  const publicEnv = loadEnv(env.mode, process.cwd(), "VITE_");
  // Keep the shell build opt-in. The preview CLI owns the preview context, but
  // its TanStack Start command path rejects --mode, so CI selects the shell
  // through this explicit environment flag instead.
  // Never bake the shell flags into the normal production Worker build.
  const isPwaShellBuild =
    env.mode === "pwa-shell" ||
    process.env.BIZSATHI_PWA_SHELL_BUILD === "true";

  return {
    define: {
      ...publicCloudDefines(publicEnv),
      ...(isPwaShellBuild ? {
        "process.env.TSS_PRERENDERING": JSON.stringify("true"),
        "process.env.TSS_SHELL": JSON.stringify("true"),
      } : {}),
    },
    plugins: [
      cloudflare(),
      tailwindcss(),
      tsconfigPaths(),
      tanstackStart({
        server: { entry: "server" },
        ...(isPwaShellBuild ? { spa: { enabled: true } } : {}),
      }),
      react(),
    ],
    resolve: {
      alias: {
        "@": fileURLToPath(new URL("./src", import.meta.url)),
      },
      dedupe: [
        "react",
        "react-dom",
        "react/jsx-runtime",
        "react/jsx-dev-runtime",
        "@tanstack/react-query",
        "@tanstack/query-core",
      ],
    },
    server: {
      host: "::",
      port: 8080,
      watch: {
        awaitWriteFinish: {
          stabilityThreshold: 1000,
          pollInterval: 100,
        },
      },
    },
  };
});
