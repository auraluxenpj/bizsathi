# Record edit/delete permission enforcement audit

Date: 2026-12-03
Repository: `auraluxenpj/bizsathi`
Scope: initial source-level audit only; not an exhaustive proof of every mutation path.

## Confirmed existing foundations

- `src/lib/permissions.ts` defines module-level `create`, `edit`, `delete`, and `view` permission keys for sales, purchases, expenses, inventory, stock adjustments, customers, suppliers, staff, accounts and notebook.
- The same module defines role presets, member-denial merging, route permission mapping and fail-closed route permission helpers.
- Migrations `0074`–`0081` establish business-scoped multi-role permission resolution and a database constraint/catalogue for the permission keys.
- The database permission resolver is `public.has_permission(_business, _perm)`; existing SQL uses it for role/denial checks, import, and selected operational entry points.
- The core `audit_logs` table has a no-truncate guard and row audit triggers for selected core entities. This does not prove that every record family is audited.

## Gaps / cautions

- A permission key existing in the TypeScript catalogue and database constraint does not prove that a corresponding edit/delete mutation checks it.
- Route guards and hidden UI controls are not sufficient. Every server action, RPC, trigger and direct table/storage mutation needs final-boundary authorization.
- Initial repository search found explicit checks for sales visibility/creation and specialized flows, but did not establish universal enforcement for `sales.edit` / `sales.delete` across all sales record mutations. Treat coverage as unverified until each path is traced and tested.
- Some ledgers are deliberately immutable and should not receive generic edit/delete paths. Keep source-specific returns, reversals and adjustments.
- Rental and HR use distinct scopes and lifecycle rules; do not infer that business-scoped CRUD permissions automatically govern those domains.
- The audit trigger coverage is selective. Confirm append-only before/after evidence for each eligible mutable family before claiming audit coverage.

## Required implementation pattern

For each record family, record:
1. UI form/list action and the permission used to show it.
2. Server action and the authenticated actor/business/branch context.
3. RPC or direct SQL mutation function.
4. RLS policies, table/column grants and relevant triggers.
5. Exact allowed state transitions (draft/unposted vs posted/closed/paid).
6. Append-only audit evidence with actor, timestamp, entity, operation, and before/after snapshot.
7. Tests for authorized edit/delete, denied permission, member denial, wrong business, wrong branch, and immutable/posted state.

Use existing CRUD keys for eligible draft/unposted records. Do not introduce a second permission catalogue or routine approval inbox. Posted accounting, payment, stock, costing, payroll and loyalty evidence remains protected by its source-specific correction workflow.

## Safety

This audit did not change application code, database schema, data, Storage objects, grants, RLS policies or production configuration. Production reset remains blocked pending independently recoverable database and Storage backups.


## Verified first implementation slice (2026-12-03)

- Product variant editing and website publication now check `public.has_permission(business,'inventory.edit')` in their server functions. The Products screen exposes edit/publication controls and the edit form only when `inventory.edit` is effective. The existing `perm_product` / `perm_variant` database triggers independently enforce the same permission.
- Customer/supplier create and edit now check the corresponding `customers.create/edit` or `suppliers.create/edit` permission in the server function. The existing `perm_party` trigger independently enforces the matching permission.
- Product creation and catalogue import remain under their existing administrator gate because the deployed `save_catalogue_variant` and `import_catalogue_branch_stock` RPCs still require administrator rank. Their UI gates were retained to avoid exposing actions that the backend would reject.
- The unused-SKU cleanup action remains administrator-only. Production and staging currently have materially different cleanup RPC implementations: production archives eligible SKUs, while staging has a stricter zero-stock/no-reference check and a physical delete plus cleanup audit. Do not replace either with a shared implementation until the exact intended lifecycle is agreed and tested. No SKU cleanup migration was retained.
- Production is at migration `controlled_other_income_vouchers` after `0141_inventory_costing_ledger`; staging is at `0164_bill_storage_tombstone_visibility_guard`. The environments are not schema-identical. Staging's later approval-related migrations must not be blindly copied into production or overwritten by older function definitions.

## Initial validation status (before the implementation migrations below)

