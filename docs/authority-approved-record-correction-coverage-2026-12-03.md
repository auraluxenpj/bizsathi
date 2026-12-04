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


## Second-pass UI/server/database path findings

| Record family | Verified write path | Current behavior / risk | Required approval integration |
|---|---|---|---|
| Quotations | `src/components/quotations.tsx` → `src/lib/sales-cash-flow.functions.ts:saveQuotation` → `public.save_quotation(jsonb)` in migration 0026 | Uses a revision check and locks converted quotations; conversion links a sale and is idempotent. Updates currently apply directly through the RPC. | Route edits and pre-conversion cancellation through approval requests; preserve revision checks and converted-document lock. Conversion remains its own domain action. |
| Product variants | `src/lib/inventory.functions.ts:editVariant` → direct `product_variants.update`; catalogue import uses `save_catalogue_variant` | Direct metadata/price edits are allowed under `inventory.edit`. AURALUXE owns product sizes; the existing function explicitly avoids writing `catalogue_sizes`. | Approved allowlisted field changes; protect size-master ownership, SKU identity, cost permission, sync and stock dependencies. |
| Website publication | `src/lib/inventory.functions.ts:setWebsitePublication` → direct `products.update(website_published)` | Direct publication toggle under `inventory.edit`; this is a cross-system storefront state. | Approval request must capture intended publication state and apply via a dedicated handler that preserves sync/outbox behavior. |
| Business notes | `src/lib/workspace.functions.ts:saveNote/deleteNote` → direct `business_notes` UPDATE/DELETE | Notes can be edited and deleted directly; no shared approval queue currently wraps these operations. | Include notes in universal correction coverage, with ownership/authority checks and before/after snapshots. |
| Bill gallery | `src/lib/workspace.functions.ts:saveBillMeta/deleteBill` → direct metadata UPDATE/DELETE plus Storage removal | Metadata edits and deletion are direct. Delete removes the private object first; if metadata deletion then fails, the object is already gone and retry is required. | Request/approve metadata changes separately; for deletion use a recoverable staged cleanup/outbox so approval and storage failure cannot leave an ambiguous half-complete state. |
| Rental master data | `src/lib/rental.functions.ts:saveRentalProperty/saveRentalUnit/saveRentalTenant` and other save handlers → direct table INSERT/UPDATE | Separate `rental_memberships` role gate. Unit handler checks active agreements before occupancy changes. Migration 0136 grants column-limited UPDATE but does not itself add approval. | Keep rental workspace scope and relationship checks; add approved handlers and explicit cancel/deactivate behavior rather than generic delete. |
| Rental financial lifecycle | Migration 0128 tables `rental_invoices`, `rental_invoice_lines`, `rental_payments`, `rental_deposit_transactions`; invoice status includes pending_approval/approved/sent/paid/void | Payments and deposits are linked financial evidence; invoices have an existing approval/void lifecycle. | Map all invoice, payment, deposit and expense RPCs and their reviewer rules before connecting to shared queue. Posted/received payments require compensating transactions, not edits/deletes. |
| Sale return approval | Migration 0069 request/review RPCs | Confirmed: requester cannot approve own request; reviewer requires branch approval; only pending requests can be decided; repeat approve returns the already-created return document ID. Approval rechecks remaining quantity under a business advisory lock and posts within the same transaction. | This is a useful specialized pattern, not a universal queue implementation. It does not retain full before/after source snapshots or an explicit source revision token; keep its own audit and test these edge cases. |

### Additional implementation cautions

- The existing quotation RPC has optimistic revision protection, but the shared approval request must capture the exact source revision and recheck it at apply time.
- Product variant edits must not accidentally write `catalogue_sizes`, which remains AURALUXE-mastered, or bypass `other.purchase_price` visibility/edit controls.
- Website publication must not be treated as a simple local boolean if the current sync/outbox path is involved.
- Bill gallery deletion currently has a two-step Storage/database operation without a durable cleanup queue. The shared workflow should add a recoverable cleanup state rather than merely wrapping the existing sequence.
- The sale-return workflow is branch-scoped and uses `can_approve_inventory_count`; do not assume that capability is the desired approval permission for unrelated record families.
- No shared approval schema, permission, inbox or universal apply handler has been created yet. These findings are audit evidence only.


