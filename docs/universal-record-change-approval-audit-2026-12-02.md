# Universal record-change approval: repository audit checkpoint

Audit date: 2026-12-02
Status: implementation not yet complete; no production changes made.

## Confirmed mutation paths inspected

| Area | Current mutation path | Current behavior | Universal approval status |
|---|---|---|---|
| Workspace notes | `src/lib/workspace.functions.ts` — `saveNote`, `deleteNote` | Direct authenticated-session INSERT/UPDATE/DELETE against `business_notes`; RLS is the current gate | Not integrated |
| Workspace bills | `src/lib/workspace.functions.ts` — `registerBill`, `saveBillMeta`, `deleteBill` | Direct INSERT/UPDATE/DELETE; delete also removes the storage object | Not integrated; storage deletion needs an approved transactional/outbox strategy |
| Product categories | `src/lib/workspace.functions.ts` — `renameItemCategory` | Direct bulk UPDATE of product category values | Not integrated; merge/rename needs affected-row snapshot |
| Product variants | `src/lib/inventory.functions.ts` — `editVariant` | Direct UPDATE of mutable catalogue fields; catalogue sizes are mastered by Auraluxe and are excluded | Not integrated |
| Unused product SKUs | `src/lib/inventory.functions.ts` — `deleteUnusedProductSkus` | Calls `delete_unused_product_skus` RPC after preview | Not integrated; preserve dependency checks and archive/delete semantics |
| Parties | `src/lib/inventory.functions.ts` — `saveParty`; `src/lib/sales-cash-flow.functions.ts` — `saveCreditLimit` | Direct INSERT/UPDATE after administrator checks | Not integrated |
| Website publication | `src/lib/inventory.functions.ts` — `setWebsitePublication` | Direct UPDATE of publication flag after administrator check | Not integrated; decide whether routine publication toggle is an approved sensitive edit |
| Catalogue import | `src/lib/inventory.functions.ts` — `saveCatalogue`, `importCatalogueBranchStock` | Calls catalogue/stock RPCs; import can change catalogue rows and post opening stock | Not integrated; split master-data edits from append-only stock posting |
| Product images | `src/lib/product-images.functions.ts` | Reads current image path then updates product image reference; old object is intentionally retained because media may be shared | Not integrated; do not delete media without reference-aware cleanup |
| Sales/POS documents | `src/lib/commerce.functions.ts` — `confirmDocument` | Calls `post_commerce_document` | Posted documents immutable; correction must use source-linked return/reversal/replacement adapter |
| Payments/refunds | `src/lib/commerce.functions.ts` — `recordPayment`; `src/lib/accounts.functions.ts` — `recordPaymentTagged` | Calls commerce payment posting RPCs | Posted payment events immutable; correction must use refund/reversal workflow |
| Cash counter events | `src/lib/commerce.functions.ts` — `recordCounter` | Calls `post_cash_counter_event` | Append-only; correction must be compensating event |
| Account-tagged sales | `src/lib/accounts.functions.ts` — `confirmDocumentTagged` | Calls `post_commerce_document_with_accounts` | Posted document/journal evidence immutable; correction through posting engine |
| Manual accounting vouchers | `src/lib/vouchers.functions.ts` — `postVoucher` | Calls `post_accounting_voucher`; existing voucher reversal path | Preserve existing reversal engine and add approval/history orchestration |
| Payment accounts | `src/lib/accounts.functions.ts` — `createAccount`, `adjustAccount`, `transferBetweenAccounts` | Dedicated RPCs create accounts, post adjustments and transfers | Not integrated; adjustment/transfer must remain source-linked ledger operations and preserve account/period/branch validation |
| Financial-year status | `src/lib/fiscal-year.functions.ts` — `setFiscalYearStatus` | Calls `set_financial_period_status`; database policy distinguishes accountant close, admin reopen and owner lock | Existing privileged state transition; integrate as approval-governed configuration action without weakening period locks |
| Expense receipt intake | `src/lib/receipts.functions.ts` — `scanReceipt`, `confirmReceipt`, `rejectReceipt`; migrations `0020_expense_receipts.sql`, `0094_expense_receipts_private_bucket.sql` | Upload creates receipt row and storage object; confirm/reject use dedicated RPCs | Not integrated; preserve receipt review lifecycle and storage object on approved rejection/correction |
| Google Sheets stock-in | `src/lib/sheet-stock-in.functions.ts` — `syncSheetStock` | Admin-triggered idempotent stock posting plus external sheet status write and optional website sync | Not integrated; external sheet status and posted stock event require retry-safe outbox/compensation, not generic row edit |
| Financial periods/settings | `src/lib/commerce.functions.ts` — `createTradingPeriod`, `saveTradingSettings`, `saveInvoiceBranding` | Direct INSERT/UPDATE after accountant/admin checks | Not integrated; period close/open and tax-setting changes require distinct high-authority policy |
| Payment QR settings | `src/lib/sales-cash-flow.functions.ts` — `savePaymentQr` | Validates business-owned image then updates business settings | Not integrated; storage upload/delete consistency needs explicit treatment |
| HR employee records | `src/lib/hrm.functions.ts` — `createHrmEmployee`, `updateHrmEmployee` | Direct INSERT/UPDATE of employment details, including termination and settlement fields | Not integrated; employment status changes and payroll dependencies need distinct policy |
| HR attendance | `src/lib/hrm.functions.ts` — `clockHrmAttendance`, `saveHrmAttendance`, attendance policy upsert | RPC clock-in/out plus direct attendance UPSERT and policy UPSERT | Not integrated; clock events and retrospective corrections must be distinguished |
| HR leave | `src/lib/hrm.functions.ts` — leave-type creation, leave-balance adjustment RPC, leave requests and review RPC | Direct creation plus append-style balance ledger and specialised leave review | Preserve existing leave approval and ledger; corrections should append balance entries |
| HR shifts/payroll | `src/lib/hrm.functions.ts` — shift creation/assignment, salary structure upsert, payroll generation/review | Direct create/upsert and specialized payroll processing | Not integrated; payroll-run finalization must use a compensating/correction workflow |
| Rental workspace records | `src/lib/rental.functions.ts` — properties, units, tenants, agreements, charge types, expenses and other income | Direct INSERT/UPDATE across independent rental tables | Not integrated; rental workspace has its own membership roles and workspace scope, not business_id |
| Rental agreement dependencies | `src/lib/rental.functions.ts` — `saveRentalAgreement` | Saves agreement then separately updates linked unit occupancy | Not integrated; currently two-step behavior needs a single transactional approved adapter |
| Rental invoices/payments | `src/lib/rental.functions.ts` — rental billing and payment workflows | Financial rental records with status/payment dependencies | Requires domain-specific void/reversal and linked-payment validation |
| Rental expenses and meter readings | `src/lib/rental.functions.ts` — `saveRentalExpense`, `saveRentalMeterReading` | Direct insert/update in workspace-scoped tables | Not integrated; expense changes affect reports and readings can affect billed charges |
| Rental other income | `src/lib/rental.functions.ts` — `saveRentalOtherIncome`; migration `0137_rental_cashflow_and_loans.sql` | Direct insert into `rental_other_income`; append audit trigger exists | Not integrated; income is financial evidence and needs correction/compensation, not destructive edit |
| Rental loans and EMI payments | `src/lib/rental.functions.ts` — `saveRentalLoan`, `recordRentalLoanPayment`; migration `0137_rental_cashflow_and_loans.sql` | Loan insert; payment insert followed by update of loan next due date; payment ledger rows have insert-only RLS | Not integrated; payment + due-date update must be atomic and corrections must preserve payment history |
| HR draft employees | `src/lib/hrm-draft-employees.functions.ts` — `createHrmDraftEmployee` | Inserts into `hr_employee_drafts` after HR manager check | Not integrated; draft lifecycle is distinct from activated employee record; inspect approval/activation path before adapter |
| Website inventory returns | `src/lib/website-inventory-returns.functions.ts` — `acceptWebsiteInventoryReturn`; migrations `0142_website_inventory_return_review.sql`, `0143_harden_website_return_review_acl.sql` | Candidate listing is read-only; acceptance uses service-role RPC after business role and branch checks | Existing reviewed return path; preserve review and idempotency, map evidence into central audit without duplicating posting |
| Website catalogue collections | `src/lib/website-collections.functions.ts` — `loadAuraluxeCollections`, `saveAuraluxeCollections` | Admin-authorized collection sync and save flow | Not integrated; inspect external catalogue sync side effects and preserve Auraluxe authority |
| Security review records | `src/lib/security.functions.ts` — `addFinding`, `appendReviewEvent`, `analyzeFinding`, `resumeAiReviews` | Appends events to `security_review_events`; analysis and AI pause/resume also append audit-like records | These are append-only security evidence and privileged controls, not generic editable records; preserve append-only semantics |
| Purchase orders and procurement | `src/lib/purchase-orders.ts` and commerce purchase/goods-receipt posting | Purchase-order helper is not itself a mutation server function; confirmed purchases and goods receipts post through commerce RPCs | Confirmed stock/financial events require source-linked reversals; separately trace all purchase-order UI/API persistence before declaring coverage |
| Quotations | `src/lib/sales-cash-flow.functions.ts` — `saveQuotation`, `convertQuotation` | Calls `save_quotation` and `convert_quotation` RPCs; converted quotations are locked in the posting function | Existing revision/lock controls; add approval orchestration without weakening conversion guards |
| Sale returns | `drizzle/migrations/0069_sale_return_approval_queue.sql` | Existing branch-scoped request/review flow; different reviewer, locked request, quantity revalidation and existing posting engine | Existing specialized workflow; preserve and map to central history |
| Inventory counts | Migrations 0050, 0055, 0059, 0078 | Review and separate stock-adjustment confirmation | Existing specialized workflow; preserve and map to central history |
| Website physical returns | Migrations `0108_website_inventory_accepted_returns.sql`, `0142_website_inventory_return_review.sql` and `0143_harden_website_return_review_acl.sql` | Read-only candidate list; service-only idempotent acceptance path | Existing specialized workflow; preserve and map to central history |
| Inventory cost evidence | Migration `0141_inventory_costing_ledger.sql` | Append-only cost events and approvals | Immutable evidence; corrections must append reversal/replacement evidence |

