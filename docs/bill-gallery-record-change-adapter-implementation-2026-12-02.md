# Bill Gallery approval adapter implementation

Audit / implementation date: 2026-12-02
Status: implemented in PR branch; migration applied and isolated SQL regression passed in BizSathi staging. Production unchanged.

## Metadata edits

- Added `updated_at` source versioning to `business_bills`.
- Registered typed `workspace.bill.meta.edit` action with the existing `features.business_cards` permission. Action is active in staging and branch migration; deployment remains gated on CI and release review.
- Request RPC captures the database-owned before snapshot and accepts only `caption` and `bill_date`.
- Request eligibility preserves the existing uploader-or-administrator and staff/business-card permission boundaries.
- Execution requires an independent approved decision, the approving authority to execute, current authority permission, a locked source row and matching `updated_at` version.
- A private transaction-bound capability authorizes the source UPDATE. Authenticated direct UPDATE is revoked and the previous direct-update policy is removed. File path, tenant, MIME type, size, uploader and upload history are immutable.
- A source-scoped inbox exposes request, decision and execution evidence only to business-card feature members in the same business.
- The Bill Gallery UI now submits metadata edits for approval, shows the before/after caption/date, supports independent approve/reject, and allows an approving authority to retry an approved but not-yet-executed change.

## Deletion safety boundary

- Authenticated direct DELETE on `business_bills` is revoked and the old DELETE policy is removed.
- Authenticated storage-object deletion is allowed only for orphan uploads with no `business_bills` metadata reference. The storage service's direct-SQL deletion guard remains in force.
- The old direct delete server function and UI control were removed. The UI explicitly reports that deletion is temporarily unavailable while the approved tombstone and durable cleanup workflow is being implemented.
- This is intentionally a safe interim state: users cannot hard-delete a bill or its referenced file. The next Bill Gallery slice must implement approved tombstones, durable cleanup outbox, retry state and cleanup-failure visibility before deletion is re-enabled.

## Validation

- Applied migrations 0159, 0160 and 0161 to BizSathi staging only. 0160 corrects the date validator to use a portable digit-class expression after the first staging test caught an escaping issue.
- Staging privilege check confirms authenticated direct UPDATE and DELETE privileges on `business_bills` are both false; the typed request, execute and inbox functions exist as SECURITY DEFINER.
- Added `supabase/tests/bill_record_change_adapter.sql`: rolled-back fixtures test idempotent metadata and deletion requests, direct update/delete denial, direct storage SQL-delete guard, self-approval denial, independent approval, successful metadata edit, tombstone execution, execution idempotency, RLS hiding, active-vs-tombstoned storage visibility, source-scoped cleanup-state visibility, and service-role cleanup-job claiming. The expanded test passed when run directly against BizSathi staging.
- App component test added for submitting metadata changes through the approval request function.
- CI and full SQL migration replay/security workflow are running on the latest branch head. No production migration, data, grants, policies, files or Worker deployment changed. The cleanup route is code-only until a gated production release and cron-secret configuration.
