# BizSathi simplified record permissions and clean-start plan

Status: implementation plan; no production changes authorised by this document.
Target: BizSathi only (production project ref `efcxhbyaazfvpbaxyvpu`). Never apply these changes to the separate Auraluxe storefront project.

## Product direction

Use the existing business-scoped role and permission system. Do not extend the universal approval workflow as the default path. Users with the relevant permission can edit or delete eligible records directly; keep the existing role ceiling, business/branch scope and audit evidence.

## Existing permission catalogue

`src/lib/permissions.ts` already defines independent `create`, `edit`, `delete` and `view` permission keys for sales, purchases, expenses, inventory, stock adjustments, customers, suppliers, staff, accounts and notebook, with separate HR and settings permissions. The database permission-denial constraint and role presets also include most of these CRUD keys.

This is a permission catalogue, not proof that every UI and final mutation path enforces it. Implementation must trace and test each screen -> server action -> RPC/trigger -> table/storage mutation.

## Mutation rules

1. **Draft/unposted operational records:** allow direct edit/delete only when the actor has the corresponding module permission and business/branch access. Validate the permission again at the final server/database mutation boundary, not only by hiding buttons.
2. **Posted or ledger-impacting records:** do not hard-delete or rewrite posted accounting vouchers, sales/payment ledger entries, cash-counter events, loyalty events, stock movements, stock operations or cost history. Use the existing source-specific return, reversal, void, adjustment or replacement workflow.
3. **Inventory master data:** preserve product, variant, size, SKU, barcode and existing Auraluxe size authority. Product edits must not silently alter stock or size mappings. Stock changes remain through existing posting/adjustment functions.
4. **Audit trail:** record actor, business, branch where relevant, operation, entity/table, entity ID, timestamp, reason where appropriate, and before/after values. Audit evidence is append-only and must survive operational reset. Avoid logging secrets or unnecessary sensitive payloads.
5. **Multi-role access:** effective permission is the union/role resolution already defined by the database resolver, constrained by explicit member denials and branch scope. Do not create a parallel role system.
6. **Rental and HR:** retain their separate workspace/role scopes and specialized lifecycle workflows. Do not force their records through generic commerce CRUD.
7. **Storage:** delete an object only after the corresponding metadata lifecycle is safely completed; make cleanup retryable and observable. Never remove product images during the clean start.

## Production clean-start preservation boundary

### Preserve
- Products, variants, sizes, SKUs, barcodes and product metadata.
- Stock balances as derived from the existing stock event history; stock operations, stock movements, inventory-count evidence and costing history.
- Auraluxe catalogue/stock sync identifiers, outboxes, cursors and sync evidence needed for correct future synchronization.
- Product image metadata and every object in the private `product-images` bucket.
- Auth users, business/workspace setup, branches, memberships, role assignments, member denials and permission catalogues.
- General audit logs, security/access evidence and dependency records required to interpret retained inventory history.
- Commerce source documents referenced by retained stock movements or other preserved records. Preserve their IDs and source links even if they are hidden from ordinary transaction lists.

### Reset candidates (only after dependency and backup verification)
- Unposted/draft sales and purchase documents that have no retained inventory or other protected dependencies.
- Non-ledger operational records expressly included in the clean-start scope.
- Rental operational data only after its full FK graph, workspace governance, audit retention and tenant/property/unit relationships are mapped. Preserve rental memberships and audit evidence unless a separate reviewed plan proves safe handling.
- Bill/receipt/expense attachments only when the corresponding metadata and business records are in the approved reset scope and an object-level recovery copy exists.

### Never truncate blindly
Do not use broad TRUNCATE/CASCADE or delete whole tables based on module names. Discover FK dependencies, triggers, storage references, sync references and audit relationships first. Produce a dry-run manifest with exact table counts and candidate row IDs, then recheck immediately before a transaction.

## Mandatory recovery gate

Before any production delete:
1. Establish a database backup or independently restorable clone and verify its project identity and restore path.
2. Export/copy Storage objects separately. Supabase database backups do not include Storage object bytes; a database backup alone is insufficient to recover product images or attachments.
3. Verify the backup contains the protected catalogue, inventory history, user/business configuration and the relevant object files.
4. Record a pre-reset baseline and obtain a successful restore/read-back check in a separate environment.
5. If any of these checks cannot be completed, stop before production mutation.

