# BizSathi authority-approved correction coverage matrix

Status: discovery baseline for PR #316; no source mutations have been enabled by this document.
Requirement: every user-creatable record family must use an authority-approved edit/cancel/delete request. The queue must delegate to a domain-specific handler; it must never mutate arbitrary tables.

## Coverage rules

- **Not audited** means the complete UI → server function → RPC → RLS/grant/trigger → dependency path has not yet been proven.
- **Specialized** means a lifecycle exists (return, reversal, adjustment, payroll/leave approval, rental lifecycle, etc.); the shared workflow must call it rather than bypass it.
- A record family is complete only when request, separate approval, rejection no-op, idempotent application, audit snapshots, tenant/branch isolation, stale-state rejection and posted-record immutability tests pass.

| Module / record family | Known source tables / lifecycle | Correction route | Discovery status |
|---|---|---|---|
| Sales & purchase documents | `commerce_documents`; immutable posting, stock and payment dependencies | Draft-only approved correction handler; confirmed documents use return/reversal/void or replacement rules | Specialized; full draft lifecycle not yet mapped |
| Payments / refunds | `commerce_payments`, payment-account movements | No generic update/delete; approved source-specific refund/reversal correction | Immutable ledger; map all workflows |
| Cash counter | `cash_counter_events` | Append-only compensating event / controlled close correction | Specialized; map |
| Quotations | `quotations`; conversion locks source and creates commerce document | Approved edit/cancel before conversion; converted quote uses linked replacement workflow | Existing permission/audit controls; approval integration not mapped |
| Products / variants / categories | `products`, `product_variants`, category records | Approved allowlisted master-data patch; never alter stock, size authority, SKU identity or sync evidence implicitly | Existing edit permission enforcement; approval integration not mapped |
| Stock operations / movements / counts | `stock_operations`, `stock_movements`, `commerce_stock_movements`, inventory-count batches | No generic mutation; approved stock adjustment / count reconciliation / transfer reversal | Specialized append-only; map all paths |
| Customers / suppliers | `parties` | Approved edit/cancel/delete only when no protected references; otherwise archive/deactivate | Existing permission enforcement; dependency rules not fully mapped |
| Income / expenses / accounting | `accounting_vouchers`, `commerce_journal_entries`, `expense_receipts` | Draft receipt review lifecycle; posted vouchers via approved reversal/replacement | Posted voucher immutability verified; receipt/storage lifecycle specialized |
| Payment accounts | `payment_accounts`, account movements | Approved metadata correction; balance changes through controlled transfer/adjustment vouchers | Specialized financial ledger; map |
| HR / people | `hr_employee_records`, `hr_employee_drafts`, attendance, leave, payroll tables | HR-specific approved lifecycle; payroll/leave ledgers remain append-only | Existing leave/payroll approvals and audit coverage; full inventory pending |
| Rental / property | `rental_workspaces`, rental properties/units/tenants/leases/receipts/deposits/loans | Rental-workspace-scoped approved handlers; preserve rental audit and financial dependencies | Separate workspace role system and audit schema; not mapped end-to-end |
| Notebook / business notes | Historical notebook migration exists; deployed table availability must be verified | Approved edit/cancel/delete with audit; no assumed table until deployed schema verified | Deployed table presence historically inconsistent; verify first |
| Vehicle management | `vehicle_records`, `vehicle_drivers`, `vehicle_activity_logs`, `vehicle_loans`, `vehicle_loan_payments` | Approved corrections; accounting-linked activity must use voucher reversal/replacement | New PR #316 tables append-only; workflow not implemented |
| Attachments / bill gallery / receipts | `business_bills`, `expense_receipts`, private Storage objects | Approved metadata lifecycle plus retryable object cleanup; never orphan or delete object before safe metadata transition | Audit and storage handling partly implemented; full dependency tests pending |
| Storefront / website orders and sync records | Website orders, reservations, returns, outboxes, acknowledgements and sync cursors | Use source-specific order/return and sync-compensation flows; no generic deletion | Specialized cross-system dependencies; map |

