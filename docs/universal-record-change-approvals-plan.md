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
- Permission catalogue already defines create/edit/delete/view keys for sales, purchases, expenses, inventory, stock, customers, suppliers, staff, accounts and notebook.
- Business-scoped multi-role access is present in migrations 0074–0089 and the application has useCan() permission checks.
- Existing approvals are specialized (sale returns, inventory counts, HR leave/payroll, business archive), not a universal change workflow.
- Commerce documents, payments, stock movements, journal entries and several other event tables are immutable by design. These must remain append-only and be corrected via domain posting functions.
- Existing audit_logs are immutable, but ordinary row audit triggers alone do not implement a request/approval/execution lifecycle.

## Implementation sequence
1. Inventory every user-facing create/edit/delete path, backing server function/RPC, tenant table, immutable trigger, dependent record and existing approval workflow. Build a coverage matrix; do not claim a module covered until both UI and final database mutation path are enforced.
2. Add an additive, business-scoped change-request/policy/audit model with least-privilege grants, RLS, immutable decision history, stale-snapshot checks, separation of duties, and idempotent execution state.
3. Implement domain-specific execution adapters for each module. Financial/stock/payroll source entries use compensating records and existing posting engines; mutable master data uses approved before/after updates; dependent records use RESTRICT/explicit dependency handling.
4. Add a central approval inbox and request/review/history UI. Keep existing role and branch assignments unchanged; use explicit new permission keys and configurable authority thresholds.
5. Test every module with requester, approver, unauthorized user, cross-business user, cross-branch user, self-approval, stale request, duplicate approval, concurrent approval, closed period and rollback cases.
6. Stage migration and tests first; compare existing business/member/branch/financial/stock counts. Deploy only after full regression passes. No production schema or data changes from an unverified branch.

## Acceptance criteria
- Every user-creatable record type appears in the coverage matrix with a create/edit/delete or cancel/correct strategy.
- Every supported edit/delete action requires approved authority and a reason.
- Direct RPC/table/API bypass is rejected.
- Posted event/ledger records are never hard-deleted or mutated.
- The original and all subsequent versions/actions remain queryable in an immutable history view.
- No change can cross business or branch boundaries.
- Existing records, permissions, reports, stock, cash, bank and accounting balances remain unchanged until a valid approved correction is executed.
- New modules must register their mutation handlers and permission keys before their record type is exposed to users.
