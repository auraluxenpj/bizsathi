# Product catalogue record-change adapter findings

Audit date: 2026-12-02  
Branch: `feat/universal-record-change-approvals`  
Status: source and migration audit; no product action is registered or active. No production or staging product data was changed.

## Scope and source-of-truth invariants

This audit covers product and variant master data, catalogue imports, category changes, publication, images/media, unused-SKU archival, and Auraluxe sync surfaces.

- Auraluxe is the sole authority for `products.catalogue_sizes`. Preserve the existing size values and order exactly.
- BizSathi owns operational product/variant fields (name, category, variant label, model code, SKU, barcode, unit, prices, MRP, wholesale price, reorder level and notes), subject to the documented sync contract.
- Publication state is mirrored only through publication-only events; do not couple it to catalogue/price/size/stock payloads.
- BizSathi owns stock ledger and balances. Stock changes must use existing posting/count/receipt workflows and immutable movement evidence.
- SKU identity and Auraluxe product mapping are not generic editable fields. A SKU change/remap needs a dedicated identity migration path with uniqueness and sync reconciliation.
- Product/variant actions must retain branch/business scope, inventory permission denials, purchase-cost permission, audit/outbox triggers, and all existing document/stock references.

## Confirmed user-facing mutation paths

| Path | Current write effect | Required approval boundary |
| --- | --- | --- |
| `editVariant` in `src/lib/inventory.functions.ts` | Direct authenticated UPDATE of one `product_variants` row: variant name, SKU, model code, barcode, unit, selling price, optionally purchase price, MRP, wholesale price, reorder level, active state | Typed variant-field edit; preserve cost permission and SKU identity restrictions; server/database final guard |
| `saveCatalogue` → `save_catalogue_variant` | Inserts/updates product and variant rows in one RPC; then separately posts each requested opening-stock movement using `post_stock_request` | Separate catalogue request from each stock posting request; current client flow is not atomic across catalogue save and stock opening |
| `importCatalogueBranchStock` → `import_catalogue_branch_stock` | SECURITY DEFINER RPC upserts products/variants and can reconcile branch quantity to absolute Sheet Master Qty through stock adjustment postings | Not safe to approve as one generic edit; first resolve conflict with Auraluxe/BizSathi ownership contract, then split typed catalogue changes from stock posting |
| `renameItemCategory` in `src/lib/workspace.functions.ts` | Bulk UPDATE of every product in a business/category; rename to an existing category merges categories | Typed bulk operation with captured target product IDs/versions, before/after category snapshots, stale-set detection and one atomic execution |
| `setWebsitePublication` in `src/lib/inventory.functions.ts` | Direct UPDATE of `products.website_published` for one product | Publication-only typed action; must emit only publication event and must not re-send full catalogue fields |
| `setProductImage` in `src/lib/product-images.functions.ts` | Direct UPDATE of product `image_path`; old object intentionally retained | Typed image-reference action; no automatic object deletion |
| `uploadSharedProductDefaultImage` | Uploads asset to Auraluxe shared-media service, then updates BizSathi product image reference | Cross-system operation; stage/request first, execute only after approval; reconcile orphaned upload if DB update fails |
| `uploadSharedProductImage` | Uploads asset to Auraluxe shared-media service, then updates BizSathi variant image reference | Cross-system operation; approval before externally visible assignment; idempotency and retry evidence required |
| `assignSharedProductImage` | Calls Auraluxe assignment endpoint first, then updates BizSathi variant image reference | Two-system partial-failure risk; requires durable orchestration/compensation, not a local DB-only transaction |
| `/api/public/auraluxe-product-image` | Secret-authenticated service endpoint uses service-role client to update BizSathi product `image_path`, preferring unique active SKU then product ID | Integration-origin write, not a human approval request; enforce secret authentication, exact mapping, idempotency, and integration audit |
| `deleteUnusedProductSkus` → `delete_unused_product_skus` | The effective staging function currently rechecks eligibility under a business advisory lock, writes `product_cleanup_audit`, then physically deletes eligible variants and an empty parent product. A separate historical migration file describes soft archival, but that is not the effective staging definition. | Typed approved cleanup action; re-evaluate eligibility under lock at execution; preserve every stock/document/reservation/return/count/outbox reference and cleanup evidence; block direct RPC bypasses |