### Privileged control-plane records

- `src/lib/team-access.functions.ts` additionally creates/revokes team invitations and grants/revokes branch delegations through dedicated RPCs. These changes alter authority boundaries and require a dedicated security-governance workflow, not the ordinary record-change adapter.
Business registration, branch creation, invitations, member activation/removal, role templates, custom access-role definitions/assignments, member permission denials and branch grants are mutated through `src/lib/business.functions.ts` and security RPCs. These are not ordinary business data rows: they require a dedicated owner/admin governance policy with escalation protection, actor separation where appropriate, and immutable security audit. They must not be granted to the generic record adapter. Authentication profiles, memberships, role assignments, branch access, platform-owner records and internal security controls remain separately governed.

## Scope distinctions

- User-created business records and business configuration are in scope.
- Rental workspaces use a separate `workspace_id` and `rental_memberships` role model. They cannot safely be treated as ordinary `business_id` rows; central orchestration needs a scope adapter and must not mix these tenant domains.
- Authentication profiles, security memberships/role assignment, branch access, platform-owner records and internal security controls need their own privileged administration policies; they must not be routed through a generic business-record executor.
- Service-role integrations and scheduled syncs are not user approval requests, but must be separately inventoried, authenticated, idempotent and audited. Example: the public Auraluxe product-image sync updates product image references using a service-role client.
- System cleanup (for example, login-throttle retention) is not a user-created record change and should remain a narrowly scoped maintenance function.
- `src/lib/website-sync.server.ts` and `src/lib/auraluxe-import-trigger.ts` are service-side integration surfaces; their write effects must be followed into their RPCs/triggers and protected by integration authentication, idempotency and append-only sync evidence. They are not user-requested edits and must not be exposed through the normal approval inbox.
- Existing module-specific approvals remain authoritative for their domain until a reviewed migration maps their request/decision history into the common audit view. Do not duplicate execution or bypass them.

