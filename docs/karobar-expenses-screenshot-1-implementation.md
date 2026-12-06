# Karobar-style Expenses screen — Screenshot 1 implementation contract

## Scope
Rework the existing expense-entry/review experience into a Karobar-familiar editor layout for the first screenshot in the user's three-screen sequence. Later screenshots are out of scope.

## Current implementation findings
- `src/routes/_authenticated/expenses.tsx` wraps `VoucherWorkspace`, which creates controlled expense vouchers through the existing voucher RPCs and confirmation dialog.
- `src/routes/_authenticated/expense-receipts.tsx` exposes the existing `ExpenseReceipts` inbox. Its `ReviewDialog` already supports an attached receipt/photo/PDF, supplier, invoice number, amount, date, category, payment method/account, branch and note before posting.
- Receipt confirmation posts through the existing controlled voucher workflow. Branch/open-period checks, duplicate detection, trusted role checks and server/database authorization must remain intact.
- Posted voucher metadata and journal lines are append-only. There is no supported in-place edit or delete operation for a posted voucher; correction uses a full voucher reversal followed by a separately confirmed replacement.
- Current receipt/voucher data supports one expense total/category per posting, not multiple independently categorized expense-item rows. Do not render fake rows or silently discard their values.

## UX implementation boundary
- Prefer adapting the existing pre-post `ReviewDialog` as the Screenshot 1 editor, preserving its attached receipt preview and existing persisted extraction/review fields.
- Match the screenshot's hierarchy using supported fields: supplier/payee, expense/invoice number, date, category, total amount, payment source/account, branch, remarks/note and attached receipt/photo.
- Keep an explicit review/confirmation step before posting.
- The phrase "Update Expense" may only describe saving an unposted draft/review form. Never mutate a posted voucher. Posted corrections must use the existing full-reversal workflow and a separately confirmed replacement, retaining the original audit trail.
- Defer multi-item rows until a separately reviewed schema, RPC, authorization, accounting allocation, retention and audit design exists.
- No schema migrations, production data changes, deployment, or accounting-rule changes in this UI increment.

## Authorization
- Preserve existing trusted role checks and server/database authorization. Hiding controls is not a security boundary.
- Admin/owner full access remains governed by the existing trusted role model. Other roles receive only explicitly granted permissions; do not broaden grants or infer permissions from the UI.
- Do not change role assignments or business access as part of this screen.

## Required verification
- Existing voucher and receipt tests remain green.
- Add/adjust UI tests for form hierarchy, supported fields, attachment preview, review-before-post, duplicate handling, branch/open-period blocking, read-only roles, and reversal-only correction behaviour.
- Confirm no direct writes to journal/voucher tables and no new mutation path for posted vouchers.
- Run tests, lint, production build and security checks. Keep this PR draft until reviewed; do not merge or deploy without explicit approval.
