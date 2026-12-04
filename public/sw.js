/* BizSathi PWA cache. Never cache HTML navigations, API, auth, POS or business records. */
const CACHE_NAME = "bizsathi-static-v4";
const OFFLINE_URL = "/offline.html";
const SHELL_URL = "/_shell.html";
const SHELL_MARKER = '<meta name="bizsathi-pwa-shell" content="public-static-v1"/>';
const PRECACHE = [OFFLINE_URL, "/manifest.webmanifest", "/icons/bizsathi-icon.svg", "/brand/bizsathi-logo.svg"];

async function cachePublicShell(cache) {
  try {
    const response = await fetch(SHELL_URL, { cache: "reload" });
    const contentType = response.headers?.get?.("content-type") || "";
    if (!response.ok || response.type !== "basic" || !contentType.includes("text/html")) return;
    const html = await response.clone().text();
    if (!html.includes(SHELL_MARKER) || /<form\b|<input\b/i.test(html)) return;
    const bodyMatch = html.match(/<body[^>]*>([\s\S]*?)<\/body>/i);
    if (!bodyMatch) return;
    const body = bodyMatch[1];
    const visibleBody = body.replace(/<!--[\s\S]*?-->/g, "").replace(/<script\b[\s\S]*?<\/script>/gi, "").trim();
    if (visibleBody) return;
    await cache.put(SHELL_URL, response);
  } catch {
    // The shell is optional until the production build publishes it.
    // The static offline page remains the safe fallback.
  }
}

self.addEventListener("install", (event) => {
  event.waitUntil(
    caches.open(CACHE_NAME)
      .then(async (cache) => {
        await cache.addAll(PRECACHE);
        await cachePublicShell(cache);
      })
      .then(() => self.skipWaiting()),
  );
});

self.addEventListener("activate", (event) => {
  event.waitUntil(caches.keys().then((keys) => Promise.all(keys.filter((key) =>
    (key.startsWith("bizsathi-static-") || key.startsWith("sutra-static-")) && key !== CACHE_NAME
  ).map((key) => caches.delete(key)))).then(() => self.clients.claim()));
});

self.addEventListener("fetch", (event) => {
  const request = event.request;
  if (request.method !== "GET") return;
  const url = new URL(request.url);
  if (url.origin !== self.location.origin) return;

  if (request.mode === "navigate" || url.pathname.startsWith("/rest/") || url.pathname.startsWith("/auth/") ||
      url.pathname.startsWith("/functions/") || url.pathname.startsWith("/storage/") || url.pathname.includes("/rpc/") || url.pathname.startsWith("/api/")) {
    if (request.mode === "navigate") {
      event.respondWith(fetch(request).catch(async () =>
        (await caches.match(SHELL_URL)) || caches.match(OFFLINE_URL)
      ));
    }
    return;
  }

  const isBuildAsset = url.pathname.startsWith("/assets/");
  const isPwaAsset = PRECACHE.includes(url.pathname);
  if (!isBuildAsset && !isPwaAsset) return;

  event.respondWith(caches.match(request).then((cached) => {
    if (cached) return cached;
    return fetch(request).then((response) => {
      if (response.ok && response.type === "basic") {
        const copy = response.clone();
        return caches.open(CACHE_NAME).then((cache) => cache.put(request, copy)).then(() => response);
      }
      return response;
    });
  }));
});