## Security and architecture constraints confirmed

- `AGENTS.md` requires tenant tables to be business-scoped, RLS protected, and least-privilege granted. It warns that default grants may otherwise give authenticated users full write access.
- Branch-scoped data must use `can_access_branch` and operation-specific authority checks.
- Financial/posted records must use `ON DELETE RESTRICT`, not cascading deletion.
- Existing commerce posting uses authenticated database RPCs, shared business locks and open-period row locks. Generic dynamic SQL mutation is not an acceptable substitute.
- Existing audit logs are append-only, but they do not by themselves provide a universal request → independent approval → domain execution lifecycle.
- Rental management is a separate tenant scope and needs a workspace-aware approval policy rather than an assumption that every record belongs to a BizSathi business.
- Migration filenames cited in this checkpoint were verified against the repository tree and file contents. The repository contains multiple same-numbered historical migration files; follow the checked-in migration journal and deployment history rather than assuming numeric filename uniqueness. The audit remains incomplete overall; a verified filename does not establish that all mutation paths for that module have been found.
- The paths above are confirmed examples, not an exhaustive mutation inventory. Search results are not sufficient to prove that all UI, API, RPC, trigger, storage, scheduled-job and service-role write paths have been found.


- The existing migration `0099_auraluxe_workspace_only_guard.sql` intentionally restricts `business_role_rank` and `has_permission` to the canonical Auraluxe business ID. Non-Auraluxe business IDs resolve to rank 0. This approval work preserves that established boundary and does not widen business access. Rental remains a separate workspace scope. Any future multi-business expansion needs a separate authorization review and cross-business regression before changing this guard.
## Evidence snapshot read-gate hardening (2026-12-02)

