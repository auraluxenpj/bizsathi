# Record-change approval foundation — 2026-12-04

## Scope

This branch reconstructs the shared approval engine as tracked source from the read-only staging schema audit. It does not enable any domain action or apply a migration to staging/production.

## Included

- `0185_record_change_approval_foundation.sql`: action registry, request/decision/execution evidence tables, unique/idempotency constraints, queue indexes, RLS read policies, actor/authority guards, append-only triggers, fail-closed snapshot visibility and the decision RPC.
- `0186_party_record_change_adapter.sql`: tracks party request, inbox, approval and execution RPCs. Party action rows remain inactive and no global party-update trigger is installed until the client UI and all legacy/service-role writers are migrated.
- `0187_quotation_record_change_adapter.sql`: tracks quotation request, inbox, approval and execution RPCs plus the dedicated conversion capability. Quotation action rows remain inactive and the global quotation-update guard is not installed until the quotation UI is migrated.
- On a clean install, the shared foundation seeds all nine known action keys as inactive. Migrations 0186 and 0187 deliberately leave every party and quotation action inactive. No record-change domain action is enabled by this branch.
- Registry seeding uses `ON CONFLICT DO NOTHING`, so replay against an already-populated database does not overwrite an existing activation flag or handler mapping.
- `supabase/tests/record_change_approval_foundation.sql` tests independent review, self-approval denial, one final decision, append-only evidence, restricted client writes and fail-closed unknown-domain reads.
- `supabase/tests/party_record_change_approval.sql` verifies the party adapter RPCs exist while actions and the global update guard remain inactive.
- `supabase/tests/quotation_record_change_approval.sql` verifies the quotation adapter RPCs exist while actions and the global update guard remain inactive.
- The isolated SQL workflow runs both tests after ordered migration replay.

## Deliberately not included yet

The implementation is not a universal correction workflow. The party and quotation adapters are now tracked; the source-domain request/execution adapters for bill gallery, product variants, returns, HR, rentals, receipts, vouchers, stock, payment accounts, vehicles, attachments and storefront synchronization are still missing from this branch. Their action rows remain inactive. Each domain needs its own validated payload contract, source-version check, dependency guard, business/branch/workspace scope check, handler, list/read resolver and regression suite.

The staging database contains later domain-specific functions and triggers, but those SQL migration sources were not present in Git. Migrations 0186 and 0187 now track party and quotation adapter source, but deliberately leave all actions inactive and do not install global update guards. Activating either safely requires migrating its client UI and auditing every legacy and service-role writer first. This avoids either bypassing approval or breaking existing edits. The staging-only bill-gallery adapter still needs its own tracked source and regression suite.

## Validation and release

A disposable clean database replay and the new security test must pass in CI before this foundation is considered validated. A successful CI run proves migration replay and the tested engine invariants only; it does not prove every domain has approved correction coverage.

No Supabase staging or production changes were made. Keep this stacked PR in draft until the domain adapters and staging migration-history reconciliation are completed and reviewed.


## Party adapter boundaries

The party adapter covers customer and supplier contact-field edits, customer credit-limit edits as a separate action, and customer/supplier deactivation. It intentionally does not expose WhatsApp opt-in fields, business identity, record identity, tenant identity, party kind, creation history or hard-delete operations through its payload. It uses the current `updated_at` as the optimistic source version and returns a stale outcome rather than overwriting a concurrently changed party.