- Source and deployed trigger definitions were compared read-only in production and staging.
- The product and party database triggers use the same `enforce_member_permission` function in both environments.
- At the initial audit point, no CI workflow runs or commit statuses were returned and no migrations had been applied. Later validation and migration application are recorded below.


- Quotation create/edit is enforced by the deployed `perm_quotation` BEFORE INSERT/UPDATE trigger, which maps to `sales.create` / `sales.edit`; the same rows have an `audit_row()` AFTER INSERT/UPDATE trigger. Converted quotations are locked in `save_quotation`. Quotation conversion updates the quotation row and therefore also requires `sales.edit` at the database trigger, in addition to `sales.create` for the resulting sale. The Quotations UI now requires both permissions before showing conversion, while new quotations require `sales.create` and editing requires `sales.edit`. No quotation delete action exists, so none was added.
- Staging additionally has a `quotations_approval_guard` trigger that is absent from production and the current main-branch migration baseline. This is part of the staging-only approval rollout and prevents staging from being a valid functional test of the simplified direct-edit path until that divergence is resolved.


## Expense receipt and voucher boundary check (baseline inspected 2026-12-03)

- `src/lib/receipts.functions.ts` keeps receipt scanning, listing, confirmation and rejection behind the accountant role. Confirmation/rejection are delegated to dedicated database RPCs; these are specialized financial workflows, not ordinary expense-row CRUD.
- Production `accounting_vouchers` has an INSERT-only permission trigger (`enforce_member_permission('expenses')`), an AFTER INSERT audit trigger, and a BEFORE UPDATE OR DELETE immutability trigger. Posted vouchers therefore remain immutable and should be corrected through the existing reversal flow, not generic edit/delete permissions.
- Production `expense_receipts` has an AFTER INSERT OR UPDATE `audit_row()` trigger. Receipt review lifecycle remains accountant-controlled. Do not loosen it to generic staff edit/delete without a separate lifecycle and storage-object audit.
- At the initial inspection point, bill-gallery audit coverage was missing. Subsequent production inspection confirmed `business_bills` exists; migration 0170 now adds its audit trigger. `business_notes` remains absent from the deployed public schema. The historical migration `0021_notebook_and_bill_gallery.sql` is fully commented out and is not evidence that the notes table exists.
- These checks were read-only. No production or staging data, schema, grants, policies, or storage objects were changed.


## Initial HR and rental direct-mutation boundary check (baseline inspected 2026-12-03)

- At baseline, production HR RLS granted manager-scoped UPDATE on `hr_attendance`, `hr_employee_records`, `hr_attendance_policies`, `hr_leave_types`, `hr_salary_structures`, `hr_shift_assignments` and `hr_shifts`; `hr_shift_assignments` also had a manager-scoped DELETE policy. Migrations 0166–0168 below subsequently aligned eligible operations with dedicated `has_permission` keys while retaining lifecycle safeguards.
- HR leave requests have separate employee-pending/cancelled and manager-review update policies, plus approval-balance triggers. Preserve that state machine; do not treat leave approval as generic row editing.
- Payroll items are protected by a BEFORE UPDATE OR DELETE guard; payroll runs have a BEFORE UPDATE guard. Payroll snapshots and run lifecycle must remain protected.
- At baseline, HR audit triggers were absent on the mutable HR tables. Migration 0165 below subsequently attached the existing append-only audit logger to all 12 HR tables.
- Rental RLS uses the separate `rental_private` workspace role model. Existing accountant/owner policies permit selected updates; audit triggers record INSERT/UPDATE on many rental master and operational tables. No general DELETE policies appeared in the production `pg_policies` result, and the rental audit triggers inspected do not cover DELETE. Keep rental audit events and memberships; do not add generic deletes or bypass the workspace role model.
- Rental invoice-line updates are constrained by `rental_private.can_edit_invoice`; invoice updates distinguish owner and accountant and draft/pending states. Preserve these specialized controls.
- The above findings came from production metadata inspection only. No records, schema, RLS policies, grants, or storage objects were changed.

