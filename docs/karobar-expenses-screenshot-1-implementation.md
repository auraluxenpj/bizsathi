# Karobar-style Expenses screen — Screenshot 1 implementation contract

## Scope
Rework the BizSathi Expenses screen into a Karobar-familiar editor layout while reusing the existing controlled accounting voucher workflow. This is the first screenshot in the user's three-screen sequence; later screenshots are out of scope.

## Current implementation findings
- `src/routes/_authenticated/expenses.tsx` is a presentation wrapper around `VoucherWorkspace`.
- `src/components/voucher-workspace.tsx` creates controlled expense vouchers through the existing voucher RPCs and confirmation dialog.
- Expense postings currently use the existing journal and supported expense accounts with a bank/wallet/cash credit line. The workspace enforces branch and open-period selection, retained-request recovery, and voucher-only reversal.
- Posted voucher metadata and journal lines are append-only. There is no supported in-place edit or delete operation for a posted voucher.
- The current expense voucher schema does not represent multi-item expense rows or attachment metadata. Do not fabricate these fields or silently discard their values.

## UX implementation boundary
- Match the screenshot's overall form hierarchy and visual treatment using existing supported data: expense reference/number, date, category, amount, payment source/account, and remarks/reason.
- Keep an explicit review/confirmation step before posting.
- Do not label a posted voucher mutation as "Update Expense". A correction to a posted voucher must use the existing full-reversal workflow and a separately confirmed replacement voucher, retaining the original audit trail.
- Multi-item rows and receipt/photo attachments are deferred until a separately reviewed schema, storage, RPC, authorization, retention and audit design exists.
- No schema migrations, production data changes, deployment, or accounting-rule changes in this UI-only increment.

## Authorization
- Preserve the existing trusted role checks and server/database authorization. Hiding controls is not a security boundary.
- Admin/owner full access remains governed by the existing trusted role model. Other roles receive only explicitly granted permissions; do not broaden grants or infer permissions from the UI.
- Do not change role assignments or business access as part of this screen.

## Required verification
- Existing voucher tests remain green.
- Add/adjust UI tests for expense form hierarchy, required fields, review-before-post, branch/open-period blocking, read-only roles, and reversal-only correction behaviour.
- Confirm no direct writes to journal/voucher tables and no new mutation path for posted vouchers.
- Run tests, lint, production build, and security checks. Keep this PR draft until reviewed; do not merge or deploy without explicit approval.
