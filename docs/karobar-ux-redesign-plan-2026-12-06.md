# BizSathi Karobar-style UX audit and implementation plan

**Decision:** Make BizSathi as simple to understand and operate as Karobar across mobile and desktop. Mobile is the priority because the owner and team use Karobar on phones for roughly 90% of daily work. Desktop has already received substantial work, so preserve it by default and change it only where an audit identifies a concrete usability, consistency, accessibility or responsive defect.

**Approved scope:** Audit both mobile and desktop; implement mobile improvements across all existing modules; preserve the current desktop design and workflows except for targeted, justified fixes. Keep BizSathi branding, existing capabilities, routes, permissions and business logic.

## 1. Verified baseline

- Repository: `auraluxenpj/bizsathi`; GitHub `main` is the source of truth.
- Frontend/runtime: React 19, TanStack Start/Router, Vite, Bun and Cloudflare Workers.
- Data/auth: Supabase. Production app configuration points to project `efcxhbyaazfvpbaxyvpu`; `vtqrygqprjvlytwjdpov` is named `bizsathi-staging-auraluxe`.
- Cloudflare config names the existing production Worker `bizsathi-migration` and a separate `bizsathi-pwa-preview` preview Worker.
- The app already has a Karobar-inspired mobile dashboard component (`KarobarHome`), a green/ivory theme layer and role-aware dashboards. The current mobile tab bar uses Home / Billing / Activity / Customers / More; it does not yet match the requested Karobar navigation.
- Desktop has an established sidebar/topbar workspace. Do not replace or broadly redesign it.
- Existing modules include products/categories, customers and suppliers, barcode tools, POS, sales/purchases, purchase orders, returns, inventory corrections/counting, ledgers, vouchers, cash drawers, accounts, expenses, reports, HR/team access, approvals, security, vehicles and rental workspace.
- Do not invent destinations for concepts that are not implemented. Keep unsupported features unavailable or clearly identified.

## 2. UX principles

- A staff member should quickly understand where to create a sale, receive or make a payment, add a party, find a product and check stock.
- Prefer familiar labels, visible primary actions, short forms, predictable back navigation and minimal menu depth.
- Avoid duplicate actions, decorative dashboard metrics, unexplained jargon and unnecessary confirmation steps.
- Keep role-specific screens and actions understandable without exposing unauthorized routes.
- Use the supplied Karobar screenshots as an interaction and information-architecture reference, not a pixel-for-pixel clone.

## 3. Mobile target experience

1. **Header:** business identity/switcher where supported, account and notifications; retain authenticated workspace context.
2. **Privacy Mode:** one clear control that hides monetary values across supported dashboard cards.
3. **Financial overview:** To Receive, To Give, Sales, Purchase, Expense and Cash & Bank / Total Balance. Use existing authorized queries only; no demo values or invented percentages.
4. **Explore App:** prominent Quick Entry, Quick POS, Reports and Credit Reminder shortcuts, only when the user has permission and the destination exists.
5. **Shortcuts:** permission-filtered actions such as Add Party, Sales Invoice, Payment In/Out, Purchase, Add Item, Expense and Add Note. Preserve existing routes and parameters.
6. **Cashflow:** period selector, recorded money-in/money-out trend and totals, with proper loading, empty and error states.
7. **Bottom navigation:** Home, Transactions, Parties, Inventory, More for the normal business role. Retain role-specific navigation for cashier, stock and entry roles; never expose a route the role cannot access.
8. **All mobile modules:** apply consistent patterns to list, detail, create/edit, search, filter, form, confirmation and empty states. Optimize for one-handed use, readable type, clear actions and practical touch targets.

## 4. Desktop audit and preservation

- Audit the current desktop dashboard, sidebar/topbar, module landing pages, tables, forms, search/filter placement, action hierarchy and responsive behavior.
- Treat the existing desktop implementation as the baseline—not a blank canvas.
- Preserve the current layout, navigation, density and established workflows when they are already clear and usable.
- Make only small, evidence-based fixes where the audit finds a concrete issue (for example: confusing labels, inconsistent action placement, clipped content, inaccessible controls, broken responsive behavior or an unclear workflow).
- Do not move desktop navigation or replace the sidebar simply to make it resemble the mobile tab bar.
- Record each proposed desktop change with the observed problem and reason; omit cosmetic changes that do not improve task completion.
- Test desktop after mobile changes to catch regressions.

## 5. Implementation sequence

