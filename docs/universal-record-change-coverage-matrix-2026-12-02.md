# Universal record-change approval coverage matrix

Updated: 2026-12-02

This matrix tracks the whole-application requirement: every user-creatable record and mutable entry must have an authorized, auditable change path. A domain is not complete merely because its UI hides a button. Final database enforcement, domain-specific execution, reviewer UX, and regression coverage are required before activation.

## Shared lifecycle

- Requester submits a typed action, reason, idempotency key, source version, and database-captured before snapshot.
- A different authorized reviewer records an immutable approve/reject decision.
- The approving authority executes through a typed domain adapter; the source mutation and execution evidence are transactionally linked.
- Stale, duplicate, cross-tenant, cross-branch, unauthorized, and self-approved requests fail closed.
- Draft/unposted records may be edited or deactivated only through approved handlers. Posted financial, stock, tax, payroll, payment, and ledger records require their source-specific reversal/replacement/compensating engine.
- Security-governance changes and isolated rental workspaces remain outside generic business-role execution.

## Domain status

| Domain | Audit / implementation status | Activation gate |
|---|---|---|
| Approval foundation | Append-only request, decision and execution evidence; typed registry; decision RPC; scoped RLS and permission guards implemented | Full module coverage and release tests |
| Customers / suppliers | Typed edit, soft-deactivation and credit-limit approval adapters; requester/reviewer UI and database guard implemented | Keep actions inactive until full release gate |
| Product variants | Typed edit adapter, source snapshot, reviewer inbox and requester-side form; SKU, stock, sizes, media and archival deliberately excluded | Product-wide final guards; replace/bridge legacy edit, import, category, publication, image and cleanup paths |
| Product publication | Publication-only outbox and separate sync semantics implemented | Reconcile both Auraluxe receiver paths and test cross-repository end-to-end |
| Quotations | Typed edit request, reviewer inbox, approve/reject and separate execution; conversion retains dedicated transition capability | Action inactive; isolated SQL replay and seeded end-to-end test must pass |
| Commerce documents / invoices | Existing posting engine and immutable document protections audited | Corrections only via source-specific returns/reversal/compensating workflows; complete coverage of all document kinds |
| Payments / receipts | Existing payment posting and reconciliation paths audited | No direct mutation; add typed correction adapters around domain posting rules |
| Payment accounts / movements | Account creation, opening balance, balance adjustments and transfers audited; all balance effects use journal/voucher postings and movement ledger | Preserve append-only movements; corrections via voucher reversal/replacement; audit payment-tag reassignment semantics |
| Accounting vouchers | Existing append-only voucher and reversal model retained | Extend approved reversal/replacement request UI and test all voucher kinds |
| Loyalty memberships / points | Sale-generated memberships, point events and redemptions audited as ledger events | Corrections through source-linked compensating events; never edit/delete posted points |
| Stock / inventory | Existing stock posting, count, receipt and movement ledgers retained | Typed source-specific corrections only; preserve quantity/valuation integrity |
| Cash counter | Open/in/out/close events are append-only, actor/session/branch-scoped | Correct via new compensating events; preserve original counter history and reviewer linkage |
| Rental workspace | Workspace-scoped audit completed; no actions active | Separate workspace_id handlers and membership guards; never infer access from business roles |
| HR / payroll | Audit completed; leave and payroll special workflows retained; no actions active | Employee/attendance/shift adapters; immutable approved payroll snapshots |
| Bills / storage / notes | Audit completed; no actions active | Tombstone + idempotent storage cleanup; resolve business_notes schema discrepancy before adapter |
| Fiscal periods | Existing close/reopen/lock lifecycle audited; period create path identified | Preserve accountant/admin/owner transitions; no generic deletion; test overlap and linked-document dependencies |
| Business settings | Production/staging checks confirm authenticated column UPDATE grants for currency, calendar, fiscal year, VAT and timezone; invoice-branding/QR update functions do not match current authenticated column grants | Per-field typed settings adapter, sensitive-change approval thresholds, QR storage cleanup |
| Business archive | Existing separate archive request/approval lifecycle | Keep dedicated lifecycle; do not route through generic record executor |
| Branch metadata | Read-only staging and production checks confirm authenticated branch metadata UPDATE is administrator-scoped; app currently exposes branch creation/access assignment but no ordinary metadata editor | Typed branch-metadata action, dependency checks and final database guard; branch access/membership changes remain privileged governance |
| Businesses, memberships, roles, platform ownership | Business identity update grants and admin policy identified; membership/ownership remain security-governance boundary | Separate privileged identity/settings and governance workflows; never route ownership or membership through generic executor |
| Remaining operational modules | Coverage still being inventoried | Audit each create/update/delete/cancel path and database privileges before marking complete |

## Release blockers

1. Finish source-path inventory for every remaining module and map every mutation to a typed handler or an explicitly retained domain workflow.
2. Implement database guards before relying on UI restrictions; no legacy direct mutation path may bypass approvals.
3. Complete reviewer inbox/decision/execution UX for each domain and preserve permission redaction.
4. Add source-specific integration tests for stale versions, self-approval, tenant/branch/workspace isolation, idempotency, concurrency, immutable evidence, and reversal linkage.
5. Run full migration replay, SQL security suite, unit/component tests, lint and production build on the final PR head.
6. Review production/staging migration parity and deployment target; do not apply approval migrations to the separate Auraluxe storefront project.
7. Keep all action registry entries inactive until the corresponding domain's release gates pass.

