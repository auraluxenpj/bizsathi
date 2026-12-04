# Record-change approval foundation — 2026-12-04

## Scope

This branch reconstructs the shared approval engine as tracked source from the read-only staging schema audit. It does not enable any domain action or apply a migration to staging/production.

## Included

- `0185_record_change_approval_foundation.sql`: action registry, request/decision/execution evidence tables, unique/idempotency constraints, queue indexes, RLS read policies, actor/authority guards, append-only triggers, fail-closed snapshot visibility and the decision RPC.
- Nine known action keys are seeded as inactive on a clean install. No edit/delete/cancel/correct action becomes usable merely because its registry row exists.
- The migration uses `ON CONFLICT DO NOTHING` for registry seeds so a replay against an already-populated database does not overwrite an existing activation flag or handler mapping.
- `supabase/tests/record_change_approval_foundation.sql`: tests the independent-reviewer rule, requester self-approval denial, one-final-decision invariant, append-only evidence, restricted client writes and fail-closed unknown-domain reads.
- The isolated SQL workflow now runs the new test after ordered migration replay.

## Deliberately not included yet

The foundation is not a universal correction workflow. It does not ship the source-domain request/execution adapters for parties, quotations, bill gallery, product variants, returns, HR, rentals, receipts, vouchers, stock, payment accounts, vehicles, attachments or storefront synchronization. It does not enable any of those action rows. Each domain needs its own validated payload contract, source-version check, dependency guard, business/branch/workspace scope check, handler, list/read resolver and regression suite.

The staging database contains later domain-specific functions and triggers, but those SQL migration sources were not present in Git. This migration does not copy those later adapters into production-ready code from database introspection alone.

## Validation and release

A disposable clean database replay and the new security test must pass in CI before this foundation is considered validated. A successful CI run proves migration replay and the tested engine invariants only; it does not prove every domain has approved correction coverage.

No Supabase staging or production changes were made. Keep this stacked PR in draft until the domain adapters and staging migration-history reconciliation are completed and reviewed.