- The shared evidence read resolver now fails closed for every business domain except parties until that domain registers an explicit snapshot-read policy. This prevents a future adapter from exposing PII or confidential payloads merely because a user is a high-rank reviewer.
- Rental evidence reads require active `rental_private.is_member(workspace_id)` membership before allowing the requester or owner/accountant reviewer to read snapshots. A former workspace member cannot read old snapshots after membership removal.
- The foundation SQL regression now asserts that an unregistered synthetic domain's request snapshot is not readable through the helper or direct RLS table SELECT. Both foundation and party SQL tests pass on staging; the full isolated migration replay/security workflow also passed.
- New domain adapters must add a least-privilege read resolver before any action is activated.

## Party adapter final-mutation hardening (2026-12-02)

- Customer and supplier edits/deactivations plus customer credit-limit changes now have distinct typed action registrations. Credit limit is a dedicated customer edit action, not an unrestricted field in the contact edit payload.
- The source-kind request guard requires the matching customer/supplier view permission. The inbox and direct evidence RLS policies use a shared tenant-aware read gate, so reviewers/requesters without the relevant source view permission cannot read contact snapshots.
- Deactivation requires both the registered delete permission and the matching edit permission because the existing parties update trigger enforces the edit permission. This avoids approval succeeding only to fail at execution.
- Direct authenticated table updates are blocked at both grants and RLS: authenticated UPDATE privilege is revoked and the parties_edit policy is dropped. A separate private transaction-bound capability row allows the SECURITY DEFINER adapter to perform the one approved update in its transaction; the BEFORE UPDATE guard rejects all other updates. The capability schema/table are not accessible to API roles.
- The Contacts UI supports contact edit/deactivation requests, scoped inbox/history, independent review, execution and retry. The credit-limit editor requires a reason and submits an approval request instead of directly changing the party row.
- Staging regression test supabase/tests/party_record_change_adapter.sql passed after the final hardening migrations. It covers requester/reviewer view permissions, direct evidence-read isolation, idempotency, approved edit, consent preservation, stale-source rejection, deactivation permission ceiling, soft deactivation, and approved credit-limit change. Fixtures and action activation roll back.
- The five party registry actions remain inactive in staging; no production schema, data, permission, stock or financial balance was changed.

