# Universal record-change approval coverage matrix

Updated: 2026-12-02

This matrix tracks the whole-application requirement: every user-creatable record and mutable entry must have an authorized, auditable change path. A domain is not complete merely because its UI hides a button. Final database enforcement, domain-specific execution, reviewer UX, and regression coverage are required before activation.

## Shared lifecycle

- Requester submits a typed action, reason, idempotency key, source version, and database-captured before snapshot.
- A different authorized reviewer records an immutable approve/reject decision.
- The approving authority executes through a typed domain adapter; the source mutation and execution evidence are transactionally linked.
- Stale, duplicate, cross-tenant, cross-branch, unauthorized, and self-approved requests fail closed.
- Draft/unposted records may be edited or deactivated only through approved handlers. Posted financial, stock, tax, payroll, payment, and ledger records require their source-specific reversal/replacement/compensating engine.
- Security-governance changes and isolated rental workspaces remain outside generic business-role execution.

## Domain status

| Domain | Audit / implementation status | Activation gate |
|---|---|---|
| Approval foundation | Append-only request, decision and execution evidence; typed registry; decision RPC; scoped RLS and permission guards implemented | Full module coverage and release tests |
| Customers / suppliers | Typed edit, soft-deactivation and credit-limit approval adapters; requester/reviewer UI and database guard implemented | Keep actions inactive until full release gate |
| Product variants | Typed edit adapter, source snapshot, reviewer inbox and requester-side form; SKU, stock, sizes, media and archival deliberately excluded | Product-wide final guards; replace/bridge legacy edit, import, category, publication, image and cleanup paths |
| Product publication | Publication-only outbox and separate sync semantics implemented | Reconcile both Auraluxe receiver paths and test cross-repository end-to-end |
| Quotations | Typed edit request, reviewer inbox, approve/reject and separate execution; conversion retains dedicated transition capability | Action inactive; isolated SQL replay and seeded end-to-end test must pass |
| Commerce documents / invoices | Existing posting engine and immutable document protections audited | Corrections only via source-specific returns/reversal/compensating workflows; complete coverage of all document kinds |
| Payments / receipts | Existing payment posting and reconciliation paths audited | No direct mutation; add typed correction adapters around domain posting rules |
| Payment accounts / movements | Account creation, opening balance, balance adjustments and transfers audited; all balance effects use journal/voucher postings and movement ledger | Preserve append-only movements; corrections via voucher reversal/replacement; audit payment-tag reassignment semantics |
| Accounting vouchers | Existing append-only voucher and reversal model retained | Extend approved reversal/replacement request UI and test all voucher kinds |
| Loyalty memberships / points | Sale-generated memberships, point events and redemptions audited as ledger events | Corrections through source-linked compensating events; never edit/delete posted points |
| Stock / inventory | Existing stock posting, count, receipt and movement ledgers retained | Typed source-specific corrections only; preserve quantity/valuation integrity |
| Cash counter | Open/in/out/close events are append-only, actor/session/branch-scoped | Correct via new compensating events; preserve original counter history and reviewer linkage |
| Rental workspace | Workspace-scoped audit completed; no actions active | Separate workspace_id handlers and membership guards; never infer access from business roles |
| HR / payroll | Audit completed; leave and payroll special workflows retained; no actions active | Employee/attendance/shift adapters; immutable approved payroll snapshots |
| Bills / storage / notes | Audit completed; no actions active | Tombstone + idempotent storage cleanup; resolve business_notes schema discrepancy before adapter |
| Fiscal periods | Existing close/reopen/lock lifecycle audited; period create path identified | Preserve accountant/admin/owner transitions; no generic deletion; test overlap and linked-document dependencies |
| Business settings | Production/staging checks confirm authenticated column UPDATE grants for currency, calendar, fiscal year, VAT and timezone; invoice-branding/QR update functions do not match current authenticated column grants | Per-field typed settings adapter, sensitive-change approval thresholds, QR storage cleanup |
| Business archive | Existing separate archive request/approval lifecycle | Keep dedicated lifecycle; do not route through generic record executor |
| Branch metadata | Read-only staging and production checks confirm authenticated branch metadata UPDATE is administrator-scoped; app currently exposes branch creation/access assignment but no ordinary metadata editor | Typed branch-metadata action, dependency checks and final database guard; branch access/membership changes remain privileged governance |
| Businesses, memberships, roles, platform ownership | Business identity update grants and admin policy identified; membership/ownership remain security-governance boundary | Separate privileged identity/settings and governance workflows; never route ownership or membership through generic executor |
| Remaining operational modules | Coverage still being inventoried | Audit each create/update/delete/cancel path and database privileges before marking complete |

## Release blockers

1. Finish source-path inventory for every remaining module and map every mutation to a typed handler or an explicitly retained domain workflow.
2. Implement database guards before relying on UI restrictions; no legacy direct mutation path may bypass approvals.
3. Complete reviewer inbox/decision/execution UX for each domain and preserve permission redaction.
4. Add source-specific integration tests for stale versions, self-approval, tenant/branch/workspace isolation, idempotency, concurrency, immutable evidence, and reversal linkage.
5. Run full migration replay, SQL security suite, unit/component tests, lint and production build on the final PR head.
6. Review production/staging migration parity and deployment target; do not apply approval migrations to the separate Auraluxe storefront project.
7. Keep all action registry entries inactive until the corresponding domain's release gates pass.

## Environment and release posture

- Staging project: BizSathi staging only.
- Production project: BizSathi production only; read-only inspection so far.
- Auraluxe storefront database is separate and must not receive BizSathi migrations.
- No production migration or Cloudflare deployment is authorized by this implementation branch.
- PR #294 remains draft and unmerged until universal coverage and release gates are complete.
