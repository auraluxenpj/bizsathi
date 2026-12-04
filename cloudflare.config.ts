// The migration Worker remains the production target. Preview builds use a
// separate Worker name with no production data feeds or scheduled triggers.
import { bindings, defineConfig, triggers } from "cf/config";

export default defineConfig({
  worker: ({ isPreview }) => ({
    name: isPreview ? "bizsathi-pwa-preview" : "bizsathi-migration",
    entrypoint: "./src/server.ts",
    compatibilityDate: "2026-11-19",
    compatibilityFlags: ["nodejs_compat", "global_fetch_strictly_public"],
    env: isPreview
      ? {
          // Deliberately non-routable. Preview must never call the Auraluxe feed.
          AURALUXE_WEBSITE_INVENTORY_API_URL: bindings.text("https://preview.invalid/disabled"),
          AURALUXE_SIZE_SYNC_ENABLED: bindings.text("false"),
        }
      : {
          AURALUXE_WEBSITE_INVENTORY_API_URL: bindings.text("https://www.auraluxe.com.np/api/public/bizsathi-inventory"),
          AURALUXE_SIZE_SYNC_ENABLED: bindings.text("true"),
        },
    observability: {
      enabled: true,
    },
    // Preview Worker is a separate script and never receives the production cron.
    triggers: isPreview ? [] : [triggers.scheduled({ schedule: "*/5 * * * *" })],
  }),
});
