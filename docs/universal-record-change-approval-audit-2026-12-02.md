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
| Financial periods/settings | `src/lib/commerce.functions.ts` — `createTradingPeriod`, `saveTradingSettings`, `saveInvoiceBranding` | Direct INSERT/UPDATE after accountant/admin checks | Not integrated; period close/open and tax-setting changes require distinct high-authority policy |
| Payment QR settings | `src/lib/sales-cash-flow.functions.ts` — `savePaymentQr` | Validates business-owned image then updates business settings | Not integrated; storage upload/delete consistency needs explicit treatment |
| HR employee records | `src/lib/hrm.functions.ts` — `updateHrmEmployee` | Direct UPDATE to employee record after server-side access checks | Not integrated; employee/payroll dependencies and privacy scopes must be preserved |
| Rental agreements/units | `src/lib/rental.functions.ts` | Creates/updates rental agreements and updates linked unit occupancy | Not integrated; agreement and occupancy must be corrected atomically |
| Quotations | `src/lib/sales-cash-flow.functions.ts` — `saveQuotation`, `convertQuotation` | Calls `save_quotation` and `convert_quotation` RPCs; converted quotations are locked in the posting function | Existing revision/lock controls; add approval orchestration without weakening conversion guards |
| Sale returns | `drizzle/migrations/0069_sale_return_approval_queue.sql` | Existing branch-scoped request/review flow; different reviewer, locked request, quantity revalidation and existing posting engine | Existing specialized workflow; preserve and map to central history |
| Inventory counts | Migrations 0050, 0055, 0059, 0078 | Review and separate stock-adjustment confirmation | Existing specialized workflow; preserve and map to central history |
| Website physical returns | Migrations 0108 and 0142 (migration filename needs verification from repository tree) | Read-only candidate list; service-only idempotent acceptance path | Existing specialized workflow; preserve and map to central history |
| Inventory cost evidence | Migration 0141 (migration filename needs verification from repository tree) | Append-only cost events and approvals | Immutable evidence; corrections must append reversal/replacement evidence |

## Scope distinctions

- User-created business records and business configuration are in scope.
- Authentication profiles, security memberships/role assignment, branch access, platform-owner records and internal security controls need their own privileged administration policies; they must not be routed through a generic business-record executor.
- Service-role integrations and scheduled syncs are not user approval requests, but must be separately inventoried, authenticated, idempotent and audited. Example: the public Auraluxe product-image sync updates product image references using a service-role client.
- System cleanup (for example, login-throttle retention) is not a user-created record change and should remain a narrowly scoped maintenance function.
- Existing module-specific approvals remain authoritative for their domain until a reviewed migration maps their request/decision history into the common audit view. Do not duplicate execution or bypass them.

## Security and architecture constraints confirmed

- `AGENTS.md` requires tenant tables to be business-scoped, RLS protected, and least-privilege granted. It warns that default grants may otherwise give authenticated users full write access.
- Branch-scoped data must use `can_access_branch` and operation-specific authority checks.
- Financial/posted records must use `ON DELETE RESTRICT`, not cascading deletion.
- Existing commerce posting uses authenticated database RPCs, shared business locks and open-period row locks. Generic dynamic SQL mutation is not an acceptable substitute.
- Existing audit logs are append-only, but they do not by themselves provide a universal request → independent approval → domain execution lifecycle.
- The migration number/name references above are provisional where the repository file path could not be re-fetched; do not treat a migration number as verified solely from a previous search excerpt.
- The paths above are confirmed examples, not an exhaustive mutation inventory. Search results are not sufficient to prove that all UI, API, RPC, trigger, storage, scheduled-job and service-role write paths have been found.

## Coverage still required before implementation can be called universal

Trace every feature from UI through server function/RPC to database enforcement and tests, including:

- Sales, POS, quotations, purchases, purchase orders, bills and supplier credits.
- Receipts, payments, refunds, expenses, income, cash/bank events, manual vouchers and account adjustments.
- Stock adjustments, transfers, disposals, opening stock, count corrections and website inventory events.
- Employees, roles, attendance, leave, payroll, loans, rentals and business settings.
- Every remaining user-creatable note, document, attachment, party, product, category, variant and module-specific record.
- Direct table grants, triggers, SECURITY DEFINER functions, storage operations, background jobs and service-role mutation paths.
- Future-module registration enforcement and end-to-end requester/approver/branch/business/stale/duplicate/concurrency/closed-period tests.

## Next safe implementation boundary

Do not add a generic table-name/JSON mutation executor. First finish the mutation inventory and define typed domain adapters that call existing business posting functions. A central request and immutable decision ledger can coordinate these adapters, but must not bypass source-specific validation, branch access, financial-period locks, stock serialization, dependent-record restrictions or storage consistency.

No migration has been applied to Supabase. No business data, memberships, permissions, financial balances, stock balances or deployments have been changed.
