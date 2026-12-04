# Record-change approval foundation — 2026-12-04

## Scope

This branch reconstructs the shared approval engine as tracked source from the read-only staging schema audit. It does not enable any domain action or apply a migration to staging/production.

## Included

- `0185_record_change_approval_foundation.sql`: action registry, request/decision/execution evidence tables, unique/idempotency constraints, queue indexes, RLS read policies, actor/authority guards, append-only triggers, fail-closed snapshot visibility and the decision RPC.
- `0186_party_record_change_adapter.sql`: restores the party request, inbox, approval and execution handlers; requires an execution-context row for every existing-party update; records versioned before/after evidence; and uses inactive status instead of hard deletion.
- `0187_quotation_record_change_adapter.sql`: restores quotation request, inbox, approval and execution handlers; enforces branch scope and optimistic revision checks; requires an approved transaction-bound capability for edits; and preserves the separate quotation-to-sale conversion capability.
- On a clean install, the shared foundation seeds all nine known action keys as inactive. Migration 0186 activates only the five party actions after their request, decision, execution and read handlers are present. Bill-gallery, quotation, variant and other actions remain disabled until their adapters are tracked.
- Registry seeding uses `ON CONFLICT DO NOTHING`, so replay against an already-populated database does not overwrite an existing activation flag or handler mapping.
- `supabase/tests/record_change_approval_foundation.sql` tests independent review, self-approval denial, one final decision, append-only evidence, restricted client writes and fail-closed unknown-domain reads.
- `supabase/tests/party_record_change_approval.sql` tests direct-update denial, idempotent requests/execution, approval, approved deactivation without hard deletion and cross-business rejection.
- `supabase/tests/quotation_record_change_approval.sql` tests direct-edit denial, requester self-approval denial, independent approval, idempotent execution, revision advancement and the authorized quotation inbox.
- The isolated SQL workflow runs both tests after ordered migration replay.

## Deliberately not included yet

The implementation is not a universal correction workflow. The party and quotation adapters are now tracked; the source-domain request/execution adapters for bill gallery, product variants, returns, HR, rentals, receipts, vouchers, stock, payment accounts, vehicles, attachments and storefront synchronization are still missing from this branch. Their action rows remain inactive. Each domain needs its own validated payload contract, source-version check, dependency guard, business/branch/workspace scope check, handler, list/read resolver and regression suite.

The staging database contains later domain-specific functions and triggers, but those SQL migration sources were not present in Git. Migration 0186 now tracks the party request/list/decision/execution adapter as source, but deliberately leaves every party action inactive and does not install a global party-update trigger. Activating it safely requires migrating the customer/supplier UI and auditing every legacy and service-role writer first. This avoids either bypassing approval or breaking existing party updates. The staging-only quotation and bill-gallery adapters still need their own tracked source and regression suites.

## Validation and release

A disposable clean database replay and the new security test must pass in CI before this foundation is considered validated. A successful CI run proves migration replay and the tested engine invariants only; it does not prove every domain has approved correction coverage.

No Supabase staging or production changes were made. Keep this stacked PR in draft until the domain adapters and staging migration-history reconciliation are completed and reviewed.


## Party adapter boundaries

The party adapter covers customer and supplier contact-field edits, customer credit-limit edits as a separate action, and customer/supplier deactivation. It intentionally does not expose WhatsApp opt-in fields, business identity, record identity, tenant identity, party kind, creation history or hard-delete operations through its payload. It uses the current `updated_at` as the optimistic source version and returns a stale outcome rather than overwriting a concurrently changed party.