## Known constraints from read-only inspection (2026-12-02)
- Production catalogue baseline: 399 products and 399 variants.
- Stock operations and stock movements: 398 each.
- Inventory cost events: 400; cost positions and opening-cost approvals: 398 each.
- Auraluxe catalogue sync history: 7,746 rows.
- Product image bucket: 6 objects at inspection time.
- Commerce documents have child references from stock movements and other commerce/loyalty/quotation/return records. Source documents required by stock history must remain.
- Rental records have a broad restrictive-FK dependency graph.
- Four legacy tables in `bizsathi_prelaunch_archive` were observed with RLS disabled. Treat as a separate security remediation; do not blindly enable RLS without a policy/access design.

Counts are a dated baseline, not constants. Recompute before any reset.

## Delivery sequence

1. Map current permission enforcement for each mutable record family; identify UI-only controls and missing final mutation checks.
2. Implement direct edit/delete for eligible unposted records using existing permission keys and immutable audit logging.
3. Add tests for allowed/denied role, member denial, cross-business access, cross-branch access, stale IDs, and audit before/after evidence.
4. Preserve specialized reversal/return/stock workflows and ensure posted ledgers reject generic edit/delete.
5. Build and test a dry-run reset manifest; do not execute production deletes until the recovery gate passes.
6. Deploy the permission changes only after CI, SQL replay/security tests, staging functional tests and production configuration identity checks pass.
7. Re-run production read-only checks after deployment and confirm inventory, images, sync state and audit history remain unchanged.

## Out of scope
- Universal approval inboxes for routine edits/deletes.
- Any reset of product, variant, size, SKU, barcode, stock, costing, Auraluxe sync, account, business, branch, role, membership, or audit history.
- Any change to the separate Auraluxe storefront database.


## Implementation status update (2026-12-03)

- Additive permission/audit migrations 0165–0172 have been applied to BizSathi staging and production. They add HR audit coverage, align HR/catalogue/party/settings RLS with existing multi-role permissions, preserve specialized lifecycle protections, and add bill-gallery metadata audit logging.
- The bill-gallery delete handler now checks private Storage deletion and retains metadata when object deletion fails so the user can retry. No asynchronous cleanup queue exists yet.
- PR #301 remains open/draft for the associated UI/server-function changes. CI is running; no merge or Cloudflare deployment has occurred.
- Production reset remains blocked: the BizSathi Supabase organization is Free tier, and no database export/restore verification or separate product-image object export has been completed. Do not delete operational records until both backups are verified.


## Merge and deployment update (2026-12-03)

- PR #301 was merged to `main` as commit `2a1c374fdf5dc01c62e7eeaa925e365606d714b5`.
- Cloudflare Workers Builds detected the `main` push, built and deployed Worker `bizsathi-migration` successfully. Build `5c06400c-f782-4586-9f79-ff78d7346d05` completed with `build_outcome=success`; deployment `6424149b-ddd0-4629-90df-984fed3ce87c` routes 100% traffic to version `62b6ca74-5254-4d2a-82e0-f1bf1a7a94ba`.
- Cloudflare build configuration points `VITE_SUPABASE_URL` at BizSathi production project `efcxhbyaazfvpbaxyvpu`. Existing runtime secret bindings were not changed.
- The isolated local SQL security workflow was cancelled during local Supabase stack startup; its repository-wide SQL replay/security tests did not run. The relevant migrations were smoke-tested against staging in rollback transactions and applied to staging and production; production metadata was read back.
- No production operational records were reset. The clean-start remains blocked pending an independently restorable database export and a separate copy of Storage objects.

- Final production release was then confirmed by GitHub Actions run #221 (`Deploy Sutra to Cloudflare`) and CI run #2532, both successful. The deployment workflow verified all existing secret bindings and completed its production dashboard smoke test. Cloudflare's latest deployment is `0b475d46-0d0b-41cf-9df2-6250c0770b56`, routing 100% to Worker version `d68b6765-f1c3-4ef0-b774-61f7930916f8`; the 10 existing runtime bindings, compatibility date and flags remain present/unchanged.

- Post-deployment read-only preservation check: products 399; variants 399; stock operations 398; stock movements 398; inventory cost events 400; cost positions 398; opening-cost approvals 398; private `product-images` Storage objects 6. These match the pre-change baseline; no operational reset or inventory/media mutation occurred.


## Final permission/audit hardening update (2026-12-03)