## Third-pass findings: HR, stock and financial-account boundaries

| Record family | Verified evidence | Required treatment |
|---|---|---|
| HR leave | Migrations 0064/0066/0166 update `hr_leave_requests` only through a review decision path; migration 0063 derives an approved-leave balance ledger from request status changes. The permission audit records separate employee self-service and manager-review policies. | Preserve the existing pending/approved/rejected state machine and delegated override reason. Shared correction requests must not directly alter leave balances or bypass review authority. |
| HR payroll | The existing permission audit records payroll-item UPDATE/DELETE immutability and a guarded payroll-run lifecycle; `src/lib/hrm.functions.ts` contains salary-structure save paths. | Treat payroll runs/items as protected financial snapshots. Corrections require payroll-specific reversal/replacement and must preserve audit history; salary master data needs its own approved correction handler. |
| Stock operations | `src/lib/inventory.functions.ts:postStock` calls `post_stock_request`; `supabase/INVENTORY_SECURITY.md` documents atomic, actor-attributed, idempotent append-only posting. Migration 0004 blocks UPDATE/DELETE on `stock_operations` and `stock_movements`. | Corrections append approved adjustment/reversal operations. Never mutate movement history or make the generic approval handler write stock tables directly. |
| Payment accounts | Migration 0030 applies the account permission trigger on INSERT; `supabase/tests/payment_accounts.sql` explicitly verifies authenticated users cannot directly UPDATE account master rows or write account movements. | Account metadata changes need a dedicated authorized handler; balance corrections/transfers must use controlled voucher/transfer RPCs. Do not grant generic UPDATE or direct movement writes. |
| Commerce documents, payments and cash counter | Migration 0006 installs immutable UPDATE/DELETE guards for commerce documents, commerce payments, stock movements, journal entries and cash events. The permission audit records insert-only posting and append-only audit. | Use return, reversal, replacement or compensating event handlers. No generic edit/delete operation is valid for posted evidence. |
| Loyalty and web stock evidence | Migration 0018 protects customer membership and loyalty point events; migration 0034 protects loyalty redemptions; website stock sync acknowledgements are service-role-only and reference stock operations. | Keep customer balances, stock acknowledgements and cross-system evidence append-only; correction is a compensating event with original-source linkage. |

### Current architecture conclusion

The repository already has several independent approval and protected-ledger systems (sale returns, business archive, inventory counts, HR leave, payroll, rental invoice approval, expense receipt review). These are domain-specific, not one common approval engine. The shared correction feature must orchestrate allowlisted handlers while preserving those domain-specific rules. A single generic table plus unrestricted row patch would be unsafe and would not satisfy the requirement.

Still not complete: full end-to-end UI/server/RPC/policy mapping for all HR record types, rental payments/deposits/invoice decisions, payment-account metadata, inventory-count review, storefront order/return/sync paths, and all product/party create/edit flows. No shared approval schema or production changes have been made.


## Fourth-pass findings: rental finance, inventory counts and HR write paths

