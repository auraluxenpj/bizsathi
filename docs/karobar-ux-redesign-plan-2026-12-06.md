# BizSathi mobile-first Karobar UX alignment plan

**Decision:** Follow Karobar's mobile interaction model closely. The primary users are the owner and team members who use Karobar on phones for roughly 90% of their daily work. Keep BizSathi branding, existing capabilities, routes, permissions and business logic.

**Approved scope:** Redesign the mobile experience across all existing modules. Desktop has already been worked on and is out of scope for redesign; preserve its current layout and behavior. Tablet layouts should remain responsive and usable, but mobile is the design priority.

## 1. Verified baseline

- Repository: `auraluxenpj/bizsathi`; GitHub `main` is the source of truth.
- Frontend/runtime: React 19, TanStack Start/Router, Vite, Bun and Cloudflare Workers.
- Data/auth: Supabase. Production app configuration points to project `efcxhbyaazfvpbaxyvpu`; `vtqrygqprjvlytwjdpov` is named `bizsathi-staging-auraluxe`.
- Cloudflare config names the existing production Worker `bizsathi-migration` and a separate `bizsathi-pwa-preview` preview Worker.
- The app already has a Karobar-inspired mobile dashboard component (`KarobarHome`), a green/ivory theme layer and role-aware dashboards. The current mobile tab bar uses Home / Billing / Activity / Customers / More; it does not yet match the requested Karobar navigation.
- Desktop has already been worked on. Do not undertake a desktop redesign, replace its sidebar, or change its established information architecture as part of this effort.
- Existing modules include products/categories, customers and suppliers, barcode tools, POS, sales/purchases, purchase orders, returns, inventory corrections/counting, ledgers, vouchers, cash drawers, accounts, expenses, reports, HR/team access, approvals, security, vehicles and rental workspace.
- Do not invent destinations for concepts that are not implemented. Keep unsupported features unavailable or clearly identified.

## 2. Target mobile experience

Use the supplied Karobar screenshots as the interaction and information-architecture reference—not as a pixel-for-pixel clone.

1. **Header:** business identity/switcher where supported, account and notifications; retain authenticated workspace context.
2. **Privacy Mode:** one clear control that hides monetary values across supported mobile dashboard cards.
3. **Financial overview:** To Receive, To Give, Sales, Purchase, Expense and Cash & Bank / Total Balance. Use existing authorized queries only; no demo values or invented percentages.
4. **Explore App:** prominent Quick Entry, Quick POS, Reports and Credit Reminder shortcuts, only when the user has permission and the destination exists.
5. **Shortcuts:** configurable, permission-filtered actions such as Add Party, Sales Invoice, Payment In/Out, Purchase, Add Item, Expense and Add Note. Preserve existing routes and parameters.
6. **Cashflow:** period selector, recorded money-in/money-out trend and totals, with proper loading, empty and error states.
7. **Bottom navigation:** Home, Transactions, Parties, Inventory, More for the normal business role. Retain role-specific navigation for cashier, stock and entry roles; never expose a route the role cannot access.
8. **All mobile modules:** apply the same simple Karobar-like interaction patterns to list, detail, create/edit, search, filter, form, confirmation and empty states. Optimize for one-handed use, readable type, clear actions and practical touch targets.

Do not add Karobar-only coins, referral rewards, subscription indicators or other concepts unless BizSathi already has an equivalent feature and permission.

## 3. Implementation sequence

### Phase 0 — mobile baseline and route inventory
- Record current `main` SHA, open PRs, route list, key mobile UI files and test coverage.
- Map every authenticated route to its existing page, permissions and current actions.
- Capture baseline mobile screenshots at 360px, 390px and 430px widths; retain desktop screenshots only as regression references.
- No data writes, migrations, secret reads, production configuration changes or deployments.