## Rental workspace adapter audit (2026-12-02)

- Rental is a separate `workspace_id` scope using `rental_memberships` and `rental_private.has_role`; it must never inherit business membership or branch authority.
- Staging confirms workspace-composite foreign keys with `ON DELETE RESTRICT` across properties, units, tenants, agreements, charge rules, invoices, invoice lines, payments, deposits, expenses, loans, loan payments and meter readings.
- Existing `rental_private.audit_row()` triggers append before/after evidence for mutable rental rows. Payment, deposit, other-income and loan-payment records are append-oriented or insert-only; invoice and payment workflows retain dedicated RPC/state controls.
- The current server functions directly update properties, units, tenants, agreements, charge types/rules, meter readings and expenses under workspace owner/accountant roles. These require typed request/execution adapters before universal enforcement can be claimed.
- Two coupled paths need transactional handling: agreement save plus unit occupancy update; loan-payment insert plus loan schedule/status update. These are currently separate client/server database operations and must become atomic/idempotent before approval adapters are enabled.
- Workspace/member ownership, archive status and membership changes are security control-plane operations and remain outside ordinary record-change handlers.
- Full table-by-table design and dependencies are recorded in `docs/rental-record-change-adapter-findings-2026-12-02.md`. No rental action, table, policy, membership, data or balance was changed by this audit.

## Next module audit: product catalogue (2026-12-02)

- `public.product_variants` and `public.products` both currently grant authenticated UPDATE and have admin-only UPDATE policies. Their `perm_variant` / `perm_product` triggers additionally enforce the `inventory` permission. Neither table has an approved-change execution guard yet.
- Direct product-variant edit path: `editVariant` in `src/lib/inventory.functions.ts` writes name, SKU, model code, barcode, unit, selling price, purchase price (only with `other.purchase_price`), MRP, wholesale price, reorder level and active status. It must preserve Auraluxe as size/variant master; this path does not write `catalogue_sizes`.
- Bulk mutation paths: `save_catalogue_variant` and `import_catalogue_branch_stock` are SECURITY DEFINER RPCs that insert or update both product and variant rows. They also update `products.catalogue_sizes`, so they must be reconciled with the Auraluxe size-master rule before any write lock or approval adapter is activated. The import path may also post stock adjustments through the existing posting engine.
- Other product mutation paths: `renameItemCategory` bulk-updates products.category; `setWebsitePublication` updates products.website_published; product-image functions update products.image_path. These require typed actions and must preserve the Auraluxe catalogue outbox and existing image-retention behavior.
- Deletion path: `delete_unused_product_skus` is a SECURITY DEFINER RPC. It rechecks zero stock, document references, reservations, returns, counts, sync outbox and foreign-key references; writes `product_cleanup_audit`; deletes the variant and may delete the parent product when it has no remaining variants. This specialized safety contract must be bridged into an approved compound operation, not bypassed with a generic delete.
- `product_variants` has stable `catalogue_serial` assignment (updates preserve the serial), an Auraluxe catalogue outbox trigger, audit trigger, tenant guard and updated_at trigger. Approved execution must preserve all of them.
- No product/product-variant action has been registered or activated. Do not revoke UPDATE or activate a partial adapter until the individual edit, bulk-import, publication, category, image, and safe-cleanup paths are covered. The next implementation unit is a typed catalogue coordinator that separates product master fields, variant commercial fields, Auraluxe-owned size data, stock postings, and the existing unused-SKU cleanup flow.
## HR module adapter audit (2026-12-02)

