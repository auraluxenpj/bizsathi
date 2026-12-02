import "./lib/error-capture";
import { isAllowedAuraluxeImportQuery } from "./lib/auraluxe-import-trigger";

import { consumeLastCapturedError } from "./lib/error-capture";
import { renderErrorPage } from "./lib/error-page";

type ServerEntry = {
  fetch: (request: Request, env: unknown, ctx: unknown) => Promise<Response> | Response;
};

let serverEntryPromise: Promise<ServerEntry> | undefined;

async function getServerEntry(): Promise<ServerEntry> {
  if (!serverEntryPromise) {
    serverEntryPromise = import("@tanstack/react-start/server-entry").then(
      (m) => (m.default ?? m) as ServerEntry,
    );
  }
  return serverEntryPromise;
}

function withSecurityHeaders(response: Response, request: Request): Response {
  const headers = new Headers(response.headers);
  const contentType = headers.get("content-type") ?? "";
  headers.set("X-Content-Type-Options", "nosniff");
  headers.set("X-Frame-Options", "DENY");
  headers.set("Referrer-Policy", "strict-origin-when-cross-origin");
  headers.set("Permissions-Policy", "camera=(self), microphone=(), geolocation=(), payment=(), usb=()");
  if (contentType.includes("text/html") || contentType.includes("json")) {
    headers.set("Cache-Control", "private, no-store, max-age=0");
  }
  if (new URL(request.url).protocol === "https:") {
    headers.set("Strict-Transport-Security", "max-age=31536000");
  }
  return new Response(response.body, {
    status: response.status,
    statusText: response.statusText,
    headers,
  });
}

// h3 swallows in-handler throws into a normal 500 Response with body
// {"unhandled":true,"message":"HTTPError"} — try/catch alone never fires for those.
async function normalizeCatastrophicSsrResponse(response: Response): Promise<Response> {
  if (response.status < 500) return response;
  const contentType = response.headers.get("content-type") ?? "";
  if (!contentType.includes("application/json")) return response;

  const body = await response.clone().text();
  if (!isH3SwallowedErrorBody(body)) return response;

  console.error(consumeLastCapturedError() ?? new Error(`h3 swallowed SSR error: ${body}`));
  return new Response(renderErrorPage(), {
    status: 500,
    headers: { "content-type": "text/html; charset=utf-8" },
  });
}

function isH3SwallowedErrorBody(body: string): boolean {
  try {
    const payload = JSON.parse(body) as { unhandled?: unknown; message?: unknown };
    return payload.unhandled === true && payload.message === "HTTPError";
  } catch {
    return false;
  }
}

type ScheduledEnv = {
  WEBSITE_INVENTORY_SYNC_SECRET?: string;
  AURALUXE_CATALOGUE_IMPORT_ONCE?: string;
  AURALUXE_PUBLICATION_PUBLISH_URL?: string;
  AURALUXE_SIZE_SYNC_ENABLED?: string;
};
type ScheduledController = { cron: string; scheduledTime: number };
type TriggerEnv = ScheduledEnv & { AURALUXE_IMPORT_TRIGGER_TOKEN?: string };

function constantTimeEqual(left: string, right: string): boolean {
  const encoder = new TextEncoder();
  const a = encoder.encode(left);
  const b = encoder.encode(right);
  let difference = a.length ^ b.length;
  const length = Math.max(a.length, b.length);
  for (let index = 0; index < length; index += 1) {
    difference |= (a[index] ?? 0) ^ (b[index] ?? 0);
  }
  return difference === 0;
}