## Next implementation sequence

1. Finish table/function/RLS/dependency discovery for each row and identify additional user-creatable record families not yet listed.
2. Define approval authority separately from create/edit/delete authority, reusing business membership, multi-role resolution, member denials and the rental workspace's separate scope.
3. Build the append-only request/decision queue with reason, requester/reviewer, before/proposed-after evidence, linked IDs, record version, timestamps and idempotency key.
4. Implement allowlisted per-family apply handlers in small tested slices. A request cannot be marked applied unless its handler succeeds in the same transaction.
5. Add isolated SQL tests for requester/approver separation, role denial, cross-tenant and cross-branch access, stale records, duplicate retries, rejection no-op, dependency protection and immutable ledgers.
6. Keep PR #316 draft and production untouched until all record families are covered and all CI, SQL replay/security and staging functional checks pass.

## Non-negotiable protections

- No arbitrary client-supplied table names, SQL fragments or unrestricted JSON patches.
- No self-approval.
- Pending/rejected requests never change source records.
- No generic UPDATE/DELETE on posted vouchers, payments, cash events, stock movements, cost history, payroll or loyalty evidence.
- Every applied change preserves append-only audit evidence and source/dependency links.
- No production migration or deployment without separate release approval.


## Code-path evidence from the first implementation audit

This section records verified paths inspected on `feature/vehicle-management`; it is not a declaration of universal coverage.

| Record family | Verified implementation evidence | Implication for shared workflow |
|---|---|---|
| Sale returns | `drizzle/migrations/0069_sale_return_approval_queue.sql` defines `request_sale_return` and `review_sale_return_request`; `src/lib/return-requests.functions.ts` exposes authenticated request/review server functions. Requests reserve return quantities; posting happens only on approval. | Preserve this specialized lifecycle. Reuse its business/branch checks, requester/reviewer separation and posting path; do not replace with generic document edits. |
| Business archive | `drizzle/migrations/0058_business_archive_approval_workflow.sql` defines request/list/review RPCs and restricts review to the platform Master Owner. | Keep this as a separate platform-level workflow; it is not a business-scoped record correction permission. |
| Rental/property | `src/lib/rental.functions.ts` uses `rental_memberships` and workspace IDs. `drizzle/migrations/0136_rental_column_and_actor_guards.sql` grants column-limited UPDATE to authenticated users on multiple rental tables. | The shared queue must support a distinct rental-workspace authority boundary and route through rental-specific handlers; business membership alone is insufficient. |
| Expense receipts | `drizzle/migrations/0020_expense_receipts.sql` and `supabase/tests/expense_receipts.sql` enforce accountant review RPCs, prohibit arbitrary status/AI extraction edits and prohibit deletion. | Treat receipt review and attachment retention as specialized; no generic update/delete path. |
| Bill gallery | `src/lib/workspace.functions.ts` removes the private Storage object before deleting `business_bills` metadata; `drizzle/migrations/0170_business_bills_audit_trail.sql` audits metadata changes but does not delete Storage objects. | Approval application must handle storage cleanup as a recoverable, ordered side effect; never delete metadata while object removal fails. |
| Products, variants and parties | Existing audit documentation and migration 0169 align UPDATE RLS with `inventory.edit` and party-specific edit permissions; no delete policy was added due to transaction/inventory references. | Map exact UI/server write functions and dependency checks before adding approval handlers; do not add generic delete. |

### First-audit gaps still open

- The sale-return SQL function body and tests need a complete review for self-approval, idempotency, decision immutability and stale-state handling before it is accepted as a reusable reference.
- Rental tables need a per-table inventory of insert/update/delete RPCs, RLS policies, audit triggers, lifecycle transitions and financial dependencies.
- The full products/variants/parties, quotations, stock, HR/payroll, payment-account, storefront/sync and vehicle call chains remain unverified.
- The shared request/decision schema and approval-authority permission have not been implemented. No record family should be marked complete until its request, reject-no-op, separate approval, apply transaction and security tests pass.