### Phase 0 — cross-device audit and route inventory
- Record current `main` SHA, open PRs, route list, key UI files and test coverage.
- Map authenticated routes to their existing pages, permissions and actions.
- Review mobile at 360px, 390px and 430px; review tablet and desktop at representative widths.
- Produce a short audit matrix: screen/module, mobile issue, desktop observation, recommended change, risk and test.
- No data writes, migrations, secret reads, production configuration changes or deployments.

### Phase 1 — shared mobile shell and navigation
- Implement the Karobar five-tab mobile navigation for the normal business role while retaining role-specific tab sets.
- Keep all existing routes reachable, including secondary tools, quotations, approvals, security and account/profile functions.
- Preserve the existing desktop shell and navigation unless the audit records a concrete defect.
- Add regression tests for mobile tab visibility, active states, route access, drawer/secondary navigation and deep links.

### Phase 2 — mobile home dashboard
- Match the supplied Karobar screenshots' mobile hierarchy: header, privacy mode, financial overview, Explore App, shortcuts and cashflow.
- Use existing authorized data sources and exact-money helpers.
- Keep role-aware data visibility and honest loading/empty/error states.
- Preserve desktop dashboard structure; make only targeted fixes supported by the audit.

### Phase 3 — daily transaction workflows
- Align Parties, Transactions, Sales, Purchases, Purchase Orders, Payments, Expenses, Returns and Notes for phone use.
- Reuse existing forms, server functions, RPCs, idempotency keys and confirmation flows.
- Apply only justified desktop fixes discovered during the audit.
- Do not introduce a second posting path or alter document numbering, tax, settlement, refund or journal rules.

### Phase 4 — products, inventory and POS
- Align Products, Categories, Barcode Studio, Inventory, Stocktake, Stock Adjustments and POS for phone use.
- Preserve SKU/model/barcode identity, branch scope, stock ledger, serialized/idempotent posting and offline draft recovery.
- Keep Auraluxe sync behavior unchanged: publication status is the only two-way publication sync; Auraluxe remains the size/variant master. Do not alter current sizes, catalogue authority, stock sync switches or sync schedules in a UX PR.

### Phase 5 — finance, reports, HR and administration
- Align ledgers, cash/bank, vouchers, accounting, reports, HR, team/access, approvals, settings and security screens for mobile.
- Preserve calculations, date/branch filters, role hierarchy, approval requirements, audit history and RLS enforcement.
- Unavailable capabilities remain unavailable; do not create new business modules or privileges.

### Phase 6 — verification and release review
- Run `bun run test`, `bun run lint`, `bun run build`, and `bunx cf deploy --dry-run`.
- Add/maintain component and route regression tests for changed modules.
- Verify 360/390/430px phones, tablet responsiveness, desktop non-regression, light/dark mode, keyboard focus, touch targets, no horizontal overflow and PWA behavior.
- Test with authorized staging accounts and synthetic/test records only; never create test transactions in production.
- Review final diffs and CI results in PRs. Merge and production deployment remain separate decisions requiring explicit approval.

## 6. Non-negotiable safety rules

- Frontend-first UX work; no Supabase schema changes, migrations, backfills, permission grants, RLS changes, RPC changes, stock adjustments, financial postings or sync behavior changes in this redesign.
- Keep Supabase auth, session handling, tenant/business/branch boundaries, database-derived permissions and existing server functions intact.
- Do not trust browser-supplied role or business identifiers.
- Do not remove or rename routes, tables, columns, functions, storage buckets, Worker bindings or secrets as cleanup.
- No production deploy, Worker replacement, custom-domain change, route change or scheduled-trigger change in redesign PRs.
- Work in small, reviewable GitHub branches/PRs based on current `main`; do not rewrite history or bundle unrelated open PR work.
- Keep credentials out of Git and logs. Never display or copy secret values into issues, plans or commits.

## 7. Environment caution

The production and separately named staging Supabase projects have different migration histories. Before relying on staging for end-to-end business workflows, compare applied migrations and confirm staging seed/test-account state. This UX plan does not attempt to reconcile environment drift.

## 8. Acceptance criteria

- Karobar-like simplicity across the complete mobile experience and all existing modules.
- A familiar mobile dashboard and five-tab navigation for the normal business role, with role-aware variations.
- Desktop audit completed; existing desktop work preserved except for documented, justified usability fixes.
- Every existing authorized action remains available; unauthorized actions remain blocked.
- No change to financial totals, stock balances, document posting, sync, permissions, audit evidence or existing business data.
- Automated checks pass and mobile/desktop visual regression review is complete before merge.
- Production remains on its current Worker until a separately approved release.