| Record family | Verified implementation evidence | Approval/correction boundary |
|---|---|---|
| Rental master records | `src/lib/rental.functions.ts`: `saveRentalProperty`, `saveRentalUnit`, `saveRentalTenant`, `saveRentalAgreement`, `saveRentalChargeType`, `saveRentalChargeRule`, `saveRentalMeterReading` perform direct workspace-scoped INSERT/UPDATE. | Every edit must retain `rental_memberships` authorization. Agreement edits also update unit occupancy; unit changes check active agreements. The eventual handler must treat agreement + unit status as one atomic business operation. Meter readings are unique per unit/type/period and feed invoices, so corrections need dependency checks and snapshot preservation. |
| Rental invoice lifecycle | `src/lib/rental.functions.ts`: `approveRentalInvoice`, `markRentalInvoiceSent`; migration 0128 defines invoice status lifecycle and unique period invoice constraints. | Preserve invoice approval/sent/paid/void lifecycle. Once payment evidence exists, corrections require a void/reissue or compensating invoice, never generic invoice edits. |
| Rental payments and deposits | `recordRentalPayment` inserts `rental_payments`; `recordRentalDeposit` inserts `rental_deposit_transactions`; rental overview joins payments to invoices; deposit transactions are separate append-only evidence. | These are financial events: no edit/delete. Use refund/reversal or deposit-return events linked to the original transaction. Recheck invoice balance and workspace scope transactionally. |
| Rental expenses and other income | `saveRentalExpense` updates/inserts `rental_expenses`; `saveRentalOtherIncome` writes `rental_other_income`. | Master/detail drafts can be corrected through approval; posted/settled financial evidence requires compensating entries. Existing workspace audit and role model must remain. |
| Rental loans | `saveRentalLoan` inserts `rental_loans`; `recordRentalLoanPayment` inserts payment evidence. | Loan terms may be corrected only with approved, version-checked changes; payments remain append-only and require reversal/adjustment entries. |
| Physical inventory count | Migrations 0055/0059 plus `src/lib/inventory.functions.ts`: count review is separate from administrator confirmation. Approved count prepares a snapshot batch; a later admin confirmation posts append-only stock adjustments. | Preserve two-stage review then confirmation, stale-balance detection, branch authority and idempotent stock posting. Do not merge this into a generic edit request or let the first reviewer post stock. |
| HR employee, attendance and policy records | `src/lib/hrm.functions.ts`: `createHrmEmployee`, `updateHrmEmployee`, `saveHrmAttendancePolicy`, `clockHrmAttendance`, `saveHrmAttendance`, `createHrmLeaveType`, `saveHrmLeaveBalanceEntry`, `createHrmLeaveRequest`, `reviewHrmLeaveRequest`, shift and salary-structure writes. Migration 0165 adds audit triggers across HR tables; migration 0166 aligns role permissions. | HR master edits require HR-specific authority and before/after snapshots. Attendance corrections need manager approval and must not rewrite leave/payroll snapshots. Leave request review remains its own state machine; leave-balance entries must be immutable ledger adjustments. |
| HR payroll | `generateHrmPayroll`, `approveHrmPayroll`, `markHrmPayrollPaid` in `src/lib/hrm.functions.ts`; payroll run/item mutation guards described in the permission audit. | Preserve payroll lifecycle and immutable snapshots. Any post-approval correction must use a payroll adjustment/reversal run with linked source references. |

### Coverage gaps after fourth pass

- Rental server functions are mapped by write family, but the exact SQL/RLS/trigger behavior and complete approval/void/payment transaction bodies still need per-handler review.
- Inventory-count SQL needs remaining function-body and test review for reviewer self-approval, immutable decisions, and stale-state behavior.
- HR payroll RPC bodies and test coverage need exact review; employee/attendance update paths still need UI and policy mapping.
- Storefront order/return and sync outbox handlers have not yet been mapped to completion.
- No universal approval schema, authority permission, request inbox or generic apply function has been implemented. No production schema or data has changed.


## Fifth-pass findings: Auraluxe storefront, website orders and stock sync