- At baseline, HR authorization was not fully integrated with the newer per-business multi-role resolver. Migrations 0166–0168 below replace the relevant RLS and payroll checks with existing HR permission keys; `hr_is_manager` remains for separate legacy draft/administrative paths not covered by deployed HR CRUD.


## HR audit-trail implementation (migration 0165)

- Added `drizzle/migrations/0165_hrm_audit_trail_coverage.sql` and registered it in the Drizzle journal. It attaches the existing `public.audit_row()` trigger to all 12 production HR tables: attendance, attendance policies, employee records, leave balance entries/overrides/requests/types, payroll items/runs, salary structures, shift assignments and shifts.
- The migration is additive and deliberately does not change RLS, grants, HR rank checks, leave approval rules, payroll guards or any row data. Existing BEFORE guards remain authoritative; AFTER audit triggers record only mutations that actually pass those guards.
- Validated the table/column preconditions and all 12 trigger definitions against staging inside a transaction that was explicitly rolled back. A follow-up query confirmed zero test triggers remained. This was a schema-syntax smoke test only, not a live mutation or end-to-end audit assertion.
- Applied successfully to BizSathi staging and production. Production metadata confirms all 12 HR audit triggers are present. Production/staging migration histories still differ and have not been forcibly reconciled.


## HR role-permission alignment (migrations 0166–0168)

- Replaced rank-only HR RLS checks for employee create/edit/view, attendance create/edit/delete/view, attendance-policy management, leave approval/type management, payroll view/manage, salary maintenance, and shift management with the existing business-scoped multi-role permission keys. Employee exit records, leave approval state transitions, payroll guards, salary history and delegated leave-balance exception rules remain protected.
- Payroll generation now checks `hr.payroll.manage`; marking an approved payroll run paid checks `hr.payroll.approve`. The obsolete one-argument `hr_mark_payroll_paid(uuid)` overload was removed so it cannot bypass the date-aware permission-checked RPC.
- Salary structures remain visible only to payroll managers; the broader `hr.payroll.view` role can view payroll runs/items but not the salary master.
- Migrations 0166, 0167 and 0168 were applied successfully to both BizSathi staging and production. The HR audit coverage migration 0165 was also applied to both. Production metadata confirms all 12 HR audit triggers and only the date-aware payroll-paid function signature remain.
- SQL transaction smoke test for migration 0166 passed on staging before persistent application. Policy/function metadata was read back after production application. No HR business records were changed.


## Catalogue, parties and bill-gallery audit/permission alignment (migrations 0169–0170)

- Migration 0169 aligns `parties`, `products` and `product_variants` UPDATE RLS with the permission triggers already present: customers/suppliers use their respective `.edit` permissions; product and variant updates use `inventory.edit`. No delete policy was added for products, variants or parties because they are linked to inventory and transaction history.
- Migration 0170 adds `audit_row()` coverage for `business_bills` INSERT/UPDATE/DELETE, preserving the storage path and metadata in the immutable audit log when a bill-gallery row is deleted. It does not delete or modify Storage objects.
- Both migrations were smoke-tested on staging inside a rolled-back transaction and then applied successfully to staging and BizSathi production. Production policy metadata was read back after 0169; no product, party, bill or storage records were changed.
- Bill-gallery deletion now removes the private Storage object first, checks errors, and retains the metadata row if Storage deletion fails so the user can retry. There is no asynchronous cleanup queue; if the object is removed but metadata deletion fails, retrying the row deletion is the recovery path.


## Settings permission alignment (migration 0171)

- `business_settings` already had a BEFORE UPDATE trigger enforcing `settings.edit` and an AFTER UPDATE audit trigger, but its RLS UPDATE policy was restricted to administrators. Migration 0171 aligns RLS with the existing business-scoped `settings.edit` permission so configured roles are not blocked by a contradictory admin-only policy.
- Branch and business identity changes remain administrator-only; financial-period updates retain accountant-only access plus closed-period guards. Both retain audit triggers.
- Migration 0171 passed a staging transaction/rollback smoke test and was then applied to staging and BizSathi production. No settings values were changed.