## Auraluxe size authority — source guard and staging correction

Migration `0137_auraluxe_size_authority.sql` installs a BEFORE trigger on product insert and size updates:

- New BizSathi-created products receive an empty `catalogue_sizes` array.
- Ordinary BizSathi form/import writes that attempt to change sizes are reset to the existing stored array.
- Only the trusted service-role transaction carrying the Auraluxe origin marker may change sizes.
- Migrations `0139` and `0140` expose the service-only `apply_auraluxe_product_sizes` RPC. It requires a complete snapshot, exact immutable `auraluxe_product_id` mappings, rejects duplicates/unknown products, and preserves source array order.

The first staging inspection found that these source migrations were present in the repository journal but their effective trigger/RPC definitions were missing from the connected staging database: the product trigger list had no size-authority trigger, and the size-pull RPC was absent. This meant the effective staging import functions could overwrite sizes despite the checked-in source migration. To close that staging-only gap, migrations 0137–0140 were applied to the dedicated BizSathi staging project. A rollback-only temporary-table regression passed: BizSathi inserts clear incoming sizes, an authenticated update cannot overwrite them, and the service-role Auraluxe-origin update preserves the exact `XS, S, M, L` order. The canonical Auraluxe business currently has zero product rows in staging, so this validates trigger semantics but not a populated-catalogue integration. The repository's broader `auraluxe_catalogue_authority.sql` test was not directly runnable against staging because its fixture requires catalogue sync to be enabled, while the dedicated staging workspace intentionally has catalogue and stock sync disabled. Production was not touched. Do not remove, weaken, bypass, or replace this guard in the approval work. Do not include `catalogue_sizes` in any BizSathi action payload or snapshot proposed values.

## Import and stock-posting conflicts requiring resolution

1. `src/lib/inventory-schemas.ts` still accepts `sizes` in catalogue rows. This is ignored by the DB guard for normal BizSathi writes, but the UI contract is misleading and should be reconciled without changing existing size data.
2. `src/lib/google-sheet-catalogue.ts` supports optional `syncMasterQty`; the import RPC can post absolute quantity adjustments to a selected branch. The checked-in Auraluxe sync contract states Google Sheets is not an alternative master for product fields and prohibits legacy absolute Master Qty re-import as an opening-stock correction mechanism. The active UI and final migration chain must be reconciled with that contract before any adapter is activated.
3. `saveCatalogue` commits catalogue changes before it attempts opening-stock postings, one variant at a time. It can return a partial result with skipped SKUs. Approval execution must not claim an all-or-nothing catalogue-plus-stock change.
4. `import_catalogue_branch_stock` runs its catalogue upserts and any selected-branch stock adjustments inside one SECURITY DEFINER function. Direct RPC invocation is a bypass unless the final database function itself is bridged/guarded. Stock adjustments must retain `post_stock_operation`, cost ledger triggers, branch access and business advisory locking.
5. Existing inventory count, goods receipt, purchase, sale, website sale/return and stock-transfer posting paths remain authoritative. A catalogue adapter must never edit stock movement rows or current stock balances directly.

## Sync and integration constraints