## Environment and release posture

- Staging project: BizSathi staging only.
- Production project: BizSathi production only; read-only inspection so far.
- Auraluxe storefront database is separate and must not receive BizSathi migrations.
- No production migration or Cloudflare deployment is authorized by this implementation branch.
- PR #294 remains draft and unmerged until universal coverage and release gates are complete.


## Additional mutation-path inventory — 2026-12-02

### Product and stock operations
- `setWebsitePublication` still updates `products.website_published` directly. It must be bridged to the publication-only event/approval path, with the existing Auraluxe outbox semantics preserved.
- `saveCatalogue` calls `save_catalogue_variant` and then separately posts opening stock via `post_stock_request`; this is a multi-step create flow, not a single atomic record edit. Preserve stock posting as a separate ledger event.
- `importCatalogueBranchStock` calls `import_catalogue_branch_stock`, which can change catalogue and reconcile branch quantities. It remains blocked from approval activation until catalogue edits are separated from stock postings and Sheet Master Qty ownership is resolved.
- `editVariant` still contains a direct authenticated UPDATE path even though the Products screen now uses the typed request. The legacy server function must be retired or database-guarded before product approval activation.
- `deleteUnusedProductSkus` invokes a physical-delete RPC; the database function rechecks eligibility and writes cleanup audit under lock, but it is not yet a typed authority-approved archival action. Preserve all foreign-key and history checks.
- Inventory count remains a dedicated lifecycle: create/update session, submit, and reviewer review are separate RPC transitions. Do not replace them with generic row edits; add authority-approved corrections around the count evidence where necessary.

### Business settings and governance
- VAT, invoice branding and payment QR each have separate direct settings update functions. They require typed field-level adapters and database guards, with stricter approval for VAT and payment destination changes. QR upload/removal requires durable cleanup handling.
- Business branches are created through a separate admin-gated insert; member invitations, role/status changes, branch access, per-member permissions, custom role templates and multi-role assignments all use dedicated governance RPCs. These are security-administration workflows, not ordinary record-change requests. Review their audit evidence, self-escalation and last-owner protections separately.
- Branch access/role changes must not be generalized to the record-change executor; keep current privileged functions and authorization checks until a dedicated governance review is complete.

These paths are not release-ready merely because a UI request workflow exists. The corresponding registry actions remain inactive until the legacy entry points are blocked at the database/server boundary and their tests pass.


### Notebook and bill gallery follow-up
- Notebook edit/delete are direct server-function mutations. Both BizSathi staging and production have no public.business_notes table, while historical migration 0021 is commented out because the table existed in an earlier schema. The existing notebook server functions therefore reference an absent relation in both inspected environments; reconcile this app/schema defect before adapter work. Adapter work is blocked until production schema and staging parity are reconciled; do not invent a replacement table or disable notebook access.
- Bill gallery metadata edits use column-level UPDATE grants; direct metadata DELETE is currently granted and RLS-authorized for uploader/admin in both production and staging. The delete function removes metadata before attempting private-object cleanup and ignores cleanup errors. A safe adapter needs an approved tombstone, durable idempotent cleanup outbox, retry state, and storage-object guards. No bill action is active.
- HR read-only checks in both production and staging confirm manager UPDATE policies across employee, attendance, attendance policy, salary structure and shift assignments, plus a manager DELETE policy for shift assignments. These are direct-mutation gaps. Leave review/balance and payroll posting remain specialized immutable domain workflows.



### Core accounting and commerce ledger verification
- Read-only production and staging checks confirm RLS enabled, SELECT-only RLS policies, and no authenticated table-level UPDATE/DELETE grants for accounting vouchers, commerce documents, commerce payments, cash-counter events, loyalty point events, loyalty redemptions and payment accounts. These ledgers are protected from ordinary direct mutation in both environments.
- Do not register generic edit/delete handlers for posted ledgers. Remaining coverage is domain correction-route testing (voucher reversal/replacement, sale return, payment refund/compensation, counter correction and loyalty compensation), idempotency/source linkage, branch/period authorization, and immutable history/reversal UI.



### Bill Gallery adapter status (implementation slice)
- Typed metadata edit approval is implemented: caption/date allowlist, before snapshot, optimistic source version, private execution capability, direct UPDATE revoked, independent decision, execution evidence and source-scoped inbox/UI.
- Direct metadata DELETE remains revoked. Deletion now uses a typed approval action, independent decision, retained tombstone and append-only execution evidence; normal gallery reads hide tombstoned rows.
- Approved deletion atomically queues a service-only cleanup outbox job. A cron-secret-protected server route claims leased jobs and removes objects through the Supabase Storage API, with retry/backoff and failure state. Authenticated clients cannot read or mutate the outbox.
- Migrations 0159–0161 applied to staging only; expanded isolated staging SQL regression passed, including tombstone and service-role queue-claim tests. App CI and SQL replay/security workflow must still pass on the final head. Production unchanged.



### HR employee lifecycle schema blocker
- Production and staging both lack seven employee lifecycle columns used by the current update server function and generated types. Repository migration `0072_hrm_employee_lifecycle_roles.sql` adds those columns but also changes payroll-generation and paid-date semantics; it is absent from both applied migration histories.
- Do not apply that migration as part of the generic approval work. Reconcile the schema/payroll contract and test the migration separately before building the HR employee adapter. Until then, avoid introducing an adapter that silently omits the lifecycle fields or writes nonexistent columns.
