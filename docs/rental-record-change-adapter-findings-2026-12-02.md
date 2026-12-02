# Rental workspace record-change adapter findings

Audit date: 2026-12-02
Branch: `feat/universal-record-change-approvals`
Status: staging/source audit only; no rental action is registered or active.

## Tenant and authority boundary

Rental management is a separate `workspace_id` tenant, not a BizSathi business/branch. The live staging `rental_private.has_role(workspace, minimum)` helper checks that the workspace is not archived and resolves only active `rental_memberships` roles:
- `owner`: owner only.
- `accountant`: owner or accountant.
- `viewer`: active workspace member.

The universal approval foundation already distinguishes `scope_kind='rental_workspace'` from `scope_kind='business'`. Rental requests must use `workspace_id`, must not set `business_id` or `branch_id`, and must continue using `rental_private.has_role` / `is_member`. Never infer rental authority from business memberships or roles. The current central decision guard's rental reviewer boundary is owner-only; retain that unless a separate reviewed rental authority policy is adopted.

## Existing data model and dependencies

Staging confirms composite workspace-scoped foreign keys with `ON DELETE RESTRICT` across the rental graph. Examples include:
- Agreements reference both tenants and units in the same workspace.
- Units reference properties in the same workspace.
- Charge rules reference properties, optional units and charge types.
- Invoices reference agreements, tenants and units; invoice lines reference invoices and charge types.
- Payments reference invoices; deposits reference agreements, tenants and units.
- Expenses and other income reference properties and optional units.
- Loans reference properties; loan payments reference loans.
- Meter readings reference units.

These constraints make physical deletion inappropriate for most rental master and financial records. Parent deactivation needs dependency checks and must preserve historical documents and transactions. Do not cascade-delete records or weaken these foreign keys.

## Current direct mutation paths

The current `src/lib/rental.functions.ts` paths include:
- Mutable master data: properties, units, tenants, agreements, charge types and charge rules.
- Mutable operational entries: meter readings and rental expenses.
- Controlled invoice operations: approve, mark sent, record payment, and invoice-line editing subject to `rental_private.can_edit_invoice`.
- Append-oriented records: deposit transactions, other rental income and loan payments.
- Loan master records: create loan, then record loan payment and update loan schedule/status.
- Security/control-plane records: workspace and rental membership operations.

The existing RLS policies consistently scope reads and writes through `rental_private.is_member` / `has_role`. Owner/accountant can insert or update most operational/master tables; viewer is read-only. Several tables have no authenticated UPDATE policy and are already append-only at the application/RLS layer, including payments, other income, deposits and loan payments. The rental audit-event table is owner-readable and is populated by database triggers.

## Audit and transaction behavior

The live staging schema has `rental_private.audit_row()` triggers for insert/update on the mutable rental records. The trigger appends a row to `rental_audit_events` with actor, entity table/id, operation, before image and after image. Loan-payment and other-income evidence is insert-only; rental audit events are not directly writable by authenticated clients.

Two existing server paths are multi-record operations that must not be adapted as separate generic row updates:
1. `saveRentalAgreement` writes the agreement, then separately updates the linked unit's occupied/vacant status. A failure between calls can leave the agreement and unit status inconsistent. The future adapter must execute both changes in one database transaction, or route through a reviewed transactional RPC that preserves the active-agreement/unit invariants.
2. `recordRentalLoanPayment` inserts a loan-payment row, then separately updates the loan's next due date and status. The payment and schedule/status update must be atomic and idempotent; a retry must not double-post the payment.

The invoice workflow already has specialized RPCs and state rules. Do not bypass `approve_rental_invoice`, `mark_rental_invoice_sent`, `record_rental_payment`, invoice-line `can_edit_invoice` checks or the existing invoice-total refresh trigger. These require an explicit bridge to the central evidence ledger rather than duplicate approval execution.

## Required typed-adapter design

Before registering any rental action:
1. Build a per-table field allowlist and distinguish editable master data from append-only transaction evidence.
2. Use a transactionally locked source row and source-version strategy for mutable tables; the current `updated_at` columns are candidates, not yet verified as complete version tokens for every table.
3. Preserve workspace membership and role checks at request, decision and execution.
4. Keep the reviewer in the rental owner scope; requester/reviewer separation and idempotency must be enforced by the database.
5. Use soft-state deactivation only where the table has a suitable status/is_active field and all active agreement, invoice, payment, deposit, charge-rule and loan dependencies have been evaluated.
6. Keep invoice, payment, deposit, other-income and loan-payment records immutable or append-only; corrections require explicit reversal/adjustment records and linked source references, not updates or deletes.
7. Make agreement+unit and loan-payment+loan-schedule operations atomic.
8. Keep rental audit events append-only and link each approved execution to the central request/decision/execution IDs without suppressing existing audit triggers.
9. Exclude rental memberships, workspace ownership, archive status and security-role assignments from ordinary record-change adapters; they remain separate privileged control-plane workflows.

## Current disposition

No rental action has been registered or activated. No rental table, RLS policy, role, membership, data, invoice, payment, deposit, loan or balance was changed by this audit. Rental implementation remains a separate next adapter family after the Contacts module.