- Follow-up code change in `src/lib/workspace.functions.ts`: bill deletion now removes the private Storage object before deleting metadata, checks the Storage error, and keeps the database row when object removal fails so the user can retry. If metadata deletion fails after the object was removed, the remaining row can be retried; there is still no asynchronous cleanup queue.


## Direct TRUNCATE privilege audit and correction (migration 0173)

- A read-only privilege scan found direct `TRUNCATE` grants to `authenticated` on 11 HR tables and 3 rental tables. The rental loan/payment/other-income tables also had direct `TRUNCATE` for `anon`.
- RLS does not apply to SQL `TRUNCATE`; table-level TRUNCATE bypasses row policies and can erase all rows. These grants were therefore a critical bypass despite the row-level UPDATE/DELETE policies and immutable-ledger triggers.
- Migration 0173 revokes TRUNCATE from `anon` and `authenticated` on the 14 affected HR/rental tables. It does not change row-level INSERT/UPDATE/DELETE permissions, service_role, data, or triggers.
- The migration passed a staging transaction/rollback smoke test, was applied to staging and BizSathi production, and was verified in both: `has_table_privilege(...,'TRUNCATE')` is false for both client roles on all 14 tables.
- A broader scan found no public-schema tables with authenticated write grants but zero RLS policies. A scan across non-system schemas found only four `bizsathi_prelaunch_archive` tables with RLS disabled; none grants anon/authenticated access. They remain private and untouched.

## Commerce, payments, expenses and returns boundary check

- `commerce_documents`, `commerce_payments`, and `commerce_stock_movements` have BEFORE UPDATE/DELETE immutable guards; writes are INSERT-only through guarded permission functions, with append-only audit on documents and payments. Stock movements additionally emit cost events and Auraluxe stock outbox events.
- `accounting_vouchers` are INSERT-only, audited on insert, and protected against UPDATE/DELETE; corrections use reversal records. `commerce_journal_entries` remain read-only to authenticated clients and are service-role written.
- `expense_receipts` are accountant-only inserts/reads, with state changes through confirm/reject RPCs and an audit trigger on INSERT/UPDATE.
- `sale_return_requests` have no direct client write grant; request and review RPCs validate branch/role/quantity, prohibit self-approval, write explicit before/after audit events, and post immutable return documents. Website inventory-return rows are service-role-only, immutable, and audited.
- Rental master/operational rows retain the dedicated `rental_private` workspace role model. No broad DELETE policy was found. Migration 0173 additionally closes the TRUNCATE bypass on rental financial tables.

- Added `supabase/tests/client_truncate_privileges.sql` and wired it into `.github/workflows/sql-security.yml`. The regression test scans every public table and fails if either client role has TRUNCATE. This protects fresh installs and future migrations from reintroducing the bypass.


## Rental workspace metadata audit (migration 0174)

- The rental workspace row itself permits owner-only metadata updates (name, currency, timezone, invoice prefix and due day), but previously had only an `updated_at` trigger and no rental audit event.
- The shared `rental_private.audit_row()` expects a `workspace_id` column, while `rental_workspaces` identifies the workspace by its own `id`. Migration 0174 adds a dedicated SECURITY DEFINER trigger adapter that records before/after snapshots to `rental_audit_events` using `NEW.id` as the workspace and entity ID.
- The migration passed a staging transaction/rollback DDL smoke test and was applied to staging and BizSathi production. No workspace values were changed.


## Default privilege hardening (migration 0175)

- Existing-table TRUNCATE grants were not the whole exposure: PostgreSQL's schema-level default ACL for tables created by the BizSathi migration owner (`postgres`) also included TRUNCATE for `anon` and `authenticated`.
- Migration 0175 revokes only the default TRUNCATE privilege for future tables created by `postgres` in `public`; it leaves all other default privileges unchanged. This is the owner used by the BizSathi migrations and current application tables.
- The default-ACL revocation passed a staging rollback smoke test and was applied to staging and production. The full client-TRUNCATE regression assertion—including current public tables and the `postgres` default table ACL—passed against both environments.


## WhatsApp reminder settings audit (migration 0176)