export default {
  async scheduled(controller: ScheduledController, env: ScheduledEnv, ctx: unknown) {
    const secret = env.WEBSITE_INVENTORY_SYNC_SECRET;
    if (!secret) {
      console.warn('[website-inventory] scheduled publisher skipped: service secret is not configured');
      return;
    }
    const handler = await getServerEntry();

    // Bill Gallery file cleanup is isolated from catalogue, stock and publication
    // delivery. It uses the existing five-minute scheduler and the same internal
    // credential; each queue claim is leased and failed jobs retry with backoff.
    try {
      const billCleanupRequest = new Request('https://bizsathi.internal/api/internal/bill-storage-cleanup', {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${secret}`,
          'Content-Type': 'application/json',
          Accept: 'application/json',
        },
        body: JSON.stringify({ action: 'process_bill_cleanup' }),
      });
      const billCleanupResponse = await handler.fetch(billCleanupRequest, env, ctx);
      const billCleanupResult = await billCleanupResponse.json().catch(() => null) as {
        claimed?: number; completed?: number; failed?: number; error?: string;
      } | null;
      if (!billCleanupResponse.ok || !billCleanupResult
        || typeof billCleanupResult.completed !== 'number'
        || typeof billCleanupResult.failed !== 'number') {
        throw new Error(billCleanupResult?.error ?? `Bill cleanup worker HTTP ${billCleanupResponse.status}`);
      }
      console.info('[bill-gallery] scheduled storage cleanup run', {
        claimed: billCleanupResult.claimed ?? 0,
        completed: billCleanupResult.completed,
        failed: billCleanupResult.failed,
      });
    } catch (error) {
      console.error('[bill-gallery] cleanup worker failed; existing sync workflows remain independent', error);
    }

    // One-shot, explicitly enabled full snapshot import runs before unrelated
    // outbox work. It reuses the server-side credential and exits after the
    // receiver confirms every SKU mapping, so unrelated queue errors cannot
    // prevent the approved initial catalogue import.
    if (env.AURALUXE_CATALOGUE_IMPORT_ONCE === "true") {
      const snapshotRequest = new Request('https://bizsathi.internal/api/public/auraluxe-catalogue-reconcile-publish', {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${secret}`,
          'Content-Type': 'application/json',
          Accept: 'application/json',
        },
        body: JSON.stringify({ action: 'publish_snapshot' }),
      });
      const snapshotResponse = await handler.fetch(snapshotRequest, env, ctx);
      if (!snapshotResponse.ok) {
        throw new Error(`Auraluxe full catalogue snapshot publisher returned HTTP ${snapshotResponse.status}`);
      }
      const snapshotResult = await snapshotResponse.json() as {
        ok?: boolean;
        snapshot_rows?: number;
        mappings_saved?: number;
      };
      if (snapshotResult.ok !== true || !snapshotResult.snapshot_rows
        || snapshotResult.mappings_saved !== snapshotResult.snapshot_rows) {
        throw new Error('Auraluxe full catalogue snapshot did not confirm complete SKU mapping persistence');
      }
      console.info('[shared-catalogue] one-shot full Auraluxe snapshot completed', {
        snapshotRows: snapshotResult.snapshot_rows,
        mappingsSaved: snapshotResult.mappings_saved,
      });
      return;
    }

    const request = new Request('https://bizsathi.internal/api/public/website-inventory', {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${secret}`,
        'Content-Type': 'application/json',
        Accept: 'application/json',
      },
      body: JSON.stringify({ action: 'publish_outbox' }),
    });
    const response = await handler.fetch(request, env, ctx);
    if (!response.ok) {
      throw new Error(`Website inventory outbox publisher returned HTTP ${response.status}`);
    }
    const result = await response.json() as { ok?: boolean; skipped?: boolean; published?: number; blocked?: boolean };
    if (result.ok !== true) {
      throw new Error('Website inventory outbox publisher did not confirm completion');
    }
    console.info('[website-inventory] scheduled outbox run', {
      cron: controller.cron,
      scheduledTime: controller.scheduledTime,
      skipped: result.skipped === true,
      published: result.published ?? 0,
      blocked: result.blocked === true,
    });

    // Publish both SKU-keyed catalogue queues from the existing five-minute
    // scheduler. Each receiver is idempotent and each sender acknowledges only
    // after the remote upsert returns HTTP success.
    const localCatalogueRequest = new Request('https://bizsathi.internal/api/public/auraluxe-catalogue-publish', {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${secret}`,
        'Content-Type': 'application/json',
        Accept: 'application/json',
      },
      body: JSON.stringify({ action: 'publish_outbox' }),
    });
    const localCatalogueResponse = await handler.fetch(localCatalogueRequest, env, ctx);
    if (!localCatalogueResponse.ok) {
      throw new Error(`BizSathi catalogue outbox publisher returned HTTP ${localCatalogueResponse.status}`);
    }
    const localCatalogueResult = await localCatalogueResponse.json() as { ok?: boolean; delivered?: number; blocked?: boolean };
    if (localCatalogueResult.ok !== true || localCatalogueResult.blocked === true) {
      throw new Error('BizSathi catalogue publisher did not confirm delivery');
    }

    console.info('[shared-catalogue] BizSathi-to-Auraluxe catalogue publisher run', {
      delivered: localCatalogueResult.delivered ?? 0,
    });

    const stockRequest = new Request('https://bizsathi.internal/api/public/auraluxe-stock-publish', {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${secret}`,
        'Content-Type': 'application/json',
        Accept: 'application/json',
      },
      body: JSON.stringify({ action: 'publish_outbox' }),
    });
    const stockResponse = await handler.fetch(stockRequest, env, ctx);
    if (!stockResponse.ok) {
      throw new Error(`Auraluxe stock event publisher returned HTTP ${stockResponse.status}`);
    }
    const stockResult = await stockResponse.json() as { ok?: boolean; delivered?: number; blocked?: boolean };
    if (stockResult.ok !== true || stockResult.blocked === true) {
      throw new Error('Auraluxe stock event publisher did not confirm delivery');
    }
    console.info('[shared-stock] scheduled event run', {
      delivered: stockResult.delivered ?? 0,
    });

    // Enable only after the size-authority database migrations are applied.
    if (env.AURALUXE_SIZE_SYNC_ENABLED === 'true') {
      // AURALUXE owns product size lists. Pull a complete, authenticated size-only
      // snapshot independently so failures cannot interrupt stock or catalogue jobs.
      try {
        const sizeSyncRequest = new Request('https://bizsathi.internal/api/public/auraluxe-size-sync', {
          method: 'POST',
          headers: { Authorization: `Bearer ${secret}`, 'Content-Type': 'application/json', Accept: 'application/json' },
          body: JSON.stringify({ action: 'sync_sizes' }),
        });
        const sizeSyncResponse = await handler.fetch(sizeSyncRequest, env, ctx);
        const sizeSyncResult = await sizeSyncResponse.json().catch(() => null) as { ok?: boolean; result?: { products_received?: number; products_updated?: number } } | null;
        if (!sizeSyncResponse.ok || sizeSyncResult?.ok !== true) throw new Error(`AURALUXE size sync HTTP ${sizeSyncResponse.status}`);
        console.info('[auraluxe-size-sync] scheduled size-only run', sizeSyncResult.result ?? {});
      } catch (error) {
        console.error('[auraluxe-size-sync] failed; catalogue, stock and publication workflows remain independent', error);
      }
  
      }

    // Publication-only sync is deliberately separate from catalogue and stock
    // delivery. A failure here must not interrupt those existing workflows.
    try {
      const localPublicationRequest = new Request('https://bizsathi.internal/api/public/auraluxe-publication-publish', {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${secret}`,
          'Content-Type': 'application/json',
          Accept: 'application/json',
        },
        body: JSON.stringify({ action: 'publish_outbox' }),
      });
      const localPublicationResponse = await handler.fetch(localPublicationRequest, env, ctx);
      if (!localPublicationResponse.ok) throw new Error(`BizSathi publication publisher HTTP ${localPublicationResponse.status}`);
      const localPublicationResult = await localPublicationResponse.json() as { ok?: boolean; delivered?: number; blocked?: boolean };
      if (localPublicationResult.ok !== true || localPublicationResult.blocked === true) throw new Error('BizSathi publication publisher did not confirm delivery');
      console.info('[publication-sync] BizSathi-to-Auraluxe run', { delivered: localPublicationResult.delivered ?? 0 });

      const reverseUrl = env.AURALUXE_PUBLICATION_PUBLISH_URL?.trim()
        || 'https://www.auraluxe.com.np/api/public/bizsathi-catalogue-publish';
      const reverseResponse = await fetch(reverseUrl, {
        method: 'POST',
        redirect: 'manual',
        signal: AbortSignal.timeout(15000),
        headers: {
          Authorization: `Bearer ${secret}`,
          'Content-Type': 'application/json',
          Accept: 'application/json',
        },
        body: JSON.stringify({ action: 'publish_outbox' }),
      });
      const reverseResult = await reverseResponse.json().catch(() => null) as { ok?: boolean; delivered?: number; blocked?: boolean } | null;
      if (!reverseResponse.ok || reverseResult?.ok !== true || reverseResult.blocked === true) {
        throw new Error(`Auraluxe-to-BizSathi publication publisher HTTP ${reverseResponse.status}`);
      }
      console.info('[publication-sync] Auraluxe-to-BizSathi run', { delivered: reverseResult.delivered ?? 0 });
    } catch (error) {
      console.error('[publication-sync] publication delivery failed; existing catalogue and stock workflows remain independent', error);
    }

  },

  async fetch(request: Request, env: TriggerEnv, ctx: unknown) {
    const url = new URL(request.url);
    if (url.pathname === "/api/internal/auraluxe-catalogue-import-once") {
      const expected = env.AURALUXE_IMPORT_TRIGGER_TOKEN ?? "";
      const suppliedTokens = url.searchParams.getAll("token");
      const supplied = suppliedTokens[0] ?? "";
      if (request.method !== "GET" || !isAllowedAuraluxeImportQuery(url.searchParams)
        || expected.length < 64 || !constantTimeEqual(supplied, expected)) {
        return withSecurityHeaders(new Response("Not found", { status: 404 }), request);
      }
      const secret = env.WEBSITE_INVENTORY_SYNC_SECRET;
      if (!secret) {
        return withSecurityHeaders(Response.json({ ok: false, error: "Publisher credential is unavailable" }, { status: 503 }), request);
      }
      try {
        const handler = await getServerEntry();
        const internalRequest = new Request("https://bizsathi.internal/api/public/auraluxe-catalogue-reconcile-publish", {
          method: "POST",
          headers: {
            Authorization: `Bearer ${secret}`,
            "Content-Type": "application/json",
            Accept: "application/json",
          },
          body: JSON.stringify({ action: "publish_snapshot" }),
        });
        const response = await handler.fetch(internalRequest, env, ctx);
        if (!response.ok) {
          return withSecurityHeaders(Response.json({ ok: false, error: `Snapshot publisher returned HTTP ${response.status}` }, { status: 502 }), request);
        }
        const result = await response.json() as {
          ok?: boolean;
          snapshot_rows?: number;
          mappings_saved?: number;
        };
        if (result.ok !== true || !result.snapshot_rows
          || result.mappings_saved !== result.snapshot_rows) {
          return withSecurityHeaders(Response.json({ ok: false, error: "Snapshot did not confirm every SKU mapping" }, { status: 502 }), request);
        }
        return withSecurityHeaders(Response.json(result, {
          headers: { "Cache-Control": "no-store" },
        }), request);
      } catch (error) {
        console.error("[shared-catalogue] one-time import trigger failed", error);
        return withSecurityHeaders(Response.json({ ok: false, error: "Catalogue import failed" }, { status: 500 }), request);
      }
    }
    try {
      const handler = await getServerEntry();
      const response = await handler.fetch(request, env, ctx);
      return withSecurityHeaders(await normalizeCatastrophicSsrResponse(response), request);
    } catch (error) {
      console.error(error);
      return withSecurityHeaders(new Response(renderErrorPage(), {
        status: 500,
        headers: { "content-type": "text/html; charset=utf-8" },
      }), request);
    }
  },
};