- Migration `0114_auraluxe_catalogue_outbox.sql` adds product/variant triggers that enqueue outbound catalogue payloads. Variant updates enqueue full SKU payloads; product updates enqueue payloads for all variants. The original staging product trigger fired on `website_published` and its handler enqueued full variant catalogue payloads. The follow-up migration below replaces that handler on staging and separates publication-only events. The branch migration `20261128120000_bidirectional_publication_only.sql` added a separate publication-only queue, but its initial product handler still enqueued an ordinary full catalogue event for every product update, and the ordinary variant payload included `published`. A follow-up migration, `20261202170000_publication_only_catalogue_outbox.sql`, now separates the paths: product name/category/size/notes changes enqueue ordinary catalogue events; product publication/activation changes enqueue only publication events; variant commercial/master-data changes enqueue ordinary events; variant activation changes enqueue only publication events; and ordinary catalogue payloads omit publication state. Publication remains per mapped variant (`website_published AND product.is_active AND variant.is_active`): deactivating one variant unpublishes that variant only, without changing the publication state of other active variants. The standard and publication publishers retain mutually exclusive event filters. Both migrations and the follow-up fix were applied to BizSathi staging; the new definition/privilege regression `supabase/tests/publication_only_catalogue_outbox.sql` passed. A row-level end-to-end event test could not be run because the staging project has no canonical Auraluxe business row/product fixtures; the attempted transaction failed its business foreign key before creating any data and rolled back. The SQL security workflow previously did not include `supabase/migrations/**` in its PR path filter and did not list this new test. `.github/workflows/sql-security.yml` now watches Supabase migrations and explicitly runs the new regression, so future changes cannot silently skip this migration/test layer. CI for this workflow change is pending. Cross-repository read-only inspection of Auraluxe production confirms its current `upsert_shared_catalogue_from_bizsathi` RPC ignores the legacy `published` field and preserves existing publication state on updates; migration `0033` is historical and does not describe the current effective RPC. The separate publication-only receiver remains the supported path. No production database was changed.
- The product outbox trigger is defined for updates to `name, category, catalogue_sizes, catalogue_notes, website_published, is_active`. The follow-up handler now distinguishes catalogue master-data fields from publication/activation fields; publication-only changes are queued separately. Continue checking trigger column coverage whenever a new product field is added.
- The service-role image endpoint writes image references without a human actor. Keep it out of the user approval inbox and give it explicit integration audit/idempotency.
- Shared-media upload/assignment spans the Auraluxe Supabase storage/API and BizSathi database. A failed second step can leave an uploaded asset or Auraluxe assignment without a matching BizSathi reference. Use a durable operation state and retry/compensation design.
- `saveAuraluxeCollections` edits storefront collections through the Auraluxe HTTPS service. It is merchandising configuration, not a product-row edit; audit and govern it as a separate storefront configuration action.

## Existing authorization and data-integrity controls to preserve

- Product/variant RLS and `perm_product` / `perm_variant` trigger checks, including explicit permission denials.
- Admin boundary on current variant edit, publication, category rename, SKU cleanup and shared media operations.
- Purchase-price visibility/edit permission `other.purchase_price`; a request must not leak purchase cost to a reviewer lacking source read permission.
- SKU normalized uniqueness and stable `catalogue_serial` identity.
- Auraluxe catalogue outbox ordering/lease/ack/retry semantics and origin marker (no echo loops).
- Stock posting's business advisory lock, branch checks, idempotency, cost evidence triggers, and source-specific movement ledger.
- FK `ON DELETE RESTRICT` dependencies from documents, counts, reservations, returns, stock/cost history and sync outboxes.

## Safe implementation sequence

1. Finish migration-journal ordering and effective-definition verification for `save_catalogue_variant`, `import_catalogue_branch_stock`, `delete_unused_product_skus`, publication sync and product/variant triggers. The repository has same-numbered historical migration files; do not infer effective behavior from a single old migration.
2. Reconcile the Google Sheets absolute Master Qty UI/RPC with the current Auraluxe/BizSathi sync contract. Until then, do not register or activate the Sheet import action.
3. Add a typed catalogue coordinator with distinct action keys for product master edit, variant commercial edit, bulk category rename, publication-only change, product/variant image reference, and safe variant/product archive. Keep SKU remapping and new-product creation as separate workflows.
4. Add a dedicated stock action only by calling the existing stock posting/count/receipt functions after approval; never fold stock into a generic product JSON patch.
5. Add database final-mutation guards for direct table UPDATE and direct SECURITY DEFINER RPC bypasses. A UI-only wrapper is insufficient. Use transaction-bound private capabilities or typed SECURITY DEFINER executors; no dynamic table-name executor.
6. For cross-system media operations, persist request/execution state and idempotency before calling Auraluxe; record each remote result and retry/compensation. Do not assume a database transaction spans both Supabase projects.
7. Add regression coverage for size preservation/order, unauthorized direct UPDATE/RPC calls, cost permission, custom denials, branch/business isolation, stale snapshots, duplicate requests, concurrent imports, partial stock failures, outbox payload type, image retry/compensation, and SKU archive dependencies.
8. Keep every catalogue action inactive until its complete typed path, snapshot-read resolver, central approval UI, and end-to-end tests pass.


