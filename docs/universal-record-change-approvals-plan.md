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

- Additive immutable evidence tables exist in the branch migration: action registry, request envelopes, decision events, and execution events.
- Business and rental scope are mutually exclusive; rental remains isolated to rental workspace roles. Business requests retain optional branch scope.
- Evidence tables have RLS, least-privilege grants, append-only triggers, tenant-aware read policies, and database authority guards.
- A scoped `decide_record_change_request` SECURITY DEFINER RPC is added in the branch. It requires an authenticated actor, serializes decisions by locking the request row, appends the decision, and leaves separation-of-duties/authority checks to the database trigger. Direct authenticated table inserts remain revoked.
- SQL regression coverage now exercises the decision RPC, anonymous denial, self-approval rejection, single-final-decision behavior, and immutable request evidence.
- No domain action is active. A first typed party adapter is implemented in migration 0147_parties_record_change_adapter.sql, but its four customer/supplier edit/deactivation registry entries remain inactive until the UI is connected. There is still no generic table mutator, central request/review/history UI, or full module coverage. The feature is not complete.

## Staging database validation (2026-12-02)

- Applied migrations `universal_record_change_approval_foundation`, `record_change_decision_rpc`, and `record_change_action_permission_guards` to the dedicated `bizsathi-staging-auraluxe` Supabase project only.
- Executed `supabase/tests/universal_record_change_approval_foundation.sql` against that staging database; the transaction completed and rolled back successfully.
- Verified all four evidence tables exist with RLS enabled; authenticated direct INSERT on request/decision tables is denied; authenticated execution of the decision RPC is allowed; anonymous execution is denied; the action registry is empty (no module handlers enabled).
- Function inspection confirmed the decision RPC uses an empty search path, is not executable by `anon`, and is executable by `authenticated`; trigger guard functions are not executable by either API role.
- Supabase security advisors did not flag the new trigger guard functions. The decision RPC is surfaced as an authenticated SECURITY DEFINER RPC (expected for this privileged append-only insert endpoint, but it remains an explicit review item); the advisor also reports the registry as RLS-enabled with no policy, which is intentional while it is service-managed and not client-readable.
- The isolated GitHub SQL security, application CI, and Cloudflare package-validation workflows passed for the current PR head.

## Typed party adapter implementation (2026-12-02)

- Added migration 0147_parties_record_change_adapter.sql with four inactive typed registry actions: customer edit, supplier edit, customer deactivation and supplier deactivation.
- The request RPC captures its source snapshot from public.parties inside the database, binds the action and permission to the stored party kind, validates a strict allowlist of editable contact fields (including a dedicated customer credit-limit action), and requires a reason and idempotency key.
- The execution RPC requires an approved decision, requires the approving authority to execute, rechecks permission and authority, locks the source row, rejects stale updated_at versions, and records immutable execution evidence.
- Delete is a soft deactivation (is_active=false), never a physical delete. Party kind and WhatsApp marketing consent/timestamps are not writable through this adapter. Customer credit-limit changes use a separate typed approval action.
- Approval review permits an independent reviewer with equal or higher authority rank (minimum rank 80) and the registered permission. This supports owner-to-owner review without allowing self-approval.
- Applied migration 0147 to isolated BizSathi staging. The SQL regression test supabase/tests/party_record_change_adapter.sql passed for idempotent request replay, approved edit, consent-field preservation, stale-source rejection and approved soft deactivation. All fixtures and action activation were rolled back.
- The Contacts UI now submits edits and deactivation requests through the typed RPCs, displays request history, and lets an independent owner/admin approve, reject, execute, or retry an approved execution. The saveParty server function is create-only. However, the underlying parties_edit RLS policy and authenticated UPDATE grant still permit a direct PostgREST update, and saveCreditLimit remains a separate direct update path. This is a known final-mutation bypass: keep all four party registry actions inactive until those paths are migrated/guarded. No registry entry was activated after the test, and no production schema or data was changed.
## Deployment boundary (re-verified 2026-12-02)

- The production browser configuration in `.env.production` points to Supabase project `efcxhbyaazfvpbaxyvpu`. The connected project is active and its schema contains BizSathi's `businesses`, `business_memberships`, `products`, `parties`, commerce, HR, rental and branch tables. This is the correct BizSathi production database; it is distinct from `auraluxe-production`, which is the Auraluxe storefront database.
- The production database migration ledger currently ends at the pre-approval migrations; the four `record_change_*` evidence tables are absent. The approval foundation, party adapter, inbox/evidence-read hardening, party UPDATE lockdown, and credit-limit support migrations have been applied and exercised on `bizsathi-staging-auraluxe` only. The exact ordered migration list is maintained in the branch journal; do not assume the filename numbers are contiguous because concurrent reviewed checkpoints added follow-on migrations. No approval migration has been applied to production.
- The Cloudflare deployment workflow targets Worker `bizsathi-migration` and checks that the `SUPABASE_URL` secret name exists, but the Cloudflare Secrets API returns secret names rather than secret values. Therefore this workflow does not prove that the Worker server-side `SUPABASE_URL` value matches the verified production project. Add a non-secret runtime project-identity assertion or another controlled verification before releasing server code that depends on the new schema.
- A production schema inspection surfaced a critical Supabase security advisor finding: RLS is disabled on four tables in `bizsathi_prelaunch_archive` (`sku_cleanup_20261124_products`, `sku_cleanup_20261124_product_variants`, `sku_cleanup_20261124_stock_operations`, and `sku_cleanup_20261124_stock_movements`). These are archived data tables. Do not enable RLS blindly: first establish whether any legitimate readers need access and define the appropriate policies, then remediate in a separate reviewed change.
- This checkpoint remains a foundation only: there are no active domain actions and no full module coverage. The party module's authenticated direct-update bypass is now closed in staging and the branch; its registry actions remain inactive until the release is reviewed and the app is deployed. Other modules still need their typed adapters and UI coverage. Do not merge or production-deploy this PR until those are implemented and tested.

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
