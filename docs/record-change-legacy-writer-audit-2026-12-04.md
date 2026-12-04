# Record-change legacy writer audit — 2026-12-04

This audit is based on the tracked application source and migration history. It identifies why the new approval RPCs remain disabled until the UI and every writer are migrated.

## Parties (customers and suppliers)

- `src/components/contacts.tsx` edits existing customers/suppliers through `saveParty`.
- `src/lib/inventory.functions.ts::saveParty` currently calls Supabase `parties.update(...)` directly for an existing `id`; the server function checks `customers.edit` or `suppliers.edit`, but it does not create an approval request.
- `src/components/party-import.tsx` also calls `saveParty`; bulk import/update is therefore another writer that must be reviewed and either routed through an approval batch workflow or restricted to create-only for existing parties.
- `src/lib/sales-cash-flow.functions.ts::saveCreditLimit` updates `parties.credit_limit` directly after an admin-role check. It must be routed through the dedicated credit-limit request action.
- Historical migrations define direct party UPDATE policies and a `perm_party` trigger. A blanket trigger that blocks all direct updates cannot be installed until the server functions, imports, admin workflows and any service-role writers have been migrated.

## Quotations

- `src/components/quotations.tsx` edits existing quotations using `saveQuotation`.
- `src/lib/sales-cash-flow.functions.ts::saveQuotation` calls the existing `save_quotation` RPC, which updates existing quotation rows after a revision check.
- `convertQuotation` calls the separate `convert_quotation` RPC. Conversion is a distinct protected business operation and must continue to work without being mistaken for an ordinary edit.
- The new approval adapter must be wired into the edit form with a reason field and a pending-request state. An independent authorized reviewer then approves/rejects, and only the approving authority executes the approved edit. Conversion must remain on its existing dedicated flow.

## Release gate

- Keep all party and quotation action registry rows inactive.
- Do not install global party or quotation UPDATE guards yet.
- Do not deploy the adapter migration to staging or production until the application screens, imports, server functions, and non-UI writers have been migrated and tested end-to-end.
- The current isolated SQL suite passes migration replay and the adapter-inactive guards. This proves safe schema replay and the disabled-state boundary; it does not prove the UI has been migrated or that these actions are ready for production.
