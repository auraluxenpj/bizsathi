# Record-change approval staging reconciliation — 2026-12-04

## Scope and safety

This is a read-only audit of the connected BizSathi staging project `vtqrygqprjvlytwjdpov` and the repository branch `feature/vehicle-management`. No staging or production schema, data, migration history, registry rows, or permissions were changed.

## Verified staging state

The staging database contains the shared record-change foundation tables:

- `record_change_action_registry`
- `record_change_requests`
- `record_change_decisions`
- `record_change_executions`

The four tables have RLS enabled. The action registry has no client-facing row policy. Requests, decisions and executions have read policies. Requests, decisions and executions have append-only UPDATE/DELETE guards. INSERT guards enforce actor identity and domain-specific authorization.

The registry currently contains nine action rows:

| Domain | Action | Operation | Active |
|---|---|---|---|
| workspace | bill_meta_edit | edit | yes |
| workspace | bill_meta_delete | delete | yes |
| parties | customer_edit | edit | no |
| parties | customer_credit_limit_edit | edit | no |
| parties | customer_delete (deactivation) | delete | no |
| parties | supplier_edit | edit | no |
| parties | supplier_delete (deactivation) | delete | no |
| quotations | quotation_edit | edit | no |
| inventory | variant_edit | edit | no |

The party and quotation request/execution/list functions exist in staging, but their registry rows are inactive. The inventory variant action is also inactive. These actions must not be enabled until their complete tracked source, permissions, dependency rules and tests are in place.

## Security behavior observed

- Decision insertion is protected by a trigger that rejects requester self-approval. Business reviewers must have rank at least 80, rank no lower than the requester, the action's permission, and access to the source branch. Rental decisions use the rental workspace owner role.
- Party and quotation execution requires an approved decision and the same actor who approved it. Execution rechecks current authority and permission. Party execution also rechecks the source `updated_at`; quotation execution rechecks its revision.
- Execution records are append-only and include handler identity, outcome, before/after source versions, idempotency key and actor.
- Snapshot reads fail closed for domains without an explicit source-domain resolver.
- The inspected public SECURITY DEFINER functions are owned by `postgres`; their ACLs do not grant `anon` or `PUBLIC` execution. This is a positive observation, not a substitute for a complete function-by-function security review.

## Repository reconciliation gap

The tracked repository does not currently contain the migration source that creates this foundation and its adapters:

- The tracked `supabase/migrations` directory contains only catalogue/publication-related migrations; it does not contain the record-change foundation or its party, quotation, variant and bill-gallery migration sources.
- The staging migration history includes the record-change foundation and subsequent adapter/hardening migration entries dated 2026-12-02. Those applied SQL sources are not present in the tracked repository.
- Consequently, the isolated clean-database replay cannot reproduce the staging approval schema from the tracked repository alone. Staging is not a safe source of truth for enabling actions until these migrations are reconstructed, reviewed and replayed from Git.
- The tracked Drizzle journal was found ending at `0178_revoke_client_truncate_schema_wide` while SQL files `0180` through `0184` existed. The journal has now been updated to register `0180` through `0184`. Historical hand-authored SQL files before 0180 are not all represented in the journal, so CI validates journal registration for the reconciled 0180+ sequence rather than incorrectly asserting complete historical coverage. The workflow still applies ordered SQL files directly for its isolated replay; this check does not claim to test a hosted Drizzle CLI migration run.

## Safe next sequence

1. Reconstruct the shared foundation and adapter migration sources as tracked, ordered repository migrations. Preserve the staging schema as evidence only; do not copy it wholesale.
2. Audit every SECURITY DEFINER function, trigger, grant, RLS policy, unique constraint and foreign key in the reconstructed migrations. Use explicit `search_path`, actor checks, domain permission checks, branch/workspace checks, idempotency and append-only evidence.
3. Add clean-install SQL tests for request, self-approval rejection, independent approval, rejection no-op, stale source, dependency conflicts, idempotent execution, cross-business/branch isolation and unauthorized direct writes.
4. Reconcile migration tooling: document whether Drizzle CLI or the repository's ordered SQL replay is authoritative, then make the journal and CI agree without double-applying existing migrations.
5. Add domain adapters one record family at a time. Never enable an action registry row before its handler and end-to-end tests are included in Git.
6. Only after clean replay and review, plan a staging migration-history reconciliation and staging functional test. Production remains out of scope until separate release approval.

## Release conclusion

The approval engine is partially present in staging but is not reproducible from the tracked repository. Only bill-gallery metadata edit/delete are active in the observed registry. Universal authority-approved correction coverage is not complete. Keep PR #316 unmerged and do not apply approval or vehicle migrations to staging/production until the repository chain is reconciled and the required tests pass.


## Drizzle journal correction (2026-12-04)

- Registered the existing SQL migrations 0180–0184 in `drizzle/migrations/meta/_journal.json` without executing them against any database.
- Added a CI guard that fails if any migration in the reconciled 0180+ sequence lacks a matching journal tag. Historical pre-0180 migration files are not all journaled.
- The isolated SQL workflow passed on commit `a4b831e1d422019aa0dfb108ec048e974f4425fd`: the 0180+ journal guard, complete ordered migration replay and all Stage 1/2 SQL security tests succeeded.


## Vehicle Management verification update — 2026-12-04

- Added `0185_vehicle_odometer_rollup.sql`: new activity odometer readings advance the vehicle master odometer; lower historical readings do not roll it back.
- Added regression assertions for both behaviors in `supabase/tests/vehicle_accounting_integration.sql`.
- Registered migration 0185 in the Drizzle journal.
- On commit `40380915e480591662b6b2b2a28d8c57fcf36b33`, CI, Cloudflare migration/package validation, and isolated SQL security validation all completed successfully. The SQL workflow replayed the ordered repository migrations in a disposable database and passed the Stage 1/2 SQL regression suite.
- The connected staging Supabase branch `main` reports `MIGRATIONS_FAILED`; the project migration history has no vehicle migrations and the public schema has no vehicle tables. Staging was inspected read-only; no database changes were made.
- Vehicle Management PR #316 remains open and draft. Staging workflow verification and production release remain pending. Do not merge or deploy until staging migration history is reconciled and the vehicle user workflows are verified.
