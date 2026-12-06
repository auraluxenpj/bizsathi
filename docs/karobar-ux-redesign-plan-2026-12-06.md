# BizSathi full-app Karobar UX alignment plan

**Decision:** Follow Karobar's interaction model closely across the entire BizSathi app. Keep BizSathi branding and its existing capabilities. The goal is familiar, low-friction workflows—not a backend rewrite or a feature-for-feature clone of functions BizSathi does not have.

**Approved scope:** All app modules and shared navigation. This document records the implementation and release guardrails; it does not authorize production deployment, database changes, or changes to business records.

## 1. Verified baseline

- Repository: `auraluxenpj/bizsathi`; GitHub `main` is the source of truth.
- Frontend/runtime: React 19, TanStack Start/Router, Vite, Bun and Cloudflare Workers.
- Data/auth: Supabase. Production app configuration points to the Supabase project `efcxhbyaazfvpbaxyvpu`; the separate project `vtqrygqprjvlytwjdpov` is named `bizsathi-staging-auraluxe`.
- Cloudflare config names the existing production Worker `bizsathi-migration` and a separate `bizsathi-pwa-preview` preview Worker. Preview has the Auraluxe inventory feed disabled and no scheduled triggers.
- The app already has a Karobar-inspired mobile dashboard component (`KarobarHome`), a green/ivory theme layer, a grouped searchable desktop sidebar, and role-aware dashboards. The mobile tab bar currently uses Home / Billing / Activity / Customers / More, so it does not yet match the requested Karobar navigation.
- Existing modules include products/categories, customers and suppliers, barcode tools, POS, sales/purchases, purchase orders, source-linked returns, inventory corrections/counting, ledgers, vouchers, cash drawers, accounts, expenses, reports, HR/team access, approvals, security, vehicles and rental workspace.
- Some menu concepts are not separate implemented modules (for example Brands, Batch & Expiry and Quarantine). Keep unsupported entries disabled or clearly scoped to existing functionality; do not create fake destinations.
- The latest main commit observed during planning was `e6d297050ed0fdf46159d9866cdba7626db8b15c`. Existing open work, including PR #475 and PR #474, is outside this redesign and must not be overwritten or merged as part of it.

## 2. Target experience

### Mobile: match Karobar's information architecture

1. Header: business identity/business switcher where supported, account and notification entry points; retain current authenticated workspace context.
2. Privacy Mode: one clear control to hide monetary values across supported dashboard cards.
3. Financial overview cards: To Receive, To Give, Sales, Purchase, Expense, and Cash & Bank / Total Balance. Values must come from existing authorized queries; never use demo figures or invented growth percentages.
4. Explore App: prominent Quick Entry, Quick POS, Reports and Credit Reminder shortcuts, only where the user has permission.
5. Shortcuts: configurable, permission-filtered actions such as Add Party, Sales Invoice, Payment In/Out, Purchase, Add Item, Expense and Add Note. Preserve existing route/search parameters.
6. Cashflow: clear period selector, recorded money-in/money-out trend and totals, with loading, empty and error states.
7. Bottom navigation for the normal business role: Home, Transactions, Parties, Inventory, More. Keep role-specific navigation and permissions for cashier, stock and entry roles; never show a route the role cannot access.

Do not add Karobar-only coins, referral rewards, subscription indicators or other concepts unless BizSathi already has an equivalent feature and permission.

### Desktop: retain and simplify the existing workspace shell

- Keep the fixed, collapsible sidebar and top bar, but align menu naming and grouping with Karobar's familiar categories.
- Keep menu search, selected-page highlighting, compact mode and a mobile drawer.
- Reuse existing routes and selected views. Preserve report date/branch filters when moving between reports.
- Keep POS-focused staff in their restricted POS workspace and preserve all current role-based dashboards.

### All modules

Use consistent page headers, search/filter placement, action hierarchy, touch targets, forms, list/table density, empty states, confirmation patterns and detail views. Improve presentation and task flow without changing accounting, stock, approval or permission semantics.

## 3. Implementation sequence

### Phase 0 — baseline and route inventory
- Record the current `main` SHA, open PRs, route list, key UI files and existing test coverage.
- Map every authenticated route to its existing page, permissions and current actions.
- Record baseline screenshots at 360px, 390px, 430px and desktop widths.
- No data writes, migrations, secret reads, production configuration changes or deployments.