- PR #302 merged as `4a48e7201bd2ea88943cb332066c52b69c59dd8e` after all CI, Cloudflare migration validation, full migration replay, and Stage 1/2 SQL security regression tests passed.
- Migrations 0173–0178 are applied to BizSathi staging and production. Client roles have no TRUNCATE privilege on any current public table, and the `postgres` migration-owner default ACL no longer grants TRUNCATE on future public tables.
- Rental workspace metadata and WhatsApp reminder settings now have before/after audit events for their permitted mutations. The WhatsApp settings feature remains dormant; reminders were not enabled.
- Default accountant access no longer includes direct private employee-directory reads. The restricted payroll employee projection remains available under payroll permissions.
- Production post-merge read-back: zero public tables with anon/authenticated TRUNCATE, zero unsafe postgres default TRUNCATE ACL entries, and zero default accountant-role grants of `hr.employees.view`.
- Inventory preservation remains verified; no operational records have been reset.

## Clean-start gate still outstanding

- The reset itself remains intentionally unexecuted. BizSathi is on the Supabase Free plan, and no independently restorable database export or separate export of the six product-image objects has been verified.
- Before reset: create and verify a database dump/restore path and export/verify Storage object bytes plus metadata. Then review the final FK/dependency deletion order and perform the reset in a controlled transaction or staged batches with a restore checkpoint.
- Preserve products, variants, sizes, SKUs, barcodes, stock balances/movements/costing history, product images, users, businesses, branches, roles, memberships, security/audit logs, and source documents needed for inventory provenance.


## Product-direction correction — authority-approved record corrections

This section supersedes the earlier statements above that universal approval is out of scope or that routine record edits/deletes should proceed directly.

The user's explicit requirement is an authority-approved correction workflow across **all user-creatable records and entries in every BizSathi module**, not only financial vouchers. The existing role/permission system remains the authority for who may create, request, review and view records; this workflow adds approval of the requested correction and must not create a parallel role system.

### Required lifecycle

1. A creator or other permitted member submits an edit, cancel or delete request with a mandatory reason. The request captures the target business, branch/workspace, module, record type, record ID, operation, requester, timestamp, linked/dependent record references, and a minimal before/after snapshot or proposed patch.
2. The request remains pending and does not mutate the source record, stock, accounting, payment, payroll, rental or other operational state.
3. A separately authorized approver reviews it. Self-approval is prohibited. Approval/rejection records the reviewer, timestamp and decision reason. Rejection leaves the source record unchanged.
4. Approval invokes the record-family-specific mutation handler inside one transaction. The handler rechecks tenant/branch scope, requester and reviewer authority, current record version/state, dependencies and idempotency. Stale requests must fail safely and require resubmission.
5. Every request, decision and applied change is append-only audited. Before/after evidence and linked records must remain available after operational clean-start/reset.
6. Posted or ledger-impacting records are never generically rewritten or hard-deleted. Their approved correction request must route to the existing domain-specific reversal, return, void, adjustment or replacement operation. Preserve original source evidence and its links.
7. Draft/unposted records may be changed only through an approved, allowlisted record-family handler. Hard deletion is allowed only where the domain's dependency and retention rules explicitly permit it; otherwise use cancellation/soft-delete.

### Coverage and implementation constraints

- Scope: all user-creatable record families across sales, quotations, purchases, expenses, inventory master data, stock operations, parties, staff, accounts, notebook, HR, rental/property, vehicle management, and future modules.
- The workflow must be business-scoped and branch/workspace-scoped where the source record is scoped. Reuse effective multi-role permissions and explicit member denials.
- Do not expose arbitrary table names, SQL fragments or unrestricted JSON patches to clients. Use a server-side allowlist and a dedicated handler for each record family.
- Do not infer that a module CRUD permission alone grants approval authority. Approval capability must be separately explicit and configurable through the existing authority/role model.
- Keep specialized workflows (for example sale returns, payroll approval, rental lifecycle and accounting reversal) as the execution mechanism; the common queue may orchestrate them but must not bypass them.
- No production schema/data changes or deployment are authorized by this documentation update.

### Delivery sequence

1. Inventory every user-creatable record family and map UI → server function → RPC → RLS/grants/triggers → dependencies and current lifecycle.
2. Define the shared request/decision/audit contract and permission model; add isolated SQL tests for self-approval, unauthorized approver, tenant/branch isolation, stale snapshots, duplicate retries and rejection no-op.
3. Implement the common queue and approval UI/API, then integrate each record family through explicit handlers. Track coverage in a checked-in matrix; do not claim universal coverage while any family remains unmapped.
4. Add immutability tests proving posted financial, payment, stock, costing, payroll and loyalty evidence cannot be directly edited/deleted.
5. Keep release blocked until the matrix is complete, CI and isolated SQL security tests pass, and staging end-to-end tests verify each lifecycle. No production deployment until separately approved.