### Phase 1 — mobile shell and navigation
- Implement the Karobar five-tab mobile navigation for the normal business role while retaining role-specific tab sets.
- Keep all existing routes reachable, including secondary tools, quotations, approvals, security and account/profile functions.
- Preserve the existing desktop shell and navigation unchanged.
- Add regression tests for mobile tab visibility, active states, route access, drawer/secondary navigation and deep links.

### Phase 2 — mobile home dashboard
- Match the supplied Karobar screenshots' mobile hierarchy: header, privacy mode, financial cards, Explore App, shortcuts and cashflow.
- Use existing authorized data sources and exact-money helpers.
- Keep role-aware data visibility and honest loading/empty/error states.
- Do not change the desktop dashboard layout.

### Phase 3 — mobile daily transaction workflows
- Align Parties, Transactions, Sales, Purchases, Purchase Orders, Payments, Expenses, Returns and Notes for phone use.
- Reuse existing forms, server functions, RPCs, idempotency keys and confirmation flows.
- Do not introduce a second posting path or alter document numbering, tax, settlement, refund or journal rules.

### Phase 4 — mobile products, inventory and POS
- Align Products, Categories, Barcode Studio, Inventory, Stocktake, Stock Adjustments and POS.
- Preserve SKU/model/barcode identity, branch scope, stock ledger, serialized/idempotent posting and offline draft recovery.
- Keep Auraluxe sync behavior unchanged: publication status is the only two-way publication sync; Auraluxe remains the size/variant master. Do not alter current sizes, catalogue authority, stock sync switches or sync schedules in a UX PR.

### Phase 5 — mobile finance, reports, HR and administration
- Align ledgers, cash/bank, vouchers, accounting, reports, HR, team/access, approvals, settings and security screens for mobile.
- Preserve calculations, date/branch filters, role hierarchy, approval requirements, audit history and RLS enforcement.
- Unavailable capabilities remain unavailable; do not create new business modules or privileges.

### Phase 6 — mobile verification and release review
- Run `bun run test`, `bun run lint`, `bun run build`, and `bunx cf deploy --dry-run`.
- Add/maintain component and route regression tests for changed mobile modules.
- Verify 360/390/430px phones, tablet responsiveness, desktop non-regression, light/dark mode, keyboard focus, touch targets, no horizontal overflow and PWA behavior.
- Test with authorized staging accounts and synthetic/test records only; never create test transactions in production.
- Review final diffs and CI results in PRs. Merge and production deployment remain separate decisions requiring explicit approval.

## 4. Non-negotiable safety rules

- Mobile-first frontend work; no Supabase schema changes, migrations, backfills, permission grants, RLS changes, RPC changes, stock adjustments, financial postings or sync behavior changes in this redesign.
- Keep Supabase auth, session handling, tenant/business/branch boundaries, database-derived permissions and existing server functions intact.
- Do not trust browser-supplied role or business identifiers.
- Do not remove or rename routes, tables, columns, functions, storage buckets, Worker bindings or secrets as cleanup.
- No production deploy, Worker replacement, custom-domain change, route change or scheduled-trigger change in redesign PRs.
- Work in small, reviewable GitHub branches/PRs based on current `main`; do not rewrite history or bundle unrelated open PR work.
- Keep credentials out of Git and logs. Never display or copy secret values into issues, plans or commits.

## 5. Environment caution

The production and separately named staging Supabase projects have different migration histories. Before relying on staging for end-to-end business workflows, compare applied migrations and confirm staging seed/test-account state. This mobile UX plan does not attempt to reconcile environment drift.

## 6. Acceptance criteria

- Karobar-like mobile dashboard and five-tab navigation for the normal business role.
- All existing modules are practical to use on phones, with role-appropriate routes and actions.
- Desktop layout and established desktop workflows remain unchanged.
- Every existing authorized action remains available; unauthorized actions remain blocked.
- No change to financial totals, stock balances, document posting, sync, permissions, audit evidence or existing business data.
- Automated checks pass and mobile visual review is complete before merge.
- Production remains on its current Worker until a separately approved release.