### Phase 1 — shared shell and navigation
- Refactor the mobile navigation to the Karobar five-tab pattern for the normal business role, retaining role-specific tab sets.
- Align desktop navigation groups and ordering with the approved module map.
- Keep every existing route reachable, including secondary tools, quotations, approvals, security and profile/account functions.
- Add regression tests for route visibility, active states, menu search, compact sidebar, mobile drawer and report filter preservation.

### Phase 2 — home dashboard
- Align the mobile dashboard card order and quick-action hierarchy with the Karobar screenshots.
- Ensure the desktop dashboard uses the same concepts and labels with responsive layout.
- Add/align cashflow chart and recent activity using existing authorized evidence and exact-money helpers.
- Keep privacy mode, role-aware data visibility and honest loading/empty/error states.

### Phase 3 — daily transaction workflows
- Align Parties, Transactions, Sales, Purchases, Purchase Orders, Payments, Expenses, Returns and Notes.
- Reuse existing forms, server functions, RPCs, idempotency keys and confirmation flows.
- Do not introduce a second posting path or alter document numbering, tax, settlement, refund or journal rules.

### Phase 4 — products, inventory and POS
- Align Products, Categories, Barcode Studio, Inventory, Stocktake, Stock Adjustments and POS.
- Preserve SKU/model/barcode identity, branch scope, stock ledger, serialized/idempotent posting and offline draft recovery.
- Keep Auraluxe sync behavior unchanged: publication status is the only two-way publication sync; Auraluxe remains the size/variant master. Do not alter current sizes, catalogue authority, stock sync switches or sync schedules in a UX PR.

### Phase 5 — finance, reports, HR and administration
- Align ledgers, cash/bank, vouchers, accounting, reports, HR, team/access, approvals, settings and security screens.
- Preserve all existing calculations, date/branch filters, role hierarchy, approval requirements, audit history and RLS enforcement.
- Unavailable capabilities remain explicitly unavailable; this redesign does not create new business modules or privileges.

### Phase 6 — verification and release review
- Run `bun run test`, `bun run lint`, `bun run build`, and `bunx cf deploy --dry-run`.
- Add/maintain component and route regression tests for every changed module.
- Verify mobile widths 360/390/430px, tablet, desktop, light/dark mode, keyboard focus, touch targets, no horizontal overflow and PWA shell behavior.
- Test with authorized staging accounts and synthetic/test records only; never create test transactions in production.
- Review the final diff and CI results in pull requests. Merge and production deployment remain separate decisions requiring explicit approval.

## 4. Non-negotiable safety rules

- Frontend-first: no Supabase schema changes, migrations, data backfills, permission grants, RLS changes, RPC changes, stock adjustments, financial postings or sync behavior changes in this redesign.
- Keep Supabase auth, session handling, tenant/business/branch boundaries, database-derived permissions and existing server functions intact.
- Do not trust browser-supplied role or business identifiers.
- Do not remove or rename existing routes, tables, columns, functions, storage buckets, Worker bindings or secrets as a cleanup step.
- No production deploy, Worker replacement, custom-domain change, route change or scheduled-trigger change in the redesign PRs.
- Work in small, reviewable GitHub branches/PRs based on current `main`; do not rewrite history or bundle unrelated open PR work.
- Keep credentials out of Git and logs. Never display or copy secret values into issues, plans or commits.

## 5. Environment caution

The app's production configuration points to the project named `auraluxe26@gmail.com's Project`; the separately named `bizsathi-staging-auraluxe` project is available for staging. The read-only inventory showed 111 public tables / 201 migration records in the configured production project and 114 public tables / 228 migration records in the staging project. These are close in table count but not migration-identical. Before relying on staging for end-to-end business workflows, compare the actual applied migration set and confirm the staging seed/test-account state. This UI plan does not attempt to reconcile that drift.

## 6. Acceptance criteria

- A familiar Karobar-style mobile dashboard and five-tab navigation for the normal business role.
- Desktop navigation and every module use a consistent, simple interaction pattern.
- Every existing route and authorized action remains available; unauthorized actions remain blocked.
- No change to financial totals, stock balances, document posting, sync, permissions, audit evidence or existing business data.
- All required automated checks pass and visual review is complete before merge.
- Production remains on its current Worker until a separately approved release.