- The dormant `whatsapp_credit_reminder_settings` table has a business-scoped `settings.edit` policy for ALL mutations, including DELETE, but had no audit trigger.
- Migration 0176 adds a SECURITY DEFINER trigger that records before/after snapshots for INSERT, UPDATE and DELETE using `public.write_audit`, with the business ID as the entity key. It does not enable or configure WhatsApp reminders.
- Applied to BizSathi staging and production after a staging DDL rollback smoke test. A production transaction inserted, updated and deleted a temporary settings row, verified all three audit events and exact snapshots, then rolled back the entire transaction. No setting or audit row was left behind.


## Accountant HR employee-directory boundary (migration 0177)

- The isolated SQL security suite successfully replayed every migration through 0176, then failed `hrm_security.sql`: the default accountant preset could directly read private `hr_employee_records` despite the intended restricted payroll employee projection.
- Root cause: legacy and position accountant role seeds were built from `job_title_denials`, but that template did not deny `hr.employees.view`. The accountant preset therefore inherited the directory permission unintentionally.
- Migration 0177 adds `accountant → hr.employees.view` to the global denial template and removes that permission from existing `legacy_accountant` roles and default `position_accountant` roles. It preserves explicit business-specific accountant templates when they intentionally override the default.
- Accountants retain the restricted payroll projection through `hr_list_payroll_employees` and the separate payroll permissions; this does not grant direct access to full employee records or salary structures.
- Migration 0177 was applied to staging and BizSathi production. Production read-back confirms the denial template exists and the default legacy/position accountant roles no longer grant `hr.employees.view`. The complete SQL security suite is being rerun after this correction.


## Exhaustive schema-wide TRUNCATE closure (migration 0178)

- The isolated full migration replay exposed `hr_employee_drafts`, a legacy/draft HR table present in the repository schema but absent from the current production schema. Its default table ACL inherited client TRUNCATE before migration 0175.
- Rather than maintain a partial table list, migration 0178 revokes TRUNCATE from `anon` and `authenticated` on **all** current tables in `public`. Migration 0175 continues to prevent future tables created by the BizSathi migration owner from inheriting the privilege.
- Migration 0178 was applied to staging and production. The regression test scans all public tables and the migration-owner default ACL; the exact test file passed against staging after the fix.


## Direction correction — universal authority-approved corrections

The earlier "Required implementation pattern" language recommending direct edit/delete for eligible drafts and no routine approval inbox is superseded by the user's explicit requirement for authority-approved edit, cancel and delete requests across every user-creatable record family and module.

The shared workflow must not directly mutate arbitrary tables. Each record family requires an explicit server/database handler that rechecks business/branch scope, permissions, approval separation, current state/version, dependencies and idempotency. Pending and rejected requests are no-ops against source data. Approved changes are applied transactionally and append-only audited. Posted/ledger-impacting records remain immutable and must use their domain-specific reversal, return, void, adjustment or replacement handler.

Coverage is not yet complete. The initial audit above remains a source-level inventory, not proof of universal enforcement. Before release, add a per-record-family matrix covering UI, server function, RPC, RLS/grants/triggers, lifecycle/dependencies, audit evidence and security tests. No universal completion claim is permitted until every user-creatable record family is mapped and tested.


## Vehicle branch-boundary regression validation (2026-12-04)

- PR #316 head `275c6ec730949e9eaa23243e28575602b04f45cf` adds `0184_vehicle_branch_scope_security.sql`.
- Vehicle master, activity, loan, EMI and accounting-link visibility are constrained by the vehicle's accessible branch; inserts are checked against the same branch boundary. SECURITY DEFINER boolean helpers prevent related-table SELECT RLS from being an accidental prerequisite for child-row insert checks.
- The SQL regression fixture includes an accountant with business-level expense permission but no membership in the vehicle's branch and asserts that this actor cannot read or create vehicle records, activity, loans or EMI payments.
- Latest-head CI, Cloudflare migration/package validation, complete ordered migration replay in disposable local Supabase, and Stage 1/2 SQL security tests all passed.
- Staging application and end-to-end staging verification remain blocked until staging's manually applied record-change migrations and tracked repository migration chain are reconciled. This validation did not mutate staging or production.
