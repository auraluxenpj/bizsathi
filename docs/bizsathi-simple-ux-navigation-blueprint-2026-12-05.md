# BizSathi Simple UX & Navigation Blueprint
**Date:** 5 December 2026  
**Status:** Draft for owner review — documentation only  
**Scope:** Navigation, dashboard, terminology and ease of use

## 1. Objective

Make BizSathi usable by a first-time smartphone user with basic reading and digital skills. A new employee should be able to understand the main screen quickly and complete common daily tasks with minimal training.

The target is not to remove advanced capability. It is to make everyday work obvious and keep advanced tools available when needed.

Reference principles:
- Keep the familiar, predictable navigation style the owner values in Karobar.
- Retain BizSathi's existing desktop sidebar, mobile drawer, bottom navigation, search and role-aware workspaces where they already work.
- Use plain language, clear action names, large touch targets and safe defaults.
- One shared data and accounting system; no duplicate ledgers or parallel workflows.

## 2. Read-only repository audit

Repository reviewed: `auraluxenpj/bizsathi`, default branch `main`. No application code, database, permissions, deployment settings or live data were changed during this audit.

### Existing foundation confirmed

- Shared application shell: `src/components/app-navigation.tsx`.
- Desktop sidebar: `src/components/workspace-sidebar.tsx`, including a menu filter, collapsible groups, expand/collapse controls and compact mode.
- Mobile navigation drawer: uses the same workspace sidebar.
- Mobile bottom tabs: `src/components/mobile-tab-bar.tsx`, with tab sets selected by dashboard kind.
- Search: `src/components/command-palette.tsx`, supporting page navigation, create actions and record search for products, parties and vouchers.
- Navigation configuration: `src/lib/workspace-navigation.ts`.
- Dashboard selection: `src/lib/dashboard-profile.ts`.
- Dashboard UI: `src/components/dashboard.tsx`, `src/components/karobar-home.tsx` and `src/components/role-dashboards.tsx`.
- Existing dashboard kinds: business overview, cashier, stock and entry.
- Existing tests cover sidebar sections, menu filtering, mobile drawer, command search, dashboard quick actions, report destinations and report filter preservation.
- Existing permission checks and database RLS remain the authority for what a user can view or change. Navigation visibility is presentation only.

### Current navigation groups

The current menu has ten groups: Sales & POS; Purchases; Stock & Inventory; Customers & Loyalty; Money Centre; Reporting; HR & People Management; Settings; Property Management; Security.

The foundation is sound, but labels and grouping can be made more familiar and less accounting-oriented.

### Current usability risks to validate

1. Ten top-level groups plus many sub-items can feel like a large catalogue to a new employee.
2. Some labels are technical or unclear without training: POS, ledger, Double-Entry & GL, Payment Vouchers, Physical Inventory Count, Stock Adjustments and Money Centre.
3. The mobile business dashboard contains several layers: period filters, privacy mode, sales summary, quick actions, balances, recent activity, Explore App and Shortcuts. The hierarchy needs simplification.
4. Business mobile navigation currently exposes up to six bottom tabs; labels and touch targets need testing on narrow phones.
5. The mobile drawer and bottom tabs can feel like two competing menus unless their purposes are clearly differentiated.
6. The command palette is a useful shortcut, but its discoverability and plain-language search terms should improve.
7. Existing role dashboards cover four presentation types. The final experience should verify whether managers and accountants need clearer task-focused landing pages without changing their underlying permissions.
8. Some existing menu items are intentionally unavailable or only partially available. These must remain clearly marked and must never imply that an unfinished module works.

## 3. Proposed information architecture

Keep the current URLs and screens. Reorganise the menu labels and groups as a presentation layer over existing routes.

| Order | Proposed menu label | Existing destinations to organise here |
|---|---|---|
| 1 | Home | Dashboard, pending tasks and reminders |
| 2 | Sales | Barcode POS, sale bills, sale returns, quotations, transaction history |
| 3 | Purchases | Purchase bills, purchase orders, purchase returns |
| 4 | Products & Stock | Products, categories, barcode tools, stock ledger, physical count and adjustments |
| 5 | Customers & Suppliers | Customer records, supplier records, customer contacts, loyalty and statements |
| 6 | Money & Accounts | Money received, money paid, expenses, cash drawer, cash/bank, vouchers and detailed accounts |
| 7 | Reports | Sales, purchases, profit, customer/supplier statements, stock and staff reports |
| 8 | Staff & Team | Employees, branches, attendance, leave, payroll, roles and permissions |
| 9 | Business Tools | Vehicle management, rental/property management, calculators, notebook, bill gallery and credit reminders |
| 10 | Settings & Security | Business/app settings, security findings and review history (administrator-only) |