- HR is business-scoped with branch-linked employee, attendance and shift-assignment records. Existing authority includes business HR managers, payroll managers and a narrow delegated branch-manager leave override path.
- Staging confirms `ON DELETE RESTRICT` dependencies from attendance, leave requests/balances, salary structures, payroll items and shift assignments to employees, branches, leave types, shifts and payroll runs. Employee hard deletion is unsafe.
- Existing special workflows must remain authoritative: leave review plus leave-balance ledger triggers, delegated balance adjustment RPC, payroll generation/approval/payment RPCs, and immutable payroll item/run triggers.
- Direct mutable paths remain for employee records, attendance/policy, leave types, shifts, shift assignments and salary structures. Shift assignments have a direct manager DELETE policy; this is an explicit approval gap. Attendance corrections and manager edits need source-punch/audit preservation.
- Leave-balance entries are ledger evidence; payroll snapshots become immutable after approval. Corrections require ledger or payroll-domain compensating operations, not direct row edits.
- Staging showed no general before/after audit trigger across several mutable HR master/operational tables; future adapters must append central execution evidence atomically while retaining existing leave/payroll guards.
- Detailed boundaries are recorded in `docs/hr-record-change-adapter-findings-2026-12-02.md`. No HR action, table, policy, employee, leave balance, payroll run or payment was changed by this audit.

## Bills, attachments and notes audit (2026-12-02)

- `business_bills` is business-scoped, has a unique tenant-prefixed storage path and staff/uploader/admin RLS. The private `bills` bucket separately enforces business-prefix read/upload/delete rules.
- `saveBillMeta` directly updates caption/date. `deleteBill` deletes the metadata row before attempting storage-object removal and ignores storage cleanup errors. A future approved delete needs a tombstone plus idempotent cleanup/outbox; it must not remove the object before approval or lose the bill evidence if storage deletion fails.
- `business_bills` has no database audit triggers in staging. The typed adapter must provide before/after request/execution evidence and preserve uploader/admin authority and bucket checks.
- The current app code references `public.business_notes`, but staging confirms that table is absent. Do not implement a notes adapter until the staging/production schema mismatch is reconciled.
- Details are in `docs/workspace-bills-record-change-adapter-findings-2026-12-02.md`. No bill row, storage object, bucket policy or production data was changed by this audit.

## Coverage still required before implementation can be called universal

Trace every feature from UI through server function/RPC to database enforcement and tests, including:

- Sales, POS, purchases, purchase orders, bills and supplier credits.
- Receipts, payments, refunds, expenses, income, cash/bank events, manual vouchers and account adjustments.
- Stock adjustments, transfers, disposals, opening stock, count corrections and website inventory events.
- Employees, roles, attendance, leave, payroll, loans, rentals and business settings.
- Every remaining user-creatable note, document, attachment, party, product, category, variant and module-specific record.
- Direct table grants, triggers, SECURITY DEFINER functions, storage operations, background jobs and service-role mutation paths.
- Future-module registration enforcement and end-to-end requester/approver/branch/business/workspace/stale/duplicate/concurrency/closed-period tests.

## Next safe implementation boundary

Do not add a generic table-name/JSON mutation executor. First finish the mutation inventory and define typed domain adapters that call existing business posting functions. A central request and immutable decision ledger can coordinate these adapters, but must not bypass source-specific validation, branch access, financial-period locks, stock serialization, dependent-record restrictions or storage consistency. Business and rental-workspace scopes must remain isolated.

No production migration, business data, membership, permission, financial balance, stock balance or deployment has been changed. The approval foundation and typed party hardening migrations have been applied and exercised on the dedicated staging database only; the production database remains unchanged.
