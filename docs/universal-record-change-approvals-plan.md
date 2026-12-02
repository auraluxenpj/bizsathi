# Universal record change and deletion approvals

## Requirement
Every user-creatable record and entry in every BizSathi module must support an authorized correction or removal request, with authority approval before the action is executed. This is a global rule for existing and future modules, not only accounting vouchers.

## Non-negotiable invariants
- Preserve the original record, its identity, creator, creation time and complete change history.
- Posted financial, stock, payment, tax, payroll and other ledger-impacting entries are never physically deleted or overwritten. Correct them through source-linked reversal/correction/replacement operations that preserve accounting and stock evidence.
- Draft/unposted records may be edited or removed only through an approved, audited action.
- Approval must be enforced in the final server/database mutation path; hiding UI controls is not authorization.
- Requester and approver must be different identities for sensitive changes. Owner/master exceptions remain audited and cannot erase history.
- All decisions are business-scoped and retain branch scope where the source record is branch-scoped.
- Store reason, requested operation, immutable before snapshot, proposed after snapshot, requester, approver, decision timestamps, execution result and linked correction IDs.
- Reject stale requests if the source record changed after the request was submitted.
- Prevent duplicate execution and concurrent approval races with row/advisory locks and idempotency.
- Preserve existing RLS, role ceilings, member denials, branch memberships, closed-period protections and module-specific workflows.

## Existing foundation found
- The existing migration `0099_auraluxe_workspace_only_guard.sql` intentionally limits business role-rank and permission resolution to the canonical Auraluxe business ID; this approval work preserves that established access boundary and does not widen it. Rental remains a separate workspace scope. A future multi-business expansion requires its own authorization review and cross-business security tests.
- Rental workspaces are separately owned and authorized through `rental_memberships` (`owner`, `accountant`, `viewer`) and `rental_private` role helpers. Platform-owner developer access alone does not grant rental data access.

- Permission catalogue already defines create/edit/delete/view keys for sales, purchases, expenses, inventory, stock, customers, suppliers, staff, accounts and notebook.
- Business-scoped multi-role access is present in migrations 0074–0089 and the application has useCan() permission checks.
- Existing approvals are specialized (sale returns, inventory counts, HR leave/payroll, business archive), not a universal change workflow.
- Commerce documents, payments, stock movements, journal entries and several other event tables are immutable by design. These must remain append-only and be corrected via domain posting functions.
- Existing audit_logs are immutable, but ordinary row audit triggers alone do not implement a request/approval/execution lifecycle.

## Central model contract (database foundation in PR #294; domain handlers remain pending)

The common layer is an approval coordinator and immutable evidence ledger, not a generic row mutator.

- **Request envelope:** UUID, scope kind (`business` or `rental_workspace`), exactly one of `business_id` / `workspace_id`, optional `branch_id`, registered domain/action code, source record UUID, source version token, requested operation, reason, requester, status and idempotency key.
- **Immutable request evidence:** server-captured source snapshot and proposed change snapshot, each tagged with schema/version metadata. Snapshot access must be limited to authorized members of the same tenant scope; avoid exposing secrets, payment credentials or unrelated personal data.
- **Decision evidence:** append-only decision event with approve/reject/withdraw outcome, reviewer, timestamp, reason and request version. A mutable queue projection may cache current status, but it is not the audit source of truth.
- **Execution evidence:** append-only execution event with adapter code, source version before/after, result, linked reversal/replacement IDs, failure classification and idempotency token. A request is not complete until the domain adapter commits its source mutation and execution evidence in one database transaction.
- **Scope adapters:** business authorization uses existing membership/role/permission/branch functions; rental authorization uses `rental_private.is_member` / `rental_private.has_role` and `rental_memberships`. Never infer rental access from BizSathi business membership or platform-owner status.
- **Typed adapter registry:** each registered `(domain_code, action_code)` maps to a reviewed server/database function with a fixed typed payload schema, permission requirement, branch behavior, stale-version check and execution strategy. No client-supplied table name, column list, SQL fragment or generic JSON-to-row update.
- **Existing workflow bridge:** sale returns, inventory counts, HR leave/payroll and business archive retain their current execution authority. Central history references their native request IDs and decisions; do not create a second approval that can conflict with the original workflow.
- **Default lifecycle:** request → pending → approved/rejected → executing → executed/failed. Only the database transaction that performs the domain action can move an approved request to executed. Retry is permitted only with the same idempotency key and a verified no-duplicate posting outcome.
- **No self-approval:** requester cannot approve their own sensitive request. Privileged exceptions require an explicit policy, higher authority, reason and immutable exception event. Role ceilings and existing denials remain effective.

Before activating any handler, its typed API must be finalized against the exact source table, permission catalogue, RLS policies, dependencies, and posting engine. The existing `audit_logs` / `rental_audit_events` append-only contracts, storage cleanup, and specialized approval workflows must be reconciled per domain.

