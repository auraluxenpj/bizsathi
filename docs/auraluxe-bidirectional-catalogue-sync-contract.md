# AURALUXE ↔ BizSathi sync ownership contract

Status: explicit field ownership. Routine sync must not transfer authority implicitly.

## Source-of-truth matrix

| Data | Authority | Permitted sync direction |
| --- | --- | --- |
| Product size lists / catalogue sizes | AURALUXE | AURALUXE → BizSathi only |
| Operational product and variant fields (name, category, variant label, model code, SKU, barcode, unit, prices, MRP, wholesale price, reorder level, notes) | BizSathi | BizSathi → AURALUXE only |
| Publication state for already-mapped products | Mirrored state | BizSathi ↔ AURALUXE, publication-only events |
| Stock quantities and movement history | BizSathi | BizSathi → AURALUXE only |
| Website-only merchandising and storefront presentation | AURALUXE | AURALUXE only |

SKU is an immutable identity key. A sync may not rewrite, regenerate, or infer a SKU. Product and variant mappings must be exact and unambiguous.

## Size authority

- The authenticated AURALUXE size feed is the only permitted writer of `products.catalogue_sizes` in BizSathi.
- The size pull matches products by immutable `auraluxe_product_id`, not by product name or SKU.
- The complete snapshot must contain every mapped product exactly once. Unknown, duplicate, or incomplete snapshots are rejected.
- BizSathi forms, CSV imports, Google Sheets imports, and catalogue updates cannot create, clear, reorder, or overwrite AURALUXE-managed sizes.
- Size synchronization changes only `catalogue_sizes`; it must not modify product/variant records, SKU, barcode, prices, stock, or transaction history.
- The existing database guard and service-only `apply_auraluxe_product_sizes` RPC enforce this boundary.

## BizSathi-owned operational catalogue

- BizSathi is authoritative for operational product and variant data listed in the matrix.
- Outbound catalogue events project those fields to AURALUXE.
- An inbound AURALUXE catalogue write must not overwrite BizSathi-owned fields. The legacy inbound catalogue endpoint remains rejected (HTTP 410); do not re-enable it as a shortcut.
- Google Sheets is not an alternative master for product fields. A Sheet comparison may be read-only; it must not generate updates to BizSathi-owned fields or alter SKU identity.
- New product/variant creation is a separate reviewed workflow. A comparison or sync must not silently insert, deactivate, or remap records.

## Publication-only two-way sync

- Publish/unpublish changes for already-mapped products may be mirrored in both directions.
- Publication changes use dedicated publication-only events and receiver operations.
- A publication event must not update product details, size lists, prices, stock, or transaction history.
- Origin markers prevent mirrored updates from echoing back into a second event.
- Unknown or conflicting mappings are rejected and remain visible for retry/review.
- Routine catalogue, price, size, stock, or product-detail sync must never change publication state as a side effect.

## Inventory and receipt rules

- BizSathi remains the sole inventory ledger and quantity authority.
- Stock movements flow BizSathi → AURALUXE only. Website sales/returns must be recorded through the approved BizSathi inventory transaction protocol; the website must not independently overwrite BizSathi balances.
- The Google Sheets `Stock In` tab is for new receipt lines only. Each line requires a unique immutable Receipt ID, an existing active SKU, and a positive whole quantity.
- Receipt posting is administrator-triggered, idempotent, append-only, and branch-bound. Replaying an identical Receipt ID adds no stock; changing an already-posted receipt is rejected.
- Master Qty / opening baseline must not be re-imported. The prior read-only audit found the existing opening quantities already represented in the legacy adjustment ledger at aggregate level; any per-SKU reconciliation must be read-only first and separately approved.
- Never reuse legacy absolute-quantity imports or website sync as an opening-stock correction mechanism.

## Security and release controls

- Service-to-service endpoints require the existing shared sync secret. Service-role credentials remain server-only.
- The receiving database verifies service role, tenant identity, complete snapshots, and exact mappings.
- No production sync, stock movement, migration, or integration activation is implied by a code merge.
- Before any stock-affecting action, verify current live balances and branch binding, preview exact rows, and require explicit approval of that operation.
