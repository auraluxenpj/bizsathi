# Party adapter: dependency and authorization findings

Audit date: 2026-12-02
Branch: feat/universal-record-change-approvals
Status: investigation only; no party action is registered or active.

## Staging schema evidence

The BizSathi staging database confirms that `public.parties` is tenant-scoped by `business_id`, with `kind` constrained to customer/supplier, `is_active` as a soft-state flag, and `updated_at` maintained by the existing touch trigger. The record also contains WhatsApp marketing consent state and timestamps.

The foreign-key graph currently contains these dependent tables:

| Referencing table | Constraint | Delete behavior |
|---|---|---|
| `commerce_documents` | `(business_id, party_id) → parties(business_id, id)` | RESTRICT |
| `quotations` | `(business_id, party_id) → parties(business_id, id)` | RESTRICT |
| `whatsapp_credit_reminder_log` | `(business_id, party_id) → parties(business_id, id)` | RESTRICT |

Physical deletion is therefore not a viable approved action. Historical sales/purchase documents, quotations and WhatsApp reminder evidence must retain their party reference.

## Existing authorization layers — verified against live staging definitions

Party writes currently have several independent gates:

- `saveParty` checks `has_business_role(..., 'admin')` before insert/update.
- `parties_add` and `parties_edit` RLS policies require administrator role.
- The live staging `perm_party` trigger calls `enforce_member_permission('parties')`.
- The current live trigger function branches on `TG_TABLE_NAME='parties'` and derives the permission namespace from the locked row's `NEW.kind`: `customers` for customers and `suppliers` for suppliers. It then checks `customers.create/edit` or `suppliers.create/edit` through `has_permission`.
- The current staging permission catalogue and `member_permission_denials_permission_check` include customer/supplier permissions and do not include legacy `parties.create`, `parties.edit` or `parties.delete` keys.

This live staging definition supersedes the older migration-era implementation in migration 0029, which initially used the generic `parties` permission namespace. Do not implement an adapter against the historical trigger body. Re-fetch the live trigger/function definition when preparing the migration so the current effective permission behavior is preserved.

A future typed adapter must:
- Derive customer vs supplier from the locked source row, never from a client-supplied kind.
- Preserve the existing administrator role ceiling and matching catalogue permission (`customers.edit` or `suppliers.edit`).
- Recheck all authority at execution, after approval.
- Use the corresponding customer/supplier delete permission only if a separately designed soft-deactivation operation is approved; do not invent a `parties.delete` key.
- Never change `kind`, `business_id`, consent state or consent timestamps as incidental side effects.

## Existing database triggers

Staging confirms four active triggers on `public.parties`:
- `parties_tenant`: prevents tenant ownership changes.
- `parties_touch`: updates `updated_at`.
- `perm_party`: calls the live permission function described above.
- `parties_audit`: writes existing audit evidence after insert/update using `audit_row()`.

The adapter must call the normal database update path so these protections and audit behavior remain in force. It must not bypass triggers using service-role direct writes or disable triggers. The existing `audit_row()` evidence is additional to, not a replacement for, the central request/decision/execution event chain.

## Additional party mutation path: customer credit limits

`src/lib/sales-cash-flow.functions.ts` exposes a separate `saveCreditLimit` server function. It updates `parties.credit_limit` directly, checks the administrator role, scopes by both business and party ID, and restricts the target to `kind='customer'`. The party UPDATE trigger therefore applies to this path as well. The UI exposes the editor only to owner/admin roles.

The staging permission catalogue includes `other.party_adjustments` and `settings.party`, but no dedicated credit-limit permission. The current database trigger resolves the row kind to `customers.edit`; it does not check a legacy `parties.edit` key. A future adapter must preserve the administrator gate and the effective `customers.edit` check, and explicitly decide whether `other.party_adjustments` is an additional required permission. Do not silently map it to `settings.party`. Credit-limit edits affect POS credit warnings and must have a separate allowlisted proposal field and audit diff. This path must be routed through the same party-source version lock as contact edits so concurrent updates cannot overwrite each other.

## Active/inactive party behavior and mutation entry points

- The Contacts screen lists both active and inactive records and permits the administrator to toggle `is_active` during a normal party save.
- The Parties ledger screen retains inactive parties with non-zero balances, but hides inactive parties whose balance is zero. Existing ledger and document history must remain visible.
- The quotation editor offers only active customer parties for new quotation selection.
- The customer/supplier CSV importer calls the same server-side `saveParty` function once per row; it is not a separate database write path. Its retry behavior can leave a valid partial import, so a future approval UX must not silently turn a bulk import into one giant unbounded approval.
- Physical deletion is not exposed by these reviewed UI paths and is blocked by the known foreign keys.

Deactivation therefore affects future workflows and contact selection but must not erase ledger history. The adapter must preserve the current active/inactive semantics and ensure inactive parties remain resolvable in historical records and outstanding balances.

## Safe candidate boundary

An edit adapter may be considered only after:
1. Locking and reading the source party inside the same transaction as request creation.
2. Capturing an allowlisted before/after snapshot and the source `updated_at` version.
3. Checking the caller's administrator role and the live kind-specific catalogue permission; credit-limit edits additionally need the explicitly selected policy.
4. Rechecking the same role/permissions at execution, after approval.
5. Enforcing stale-version rejection and request/execution idempotency.
6. Restricting proposed fields to an explicit allowlist and preserving WhatsApp opt-in/opt-out history unless a dedicated consent operation is designed.
7. Calling the existing tenant, touch, permission and audit mechanisms without bypass.
8. Preserving current inactive-party visibility for historical balances and documents.

## Current disposition

No action is registered or activated. No party mutation code, permissions, production schema or production data has been changed. The party investigation now includes the live staging permission function, credit-limit path, current active/inactive behavior and importer entry point. A typed adapter still requires an end-to-end transactional request/execution design, UI, and regression tests before activation.
