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

## Existing authorization layers

The repository defines administrator-only RLS policies for party insert/update, an application-side administrator check in `saveParty`, a `perm_party` BEFORE INSERT OR UPDATE trigger using the legacy `parties.create` or `parties.edit` denial key, and `has_permission(business, permission)` to enforce explicit member denials.

Staging's current `business_permission_catalog` has separate `customers.edit` / `customers.delete` and `suppliers.edit` / `suppliers.delete` entries. The legacy permission-denial constraint, however, includes `parties.create`, `parties.edit` and `parties.view`, not `parties.delete`. The trigger and the current catalogue are therefore two distinct permission layers.

A future typed adapter must:
- Derive customer vs supplier from the locked source row, never from a client-supplied kind.
- Select the matching catalogue permission (`customers.edit` or `suppliers.edit`) and preserve the existing legacy `parties.edit` denial check, plus the current administrator role ceiling.
- Recheck all authority at execution, after approval.
- Not invent or use a `parties.delete` permission key. Soft-deactivation would need the appropriate customer/supplier delete permission plus a deliberate design for the legacy permission trigger.
- Never change `kind`, `business_id`, consent state or consent timestamps as incidental side effects.

## Existing database triggers

Staging confirms four active triggers on `public.parties`:
- `parties_tenant`: prevents tenant ownership changes.
- `parties_touch`: updates `updated_at`.
- `perm_party`: checks the legacy parties permission-denial family on insert/update.
- `parties_audit`: writes existing audit evidence after insert/update.

The adapter must call the normal database update path so these protections and audit behavior remain in force. It must not bypass triggers using service-role direct writes or disable triggers.

## Safe candidate boundary

An edit adapter may be considered only after:
1. Locking and reading the source party inside the same transaction as request creation.
2. Capturing an allowlisted before/after snapshot and the source `updated_at` version.
3. Checking the caller's existing administrator role, matching customer/supplier catalogue permission, and legacy `parties.edit` denial state.
4. Rechecking the same role/permissions at execution, after approval.
5. Enforcing stale-version rejection and request/execution idempotency.
6. Restricting proposed fields to an explicit allowlist and preserving WhatsApp opt-in/opt-out history unless a dedicated consent operation is designed.
7. Calling the existing tenant, touch, permission and audit mechanisms without bypass.

A soft-deactivation adapter is not ready to implement yet. It must first trace all active-party lookup behavior and establish whether deactivation affects new sales, purchases, reminders, quotations, reports or any integration. It must preserve historical foreign-key relationships and cannot be described as deletion of the underlying record.

## Current disposition

No action is registered or activated. No party mutation code, permissions, production schema or production data has been changed. The next implementation gate is to inspect the full party edit schema, credit-limit path, party usage queries and audit trigger semantics before writing a typed adapter and end-to-end tests.