Implementation notes:
- Keep Dashboard as the first, separately visible destination.
- Use collapsible groups and retain menu search.
- Move low-frequency tools into Business Tools or a clearly labelled More area; do not delete their routes.
- Keep security tools administrator-only.
- Preserve separate rental workspace access checks.
- Keep unsupported modules disabled with a clear “Not available yet” explanation. Where only part of a workflow exists, describe the available part accurately.
- Do not add Brands, Batch & Expiry, a new stocktake workflow, quarantine, or any other unimplemented business module as if it were operational.
- Keep route paths and query-based selected views intact. Preserve report date, branch and business filters when navigating between report views.

## 4. Plain-language terminology

Use everyday labels in the main interface. Where a technical term is useful, show it as secondary helper text or in Advanced details.

| Current / technical wording | Proposed everyday wording |
|---|---|
| POS | Billing / Quick Billing |
| Sale Invoice | Sale Bill |
| Purchase Invoice | Purchase Bill |
| Parties | Customers & Suppliers |
| Money Centre | Money & Accounts |
| Reporting | Reports |
| Customer / Supplier Ledger | Customer / Supplier Account History |
| Payment Voucher | Record Money Paid |
| Receipt Voucher | Record Money Received |
| Double-Entry & GL | Detailed Accounts (Advanced) |
| P&L | Profit Report |
| Physical Inventory Count | Count Stock |
| Stock Adjustment | Correct Stock |
| Receivables | Money Customers Owe |
| Payables | Money We Need to Pay |
| HR & People Management | Staff & Team |
| Branch | Shop / Branch (use the business's chosen term consistently) |

Important: these are UI labels only. Do not rename database tables, accounting concepts, API fields, permissions or persisted values as part of the navigation redesign.

## 5. Dashboard blueprint

### Owner / administrator business overview

The first screen should answer five questions:
1. How much did we sell in the selected period?
2. How much money came in and went out?
3. How much do customers owe us?
4. How much do we owe suppliers?
5. What needs attention today?

Recommended order:
1. Greeting, selected business and branch.
2. A simple period selector with Today as the default.
3. Four or five readable summary cards using real authorised data.
4. A short “Needs attention” list (for example low stock or pending approvals, only where the user has access).
5. Four large common actions: New Sale, New Purchase, Money In, Money Out.
6. Recent activity with a “See all” link.
7. Less-used reports and tools under “More”.

Show advanced charts and accounting details below the first screen or under “View detailed reports”. Do not show sample values, invented trends or balances when data is unavailable. Preserve privacy mode and explicit loading, empty and error states.

### Staff dashboards

Keep role-aware dashboards, but make the first task unmistakable:
- Cashier: Start Billing, find product, open/close own cash drawer, own recent bills.
- Stock staff: Find product, check stock, count stock, correct stock, receive goods where permitted.
- Entry staff: New Sale, New Purchase and only the records/actions their permissions allow.
- Manager: daily activity, low stock, pending work and operational shortcuts allowed by their permissions.
- Accountant: money in/out, expenses, account history, reconciliation and reports allowed by their permissions.

The exact dashboard kind must continue to derive from trusted, loaded business permissions. Do not infer access from a client-supplied role name or job title. If permission data is pending or unavailable, fail closed for sensitive figures and actions. Do not widen access to make a dashboard look complete.

## 6. Desktop and mobile interaction rules

### Desktop
- Keep a collapsible left sidebar with a visible expand control.
- Keep the page title and global search in the top bar.
- Show group names and plain-language labels; use icons as support, not as the only way to identify a destination.
- Keep common actions visible where the user's permission allows them.
- Avoid opening every menu group by default; open the active group and let users expand others.

### Mobile
- Keep the same information architecture as desktop.
- Use the bottom bar for no more than five high-frequency destinations, chosen by dashboard kind and permissions.
- Use a central “+” or clearly labelled quick-action entry for common create actions if it fits the existing navigation patterns.
- Keep the full searchable menu in the drawer; explain that “More” opens the full menu.
- Ensure the drawer and bottom bar do not duplicate too many destinations.
- Test at 320, 360, 390 and 430 CSS-pixel widths, including Android safe-area space and keyboard-open states.

### Search
- Keep one global search experience.
- Make it discoverable on mobile and desktop.
- Support common synonyms and simple phrases, e.g. “bill”, “sale”, “customer”, “stock”, “money received”, “supplier payment”.
- Group results into Products, Customers, Suppliers, Bills/Transactions and Pages.
- Search results must respect the same permission checks and tenant/business scope as the destination.

## 7. Ease-of-use and accessibility standards

- Primary action buttons should be at least 44×44 CSS pixels where practical.
- Use short labels and one clear primary action per screen.
- Explain unfamiliar fields with one-line helper text and examples.
- Use sensible defaults (today's date, active business/branch and common payment options) only when safe and already authorised.
- Avoid asking users to enter information the application already knows.
- Use confirmation for consequential actions and plain-language error messages that explain how to recover.
- Keep keyboard navigation, visible focus, accessible names and sufficient contrast.
- Plan English and Nepali labels/help text, but do not machine-translate accounting or legal terms without review.

## 8. Delivery plan

### Phase 0 — Review and baseline
- Owner reviews and approves this blueprint.
- Capture current screenshots and route/permission baseline.
- Confirm which dashboard roles and common tasks are used most often.

### Phase 1 — Navigation simplification
- Refine the menu configuration and labels.
- Consolidate groups without removing destinations.
- Improve menu search synonyms and mobile drawer clarity.
- Keep all existing routes, selected views and permission checks.

### Phase 2 — Dashboard simplification
- Simplify the owner dashboard hierarchy.
- Refine staff dashboard shortcuts and task wording.
- Ensure all figures are real, authorised and correctly labelled.

### Phase 3 — Daily workflow language
- Improve the labels, field help, defaults and error messages in sales, purchases, money in/out, products and stock.
- Do not alter posting, tax, stock or accounting rules.

### Phase 4 — Validation and release
- Test with a first-time user and actual staff roles.
- Verify mobile, desktop, permissions, routes, accessibility and existing workflows.
- Run CI tests, lint, production build and Cloudflare dry-run.
- Release only after explicit owner approval and the release checklist passes.

## 9. Non-negotiable safety boundaries

- No database migrations or schema changes for this UX project unless separately reviewed and approved.
- No changes to financial posting logic, stock ledger behaviour, tax calculations, document confirmation, returns or payment handling.
- No permission expansion, role changes, RLS changes or security-policy weakening.
- No deleting, hiding permanently or breaking existing routes and data.
- No production deployment before the blueprint is approved, implementation is reviewed, and CI/release checks pass.
- Keep GitHub `main` as source of truth, use a reviewable pull request for changes, and keep Cloudflare Workers as the deployment target.
- Keep Supabase as the existing database/auth platform.
- Do not introduce a Lovable-based implementation workflow.

## 10. Acceptance criteria

The redesign is ready for release only when:
- A first-time employee can identify how to make a sale, record a purchase, receive money, pay money and find stock without coaching.
- Common daily tasks take fewer screens and less reading than the current flow.
- The same menu structure is recognisable on desktop and mobile.
- A user sees only pages, figures and actions permitted for their business role and branch.
- Existing deep links, report filters, POS, invoices, purchases, returns, stock, accounting and staff tools still work.
- No horizontal overflow or clipped labels occur on supported mobile widths.
- Loading, empty, error, unavailable and denied states are clear.
- All relevant tests pass and the deployment artifact is verified.

## 11. Review decisions requested

Please review these points before any application code is changed:
1. Approve the proposed ten-item top-level structure (Home plus nine work areas).
2. Approve the plain-language terminology table, or identify preferred wording.
3. Confirm the five owner-dashboard questions and the four primary quick actions.
4. Confirm the mobile bottom navigation should be capped at five destinations.
5. Confirm that the first implementation slice is navigation only, followed by dashboard simplification.

**Current status:** Audit completed. This document is a proposal only. No application code, live data, permissions, database schema or deployment has been changed.