## First typed product-variant adapter (0155)

Migration `0155_product_variant_record_change_adapter.sql` adds a typed request/execution pair for variant commercial/master-data edits. The allowlist is limited to variant name, barcode, unit, selling price, purchase price, MRP, wholesale price, reorder level, model code and catalogue notes. SKU identity/remapping, Auraluxe size master, active/archive state, image/media assignment, Auraluxe mapping IDs, and stock balances are explicitly excluded. Purchase-price changes require `other.purchase_price` both when requesting and executing; other edits require the existing `inventory.edit` permission. Numeric precision and bounds are validated (two decimals for prices, three for reorder level), requests capture a database-owned before snapshot and `updated_at` version, and execution requires a distinct approving authority, rechecks permissions, detects stale versions, and appends execution evidence. The registry entry is deliberately inactive.

The migration is registered as journal index 86. Staging replay succeeded and `supabase/tests/product_variant_record_change_adapter.sql` passed after the precision assertions were added; the staging registry confirms exactly one matching action and `is_active=false`, with authenticated-only RPC grants. This is not yet a complete user workflow: the current edit UI still performs a direct UPDATE, direct UPDATE privileges remain granted, and the central approval UI/snapshot-read resolver are not yet connected. Therefore the new adapter must not be activated and this checkpoint is not production-ready. No product/variant records were changed.


## Variant approval history reader and server actions (0156)

Migration `0156_product_variant_record_change_inbox.sql` adds a source-specific read endpoint for variant-edit requests. It requires active business membership plus `inventory.view`, limits the queue to the caller's business and the registered variant-edit domain/action, and shows only the requester's own items or items to a reviewer with sufficient read rank. Purchase-price fields are removed from both before/proposed snapshots unless the caller currently has `other.purchase_price`. The server layer now exposes typed request, list, decision and execution actions for this adapter. These functions are not yet wired into the product edit screen; the existing screen still uses its legacy direct-update path. Both new SQL regressions are included in the SQL security workflow. Migration 0156 and its inbox regression passed on staging; no product rows or approval requests were created.

## Direct database bypass verification

A read-only staging permission check confirms authenticated callers currently have `EXECUTE` on both `delete_unused_product_skus(uuid,uuid[])` and `import_catalogue_branch_stock(uuid,uuid,jsonb,boolean)`. Both are SECURITY DEFINER mutation functions. Direct authenticated UPDATE is also granted on `products` and `product_variants`. These three bypass classes must be routed through typed approved execution (or explicitly disabled only after replacement flows are ready). No product or inventory action is registered in `record_change_action_registry`. Staging catalogue/stock sync flags remain disabled; the broader catalogue authority SQL test expects sync enabled and therefore is not a valid staging fixture without setup.

## Current disposition

The first typed variant-edit action now exists but remains inactive; no catalogue action is active. Staging-only migrations 0137–0140 restored the existing Auraluxe size-authority guard and service-only size snapshot RPC; the rollback-only trigger test passed. The existing publication-only migration plus follow-up migration 20261202170000 were applied to staging, and the definition/privilege regression passed. The SQL security workflow now watches `supabase/migrations/**` and includes the publication outbox, variant adapter and variant inbox regressions. The two variant SQL tests passed on staging; CI confirmation for the latest branch head is still pending. No staging product, variant, size, stock, image, outbox event, or business permission data was changed; staging sync flags remain disabled. Production was read-only inspected and not changed; no production migration or deployment occurred.