| Record family | Verified evidence | Correction boundary |
|---|---|---|
| Website checkout reservation | Migration 0107: `reserve_website_inventory` is service-role-only, locks the business, validates enabled fulfilment branch and unique active SKU mapping, checks sellable stock net of active reservations, and uses operation-ID + exact-payload idempotency. Reservation rows and items are service-only. | A pending reservation may be cancelled only through the original operation's service finalization; it is not a BizSathi user-editable order record. A committed reservation cannot be released as cancellation. |
| Website order commit/cancel | Migration 0107: `finalize_website_inventory` locks the reservation and business, permits only reserved→committed or reserved→cancelled, verifies same finalization reference on retries, writes committed quantity movement once, and publishes an outbox event. | Committed sales are immutable stock evidence. Subsequent cancellation is a bounded return workflow, not reversal of reservation state. |
| Website accepted returns | Migration 0108: service-only `accept_website_inventory_return` requires original committed sale, validates SKU provenance and quantities against sold less already-returned, separately records received quantity and sellable restock quantity, appends positive stock movements and outbox event. | The database function is the final append-only inventory posting primitive. The BizSathi admin receiving/approval UI is tracked separately in PR #287 and is pending release; it must be tested with the required read RPC migration before activation. Return acceptance does not issue refund or accounting voucher. |
| Website inventory publication | Migrations 0107/0110: durable outbox, FIFO lease/claim, retry/dead-letter ordering and conditional absolute stock projection. `src/routes/api.public.website-inventory.ts` exposes the server-authenticated API; Cloudflare scheduled publishing is described in `docs/website-stock-sync-plan.md`. | Outbox events and acknowledgements are immutable integration evidence. Retry/recovery updates delivery metadata only; do not rewrite the original business event. Never bypass the single BizSathi stock authority or enable both legacy absolute sync and transactional protocol for the same SKU. |
| Legacy website sync | `src/lib/website-sync.functions.ts`, `src/lib/website-sync.run.server.ts`, `src/lib/website-sync.server.ts`, `src/lib/sheet-stock-in.functions.ts`, migrations 0022/0023; documented as manual comparison/transition protocol. | Keep manual comparison separate from transactional reservations. Any legacy acknowledgement is quantity evidence only, not a sale, invoice, refund, tax or customer event. Do not use it to overwrite transactional stock. |
| Storefront catalogue publication | `src/lib/inventory.functions.ts:setWebsitePublication` currently updates `products.website_published` under inventory edit permission and participates in website projection/sync. | Include in approval coverage as a cross-system publication change; apply through a dedicated handler with outbox/sync preservation. |
| Storefront orders / customer details | Repository search did not identify a BizSathi-owned mutable storefront order/customer table. The checkout contract is held by the separate Auraluxe website and server-to-server reservation protocol. | Do not invent a BizSathi order entity or let the generic approval queue mutate website-owned customer/order records. Website-side order lifecycle needs a coordinated separate repository audit before changing it. |

### Audit completion boundary

The BizSathi-side record-family inventory and major mutation/approval boundaries are now documented across commerce, inventory, accounting, HR, rental/property, attachments, notes, vehicles and Auraluxe website integration. This is an audit baseline, not proof that every individual UI/server/RPC path has been exhaustively reviewed or tested.

The universal authority-approved correction engine is **not implemented**. Remaining pre-implementation work is to complete exact handler/UI/policy inventories for the remaining tables, inspect PR #287 and its SQL tests, inspect all domain approval RPCs for self-approval/stale-version/idempotency/audit guarantees, and agree the approval-authority permission and rental-workspace boundary. Only then can the shared schema and allowlisted domain handlers be safely implemented and tested. No production migrations, data changes, secret changes or deployment have been performed.


## Staging drift verification (2026-12-04)

A read-only inspection of Supabase project `bizsathi-staging` (`vtqrygqprjvlytwjdpov`) found a record-change request/decision schema and several experimental adapters in its migration history. These SQL changes are not present in the tracked `drizzle/migrations` directory on this feature branch and must not be treated as a releasable implementation.

The staging registry currently contains nine action rows:
- Active: bill-gallery metadata edit and delete.
- Inactive: customer edit/deactivation, supplier edit/deactivation, customer credit-limit edit, quotation edit and product-variant edit.

The inspected staging functions include request/decision and party/quotation execution RPCs, but inactive registry rows prevent those adapters from being used. The staging history also contains manually applied migration names not represented by repository migrations. Therefore:
- Staging is schema-divergent from the checked-in migration chain.
- The experimental record-change schema must be reconstructed/reviewed and committed as tracked migrations before reuse.
- No universal coverage claim is valid: vehicle, stock, sales/purchase, payments, HR/payroll, rental, notes, attachments and storefront/sync still require tracked, tested domain adapters.
- Do not copy the staging migration history blindly or assume that applying the feature branch to staging is safe until schema differences are reconciled.

This was read-only inspection. No staging or production data/schema was changed.
