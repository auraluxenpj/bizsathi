# BizSathi PWA offline capability plan

## Current boundary

This work is deliberately staged. The service worker may cache only public, same-origin build assets and the public offline fallback. It must not cache authenticated HTML, Supabase responses, API/server-function responses, OAuth callbacks, private files, or tenant/business records.

The network indicator reports browser connectivity only. It does not claim that BizSathi has synchronized with the server.

The existing interrupted-connectivity POS feature is separate: it stores encrypted, account/business/branch-scoped local drafts in IndexedDB after an authenticated POS has been prepared online. These drafts are not invoices, stock reservations, payments, or accounting postings. They require the existing authenticated review and server posting path when connectivity returns. Do not automatically replay financial work.

## Delivery stages

### Stage A — safe PWA foundation

- Keep the install manifest and service-worker registration.
- Cache only public shell-independent build assets and the public offline fallback.
- Show explicit Online / Offline status without implying sync.
- On failed navigation, show the branded offline page rather than cached personalized HTML.
- Test that POST, auth, API, RPC, storage and navigation HTML are never placed in a shared cache.
- Keep this stage isolated in a pull request; do not deploy to the live worker without approval.

### Stage B — offline reopening architecture

The current TanStack Start application uses authenticated server-rendered routes and server functions. A generic navigation fallback cannot safely replay a personalized HTML response offline. A full offline launch therefore needs a deliberately designed client-rendered offline entry point or equivalent generated PWA shell, not a cache-first rule for authenticated pages.

Repository inspection confirms that the app uses TanStack Start 1.168.60, Vite 8.1.5, and the Cloudflare Vite plugin. The official Cloudflare integration supports TanStack Start SSR, but that does not itself provide an offline SPA shell.

**Build-integration caution:** Do not add `vite-plugin-pwa` as a quick fix. The TanStack Router issue tracker documents build-hook/environment integration problems for TanStack Start and reports that the PWA generation steps may not run in production builds. A documented workaround depends on build-output ordering and SPA mode; it is not a safe drop-in for this authenticated production app. First prove the exact client asset output and Worker packaging in an isolated build.

Before implementation:
1. Prototype the offline shell in an isolated branch/build without changing the live app's SSR or route behaviour.
2. Confirm the shell and its exact versioned JS/CSS assets are emitted into the Cloudflare Worker static asset output.
3. Produce a minimal static client shell that contains no user, business, branch, permission or session data.
4. Ensure the shell can load its exact versioned JS/CSS assets from cache and displays an offline-safe route.
5. Keep login, password recovery, OAuth and server functions online-only.
6. Verify install, first online launch, offline close/reopen, deep-link refresh, update activation and rollback in a published isolated test environment.

Do not claim full offline reopening until these browser checks pass.

### Stage C — scoped offline read data

Only after the shell is proven, define a minimum data projection for explicitly supported modules. Each cache must be encrypted at rest and scoped to the authenticated user, business and active branch. It must have a visible last-updated time, freshness/expiry rules, storage-quota handling and a clear stale-data warning.

Revalidate identity, membership, branch access and permissions with the server before any online operation. Lock decrypted data on sign-out, account/business/branch switch, explicit lock and session expiry. Propagate lock-only signals to other same-origin tabs; never broadcast account identifiers, branch identifiers, keys or draft data. Never treat a cached permission decision as authorization.

Do not cache the entire trading ledger, customer personal details, private documents or financial reports by default.

**Initial POS safeguard:** the existing encrypted POS cache is considered fresh for 12 hours. An invalid or older timestamp blocks adding products and creating/editing local drafts. Existing encrypted drafts remain readable and retained; users can refresh the scoped catalogue, prices, stock, VAT and access snapshot online. This TTL is a conservative drafting guard, not an authorization decision. Confirmation still requires a fresh server-side check and the existing authenticated posting path.

**Storage quota safeguard:** IndexedDB quota failures during vault initialization, device-key storage or draft commits now produce an actionable message. The message explicitly states that the attempted change was not saved and existing encrypted drafts were not deleted. This does not automatically clear storage or evict user data.

**Storage persistence status:** after unlock, the app requests browser-managed persistent storage and reports whether it was granted, declined or unavailable. A granted request is not an absolute guarantee against data loss; the UI avoids claiming that it is. Persistence API failures do not interrupt unlock or draft recovery.

### Stage D — controlled offline workflows

Enable modules one at a time, starting with low-risk drafts. Every workflow must define:
- the exact local data and allowed offline actions;
- durable encrypted storage and recovery behaviour;
- idempotency identifiers and duplicate-submit protection;
- server-side authorization and validation on reconnect;
- stale-data, stock, tax, accounting-period and concurrent-edit conflict handling;
- user review before any write is submitted;
- audit trail and explicit status for queued, blocked, submitted, confirmed and failed work.

Invoices, payments, stock movements, accounting postings, approvals, access changes and other high-impact actions must not be treated as complete while offline. Keep their existing authenticated server-side transaction and approval controls.

## Acceptance criteria for full offline PWA

- A user who has completed a successful online setup can close and reopen the installed PWA without a network connection and reach the safe client shell.
- No authenticated HTML, tokens, API responses or private business records are present in shared service-worker caches.
- Previously cached tenant data is available only after the correct local unlock and only within its user/business/branch scope.
- Sign-out and identity/scope changes lock decrypted data in every open same-origin tab and cannot expose another account's cache.
- Reconnect performs server revalidation and conflict review; it never silently posts queued financial operations.
- POS offline drafting is blocked when its encrypted product/price/stock snapshot is older than 12 hours; existing drafts remain retained and reviewable.
- Tests cover offline launch, deep links, asset version changes, storage failure/eviction, cross-account isolation, revoked access, concurrent tabs, duplicate retries and uncertain server responses.
- Live verification is performed on an isolated published Worker before any production rollout.

## Current status

- PRs #324–#332 are merged to `main`: safe PWA foundation, isolated SPA-shell prototype/build checks, POS cache freshness safeguards, cross-tab lock propagation, IndexedDB quota handling, browser storage-persistence reporting, service-worker cache-boundary tests, and service-worker install/activation lifecycle tests.
- The current increment adds focused tests for public-shell cache rejection cases (non-basic responses, non-HTML/failed responses, missing marker, form/input content, visible personalized content) and confirms optional shell-fetch failure does not block service-worker installation.
- The shell prototype and service-worker safeguards remain unverified in a published isolated Worker. Full offline close/reopen, deep-link, update and rollback browser checks are still outstanding.
- No production deployment, production database schema change, or business-data change has been performed as part of this PWA work.
