# Party record-change adapter findings

Audit date: 2026-12-02
Branch: `feat/universal-record-change-approvals`
Status: typed adapter and Contacts workflow implemented in the branch; staging regression passed; actions intentionally inactive pending full release validation.

## Source data and dependencies

The BizSathi staging schema confirms that `public.parties` is tenant-scoped by `business_id`, with `kind` constrained to customer/supplier, `is_active` soft-state and `updated_at` as the optimistic source version. The row also contains WhatsApp marketing consent fields and timestamps.

Staging confirms these composite foreign keys:
- `commerce_documents(business_id,party_id) → parties(business_id,id)`, ON DELETE RESTRICT.
- `quotations(business_id,party_id) → parties(business_id,id)`, ON DELETE RESTRICT.
- `whatsapp_credit_reminder_log(business_id,party_id) → parties(business_id,id)`, ON DELETE RESTRICT.

Physical deletion is not supported. The typed delete operation is soft deactivation only (`is_active=false`), preserving historical document, quotation, reminder and ledger references. The Contacts screen retains inactive records; the Parties ledger still exposes inactive records with non-zero balances; new quotation selection uses active customers only.

## Existing permission and audit behavior

The live staging `perm_party` trigger calls `enforce_member_permission('parties')`, which derives the effective namespace from the trusted row kind and enforces `customers.*` or `suppliers.*` permissions. The original server-side `saveParty` role ceiling is administrator. The existing `parties_audit` trigger calls `audit_row()` after inserts/updates; tenant and `updated_at` triggers remain enabled.

The adapter preserves kind-specific permission checks, business membership and administrator/reviewer authority. The request guard requires the relevant customer/supplier view permission because snapshots contain contact PII. The registered action permission is rechecked at execution. Credit-limit changes use a distinct `customer_credit_limit_edit` action and the same party source-version lock; they are not silently mapped to unrelated `settings.party` or `other.party_adjustments` permissions. Approved deactivation also requires the corresponding edit permission because the ordinary party update permission trigger requires it.

## Typed action and transaction design

The branch registers five typed actions, all inactive by default:
- `customer_edit` → `customers.edit`
- `supplier_edit` → `suppliers.edit`
- `customer_delete` (soft deactivation) → `customers.delete`
- `supplier_delete` (soft deactivation) → `suppliers.delete`
- `customer_credit_limit_edit` → `customers.edit`

The request RPC:
- Locks and reads the source row by both business and party ID.
- Derives the action from the locked row's kind, not client-supplied kind.
- Captures the source snapshot and `updated_at` version.
- Accepts only allowlisted contact fields or a separate customer credit-limit field; WhatsApp consent fields, identity, tenant and kind are excluded.
- Validates the reason, payload shape and idempotency key.
- Requires the kind-specific view permission through a database trigger and rechecks the registered action permission.

The execution RPC:
- Locks the request and source party, requires an approved decision and the approving actor to execute.
- Rechecks current authority and action permission.
- Rejects stale source versions and writes immutable execution evidence.
- Uses a private transaction-bound capability row so the normal UPDATE path can retain the tenant, permission, touch and audit triggers.
- Never physically deletes a party.

## Final-mutation hardening

The final party UPDATE bypass is now closed in staging:
- Authenticated UPDATE privilege on `public.parties` is revoked.
- The `parties_edit` UPDATE policy is removed.
- A `BEFORE UPDATE` guard rejects any existing-party update unless the typed execution RPC created the private transaction-bound capability.
- The private schema/table are inaccessible to API roles.
- `saveParty` is create-only; edits to existing records are routed to the approval request RPC.
- `saveCreditLimit` now submits a typed credit-limit approval request instead of updating `parties.credit_limit` directly.

Staging verification confirmed authenticated UPDATE privilege is false, RLS remains enabled, and all existing party audit/tenant/permission triggers remain installed. The four standard party edit/deactivation actions plus the credit-limit action remain inactive in staging; tests temporarily activate them inside a transaction and roll the activation back.

## Contacts workflow

The branch Contacts UI supports:
- Create-only contact entry through the existing create permission path.
- Edit requests with a required reason.
- Deactivation requests with a required reason.
- A scoped recent-request inbox/history.
- Independent approve/reject controls, followed by execution by the approving authority.
- Retry of an approved request when execution did not produce an outcome.
- Stale-source messaging that directs the requester to submit a fresh request.

The credit-limit editor also requires a reason and submits a request. Existing WhatsApp consent state and timestamps are not included in contact-edit payloads.

## Staging regression evidence

`supabase/tests/party_record_change_adapter.sql` ran successfully against the dedicated BizSathi staging project after the latest party hardening migrations. It covers:
- Kind-specific permission checks and snapshot-read isolation.
- Direct evidence-table read isolation.
- Request idempotency.
- Approved contact edit and preservation of WhatsApp consent values.
- Stale-source rejection without overwriting the intervening source change.
- Deactivation rejection when the reviewer lacks the edit permission needed by the normal UPDATE trigger.
- Approved soft deactivation.
- Approved customer credit-limit update.

The test uses synthetic fixtures in a transaction and rolls them back. No production schema, business data, member access, permission grants, balances, stock or deployment was changed.

## Remaining release gates

- The five registry actions remain inactive in staging and production. Do not activate them until the PR's latest CI, isolated SQL security validation and Cloudflare migration validation have completed successfully.
- Review CSV import behavior against the new create-only `saveParty` path; bulk imports must not silently attempt direct updates to existing parties or bypass approval.
- Verify the current UI in a real staging session with requester, owner approver and a member missing customer/supplier view permission.
- Re-run the full SQL security test after the latest migration-journal and guard-function changes.
- The adapter covers parties only. It does not establish universal coverage for other BizSathi modules.
