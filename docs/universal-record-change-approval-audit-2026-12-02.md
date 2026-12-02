# Universal record-change approval: repository audit checkpoint

Audit date: 2026-12-02
Status: implementation not yet complete; no production changes made.

## Confirmed mutation paths inspected

| Area | Current mutation path | Current behavior | Universal approval status |
|---|---|---|---|
| Workspace notes | `src/lib/workspace.functions.ts` — `saveNote`, `deleteNote` | Direct authenticated-session UPDATE/DELETE against `business_notes`; RLS is the current gate | Not integrated |
| Workspace bills | `src/lib/workspace.functions.ts` — `registerBill`, `saveBillMeta`, `deleteBill` | Direct INSERT/UPDATE/DELETE; delete also removes the storage object | Not integrated; storage deletion needs an approved transactional/outbox strategy |
| Product categories | `src/lib/workspace.functions.ts` — `renameItemCategory` | Direct bulk UPDATE of product category values | Not integrated; merge/rename needs affected-row snapshot |
| Product variants | `src/lib/inventory.functions.ts` — `editVariant` | Direct UPDATE of mutable catalogue fields | Not integrated |
| Unused product SKUs | `src/lib/inventory.functions.ts` — `deleteUnusedProductSkus` | Calls `delete_unused_product_skus` RPC | Not integrated; must preserve dependency checks and archive/delete semantics |
| Parties | `src/lib/inventory.functions.ts` — `saveParty` | Direct INSERT/UPDATE after administrator check | Not integrated |
| Website publication | `src/lib/inventory.functions.ts` — `setWebsitePublication` | Direct UPDATE of publication flag | Not integrated; assess whether routine publication toggle is a sensitive edit or excluded by explicit policy |
| Stock and commerce | Migrations 0006 and later posting functions | Commerce documents, payments, stock movements, journal entries and cash events are append-only/immutable | Must use source-linked correction/reversal adapters; never generic UPDATE/DELETE |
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
- Migration 0142 is the latest numbered migration found during this checkpoint. No 0143/0144 migration was found by repository search.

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