## Implemented checkpoint in PR #294

- The common append-only request, decision and execution evidence foundation is present with separate business and rental-workspace scope, branch-aware business records, least-privilege grants and database authority guards.
- The authenticated decision RPC serializes decisions by locking the request row. Direct authenticated evidence-table inserts remain revoked.
- The first typed domain adapter is the Contacts/parties module. It includes customer/supplier contact edits, soft deactivation and a separate customer credit-limit change action.
- The Contacts UI provides request submission, scoped history/inbox, independent approve/reject, execution and retry. The server `saveParty` path is create-only; the credit-limit editor submits a request.
- The party final-mutation bypass is closed in staging: authenticated UPDATE on `public.parties` is revoked, the old UPDATE policy is removed, and a transaction-bound private capability plus BEFORE UPDATE guard permits only the typed execution RPC.
- Evidence reads fail closed for any business domain without a domain-specific snapshot-read resolver; rental evidence reads additionally require active workspace membership.
- All five party registry actions remain inactive in staging. The UI has not been enabled for live users and no production migration has been applied.
- No generic table-name/JSON mutator exists. The first adapter is not universal coverage; other modules remain pending.

## Staging database validation (2026-12-02)

- Applied the approval foundation, decision/permission guards, party adapter, inbox/evidence-read protections, party update lockdown, and follow-on party credit-limit/action-guard fixes to the dedicated BizSathi staging project only.
- Executed `supabase/tests/universal_record_change_approval_foundation.sql` and `supabase/tests/party_record_change_adapter.sql` against staging. Both transaction-based test scripts completed without SQL errors and rolled back their synthetic fixtures and temporary action activation.
- The party regression covers kind-specific permission checks, snapshot/evidence read isolation, request idempotency, approved edit, consent preservation, stale-source rejection, deactivation permission requirements, soft deactivation and approved credit-limit change.
- Live inspection confirms the party request/list/execute/read-gate functions are SECURITY DEFINER with empty search paths, not executable by `anon`, and executable by `authenticated`. Authenticated direct UPDATE on `public.parties` is false; RLS remains enabled; the five party registry actions are inactive.
- Existing party tenant, permission, touch and audit triggers remain installed.
- The latest tested code commit `18ef99f` passed all three GitHub checks: application CI (unit/component tests, lint and production build), Cloudflare migration/package validation, and isolated SQL migration replay plus the Stage 1/2 security regression suite. The foundation and party SQL scripts were also rerun directly on staging after the fail-closed read-gate migration.

## Typed party adapter implementation (2026-12-02)

- Typed registrations: customer edit, supplier edit, customer soft deactivation, supplier soft deactivation and customer credit-limit edit.
- Request creation locks the source row, derives kind/action from the database row, captures a source snapshot/version, validates an allowlist and idempotency key, and enforces the kind-specific view and action permissions.
- Execution requires an approved decision, the approving actor, current authority/permission, and an unchanged source version. It uses a private transaction-bound capability so existing party triggers still run.
- WhatsApp consent fields and party identity/tenant/kind are excluded from the editable payload. Physical party deletion is never allowed.
- Contacts UI and the credit-limit editor are connected to the typed RPCs. CSV import previews and imports only new parties through the create-only server path; existing matches are skipped rather than directly updated.
- Detailed implementation evidence and release gates are in `docs/party-record-change-adapter-findings-2026-12-02.md`.

## Rental workspace adapter investigation (2026-12-02)

- Rental is a separate workspace tenant with owner/accountant/viewer roles resolved only through `rental_memberships` and `rental_private.has_role`.
- Staging confirms workspace-composite `ON DELETE RESTRICT` relationships across properties, units, tenants, agreements, charge rules, invoices, payments, deposits, expenses, loans, loan payments and meter readings.
- Rental audit triggers append before/after evidence. Payment, deposit, other-income and loan-payment records are append-oriented; invoice operations already use dedicated approval/payment RPCs.
- Direct mutable paths remain for properties, units, tenants, agreements, charge types/rules, meter readings and expenses. Agreement+unit occupancy updates and loan-payment+loan-schedule updates currently span multiple calls and must be made atomic before adapter activation.
- No rental actions are registered or active. The detailed dependency and mutation audit is in `docs/rental-record-change-adapter-findings-2026-12-02.md`.

## Deployment boundary (re-verified 2026-12-02)

