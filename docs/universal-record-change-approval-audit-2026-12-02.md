# Universal record-change approval: repository audit checkpoint

Audit date: 2026-12-02
Status: implementation not yet complete; no production changes made.

## Confirmed mutation paths inspected

| Area | Current mutation path | Current behavior | Universal approval status |
|---|---|---|---|
| Workspace notes | `src/lib/workspace.functions.ts` — `saveNote`, `deleteNote` | Direct authenticated-session INSERT/UPDATE/DELETE against `business_notes`; RLS is the current gate | Not integrated |
| Workspace bills | `src/lib/workspace.functions.ts` — `registerBill`, `saveBillMeta`, `deleteBill` | Direct INSERT/UPDATE/DELETE; delete also removes the storage object | Not integrated; storage deletion needs an approved transactional/outbox strategy |
| Product categories | `src/lib/workspace.functions.ts` — `renameItemCategory` | Direct bulk UPDATE of product category values | Not integrated; merge/rename needs affected-row snapshot |
| Product variants | `src/lib/inventory.functions.ts` — `editVariant` | Direct UPDATE of mutable catalogue fields; catalogue sizes are explicitly mastered by Auraluxe and excluded from this update | Not integrated |
| Unused product SKUs | `src/lib/inventory.functions.ts` — `deleteUnusedProductSkus` | Calls `delete_unused_product_skus` RPC after preview | Not integrated; must preserve dependency checks and archive/delete semantics |
| Parties | `src/lib/inventory.functions.ts` — `saveParty` | Direct INSERT/UPDATE after administrator check | Not integrated |
| Website publication | `src/lib/inventory.functions.ts` — `setWebsitePublication` | Direct UPDATE of publication flag after administrator check | Not integrated; decide whether routine publication toggle is an approved sensitive edit |
| Catalogue import | `src/lib/inventory.functions.ts` — `saveCatalogue`, `importCatalogueBranchStock` | Calls catalogue/stock RPCs; import can change catalogue rows and post opening stock | Not integrated; split master-data edits from append-only stock posting |
| Stock operations | `src/lib/inventory.functions.ts`, `src/lib/sheet-stock-in.functions.ts` — `postStock` and import flows | Calls serialized `post_stock_request` RPC | Must use source-linked stock reversal/adjustment workflow, never edit ledger rows |
| Sales/POS documents | `src/lib/commerce.functions.ts` — `confirmDocument` | Calls `post_commerce_document` | Posted documents immutable; correction must use source-linked return/reversal/replacement adapter |
| Payments/refunds | `src/lib/commerce.functions.ts` — `recordPayment`; `src/lib/accounts.functions.ts` — `recordPaymentTagged` | Calls commerce payment posting RPCs | Posted payment events immutable; correction must use refund/reversal workflow |
| Cash counter events | `src/lib/commerce.functions.ts` — `recordCounter` | Calls `post_cash_counter_event` | Append-only; correction must be compensating event |
| Account-tagged sales | `src/lib/accounts.functions.ts` — `confirmDocumentTagged` | Calls `post_commerce_document_with_accounts` | Posted document/journal evidence immutable; correction through posting engine |
| Manual accounting vouchers | `src/lib/vouchers.functions.ts` — `postVoucher` | Calls `post_accounting_voucher`; existing full voucher-only reversal path | Preserve existing reversal engine and add approval/history orchestration |
| Sale returns | `drizzle/migrations/0069_sale_return_approval_queue.sql` | Existing branch-scoped request/review flow; different reviewer, locked request, quantity revalidation and existing posting engine | Existing specialized workflow; preserve and map to central history |
| Inventory counts | Migrations 0050, 0055, 0059, 0078 | Review and separate stock-adjustment confirmation | Existing specialized workflow; preserve and map to central history |
| Website physical returns | Migrations 0108 and 0142 | Read-only candidate list; service-only idempotent acceptance path | Existing specialized workflow; preserve and map to central history |
| Inventory cost evidence | Migration 0141 | Append-only cost events and approvals | Immutable evidence; corrections must append reversal/replacement evidence |

## Security and architecture constraints confirmed

- `AGENTS.md` requires tenant tables to be business-scoped, RLS protected, and least-privilege granted. It explicitly warns that default grants may otherwise give authenticated users full write access.
- Branch-scoped data must use `can_access_branch` and operation-specific authority checks.
- Financial/posted records must use `ON DELETE RESTRICT`, not cascading deletion.
- Existing commerce posting uses authenticated database RPCs, shared business locks and open-period row locks. Generic dynamic SQL mutation is not an acceptable substitute.
- Existing audit logs are append-only, but they do not by themselves provide a universal request → independent approval → domain execution lifecycle.
- Migration 0142 is the latest numbered migration found during this checkpoint. No later numbered migration was found by repository search.
- The code paths above are confirmed examples, not an exhaustive mutation inventory. Search results are not sufficient to prove that all UI, API, RPC, trigger, storage, scheduled-job and service-role write paths have been found.

## Coverage still required before implementation can be called universal

This checkpoint is deliberately not a complete mutation inventory. The following must still be traced from UI through server function/RPC to database enforcement and tests:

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
