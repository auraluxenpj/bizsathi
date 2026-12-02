# Workspace bills and notes record-change findings

Audit date: 2026-12-02
Branch: `feat/universal-record-change-approvals`
Status: staging/source audit only; no bill or note action is registered or active.

## Business notes: schema mismatch

The current `src/lib/workspace.functions.ts` still contains `saveNote` and `deleteNote` functions referencing `public.business_notes`. The dedicated BizSathi staging database returns `to_regclass('public.business_notes') = NULL`; the table is absent there. Do not create a notes adapter or migration from application code alone. First reconcile whether this is a stale/removed feature or a production-only schema discrepancy and inspect the correct production schema before planning any note mutation.

## Business bills: data and permissions

Staging confirms `public.business_bills` exists with tenant `business_id`, unique `storage_path`, caption, bill date, MIME type, byte size, creator and timestamp. The storage path must be under the same business prefix; allowed MIME types are JPEG, PNG, WebP and PDF, with a 10 MiB metadata size ceiling.

RLS policies:
- Read: any active business member.
- Insert: staff-or-higher, with `created_by=auth.uid()`.
- Update/delete: staff-or-higher, limited to the creator or a business admin.

The private `bills` storage bucket has matching business-prefix authorization. Read is business-member scoped; upload is staff scoped with file-type/size checks; deletion is allowed to the uploader or a business admin. Staging confirms no database triggers on `business_bills`, so there is no row-level before/after audit evidence today.

## Existing mutation path and storage consistency

The current server functions:
- `registerBill` inserts the metadata row after the file is uploaded.
- `saveBillMeta` directly updates caption and bill date.
- `deleteBill` reads the storage path, deletes the metadata row, then attempts storage-object removal.

The row delete and object removal are not one transaction. The current handler does not fail the request if storage removal fails, so a successful metadata deletion can leave an orphaned object. A future approved deletion must not remove the object before approval. Use a durable deletion/outbox workflow with idempotent retries, preserve the bill metadata/audit record, and only remove the object after the approved action has committed and reference/ownership checks pass. If object deletion fails, the approved request must remain visible as pending cleanup rather than erasing its evidence.

The upload and metadata-registration steps also span storage and database operations. Future edit/delete approval work must preserve upload ownership and ensure an uploaded-but-unregistered object can be safely reconciled without exposing it across businesses.

## Required typed adapter boundary

- Bill metadata edits should be typed and limited to caption/date, with a source-version check and a reason.
- Bill deletion should be a soft/tombstone request first, with a separate idempotent storage cleanup job; do not physically remove the metadata row as the only evidence.
- The storage object path must be derived from the locked bill row, never accepted from the approval payload.
- Keep business membership and uploader/admin authority checks at request and execution.
- Preserve the existing bucket MIME/size/path checks and tenant-scoped signed URL reads.
- `renameItemCategory` is a bulk product-category mutation and belongs to the separate product catalogue adapter; do not route it through a bill/workspace handler.

## Current disposition

No bill/note action has been registered or activated. No bill row, storage object, bucket policy or production data was changed by this audit. The notes table mismatch remains unresolved and must be checked before implementation.