- The production browser configuration in `.env.production` points to Supabase project `efcxhbyaazfvpbaxyvpu`. The connected project is active and its schema contains BizSathi's `businesses`, `business_memberships`, `products`, `parties`, commerce, HR, rental and branch tables. This is the correct BizSathi production database; it is distinct from `auraluxe-production`, which is the Auraluxe storefront database.
- The production database migration ledger currently ends at the pre-approval migrations; the four `record_change_*` evidence tables are absent. The approval foundation, party adapter, inbox/evidence-read hardening, party UPDATE lockdown, and credit-limit support migrations have been applied and exercised on `bizsathi-staging-auraluxe` only. The exact ordered migration list is maintained in the branch journal; do not assume the filename numbers are contiguous because concurrent reviewed checkpoints added follow-on migrations. No approval migration has been applied to production.
- The Cloudflare deployment workflow targets Worker `bizsathi-migration` and checks that the `SUPABASE_URL` secret name exists, but the Cloudflare Secrets API returns secret names rather than secret values. Therefore this workflow does not prove that the Worker server-side `SUPABASE_URL` value matches the verified production project. Add a non-secret runtime project-identity assertion or another controlled verification before releasing server code that depends on the new schema.
- A production schema inspection surfaced a critical Supabase security advisor finding: RLS is disabled on four tables in `bizsathi_prelaunch_archive` (`sku_cleanup_20261124_products`, `sku_cleanup_20261124_product_variants`, `sku_cleanup_20261124_stock_operations`, and `sku_cleanup_20261124_stock_movements`). These are archived data tables. Do not enable RLS blindly: first establish whether any legitimate readers need access and define the appropriate policies, then remediate in a separate reviewed change.
- This remains a partial implementation checkpoint, not the completed universal feature. The party adapter is tested in staging but its actions remain inactive. Rental and all other modules still need typed adapters, final-mutation guards, UI and regression coverage. Do not merge or production-deploy this PR until the full implementation gates pass.

## Next implementation unit: product catalogue
The product catalogue audit is recorded in the companion audit document. It spans products, variants, bulk catalogue import/upsert RPCs, Auraluxe publication/image/category updates, stock posting and the dependency-aware unused-SKU cleanup function. The next adapter must preserve the Auraluxe size master, stable catalogue serials, outbox sync, purchase-price permission and the existing cleanup audit/revalidation. Do not lock product/product_variant UPDATE or DELETE or activate a partial action until every listed path has a typed approved route.

## HR module audit (2026-12-02)

HR review found direct manager mutations on employee records, attendance, attendance policy, leave types, shifts, shift assignments and salary structures. Shift assignments also have a direct manager DELETE policy. Employee and HR records are linked by business/branch-scoped `ON DELETE RESTRICT` dependencies, so employee hard deletion is not viable.

Preserve existing leave review and leave-balance ledger triggers, delegated branch-manager override rules, and the payroll generation/approval/payment RPCs plus immutable approved payroll snapshots. HR leave balances and payroll entries must use append-only ledger/compensating operations. The detailed audit is in `docs/hr-record-change-adapter-findings-2026-12-02.md`; no HR actions are active.

## Bills and attachments audit (2026-12-02)

Bills use a business-scoped metadata table and a private tenant-prefixed storage bucket. Caption/date edits and metadata deletion are direct writes today. The delete path removes the metadata row before attempting storage cleanup and ignores cleanup errors; the approved design must preserve the metadata/audit tombstone and use idempotent cleanup after approval. The `business_notes` table referenced by old application functions is absent from staging, so notes support must be reconciled against production before an adapter is designed. See `docs/workspace-bills-record-change-adapter-findings-2026-12-02.md`.

## Implementation sequence
1. Inventory every user-facing create/edit/delete path, backing server function/RPC, tenant table, immutable trigger, dependent record and existing approval workflow. Build a coverage matrix; do not claim a module covered until both UI and final database mutation path are enforced.
2. Add an additive change-request/policy/audit model with mutually exclusive business or rental-workspace scope, optional branch scope for business records, least-privilege grants, RLS, immutable decision history, stale-snapshot checks, separation of duties, and idempotent execution state. (Foundation is present; continue hardening final mutation gates.)
3. Implement domain-specific execution adapters for each module. Financial/stock/payroll source entries use compensating records and existing posting engines; mutable master data uses approved before/after updates; dependent records use RESTRICT/explicit dependency handling.
4. Generalize the first Contacts-scoped request/review/history UI into a central approval inbox and history view. Keep existing role and branch assignments unchanged; use explicit permission keys and configurable authority thresholds.
5. Test every module with requester, approver, unauthorized user, cross-business user, cross-branch user, self-approval, stale request, duplicate approval, concurrent approval, closed period and rollback cases.
6. Stage migration and tests first; compare existing business/member/branch/financial/stock counts. Deploy only after full regression passes. No production schema or data changes from an unverified branch.

## Acceptance criteria
- Every user-creatable record type appears in the coverage matrix with a create/edit/delete or cancel/correct strategy.
- Every supported edit/delete action requires approved authority and a reason.
- Direct RPC/table/API bypass is rejected.
- Posted event/ledger records are never hard-deleted or mutated.
- The original and all subsequent versions/actions remain queryable in an immutable history view.
- No change can cross business, branch or rental-workspace boundaries.
- Existing records, permissions, reports, stock, cash, bank and accounting balances remain unchanged until a valid approved correction is executed.
- New modules must register their mutation handlers and permission keys before their record type is exposed to users.
