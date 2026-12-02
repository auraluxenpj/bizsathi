# Workspace notes and bill-gallery record-change findings

Audit date: 2026-12-02
Branch: feat/universal-record-change-approvals
Status: source and staging read-only audit; no workspace action registered or active.

## Notebook / business notes

- The application still exposes saveNote (create/update) and deleteNote. Existing-note edits directly UPDATE title/body/pinned; deleteNote directly DELETEs by note ID and business ID. The UI offers direct delete after a browser confirmation.
- The historical migration 0021_notebook_and_bill_gallery.sql is fully commented out because business_notes pre-existed that migration in the original environment. It is not a reliable schema definition for current deployments.
- Read-only inspection of both BizSathi staging and BizSathi production confirms public.business_notes does not exist in either environment. Therefore do not create an adapter based on the commented 0021 schema, do not apply a guessed table migration, and do not silently disable the notebook feature. The current server functions reference a relation that is absent in both inspected environments; notebook availability is therefore a separate schema/application defect to reconcile, not an approval-adapter target yet.
- Before adapter work, reconcile the authoritative production schema, current notebook table definition, grants, RLS policies, triggers, indexes, and any existing audit history. Compare against staging and add a reviewed forward migration only after schema parity is understood.
- Once reconciled, use a typed note edit and soft-delete/deactivation workflow with source version checks and before/after evidence. Preserve the existing author-or-admin restriction and tenant scope. A note's body must be treated as potentially sensitive and reviewer snapshots should be permission-scoped.

## Bill gallery

### Source paths
- registerBill inserts metadata after the client uploads an object into the private bills bucket.
- saveBillMeta directly updates caption and bill_date.
- deleteBill reads storage_path, deletes the metadata row, then attempts object removal. Storage cleanup errors are not surfaced; a failed removal can leave an orphaned private object.
- The bucket is private, tenant-prefixed by business UUID, limited to 10 MiB and JPEG/PNG/WebP/PDF. Metadata has a tenant path constraint and MIME/size checks.

### Staging authorization
- business_bills has RLS enabled.
- Authenticated has SELECT/INSERT/DELETE table grants and column-level UPDATE grants for caption and bill_date. The two UPDATE column grants are present even though table-level has_table_privilege(...,'UPDATE') is false.
- RLS has member read, staff insert, author-or-admin update and author-or-admin delete policies.
- Direct DELETE is therefore a real active path for an author or administrator, not merely a theoretical table grant.
- No bill approval action is registered or active.

### Required adapter design
1. Metadata edit: typed allowlist limited to caption and bill_date; capture current values and a row version; preserve author-or-admin request rights and business scope.
2. Delete: do not physically delete metadata or the storage object at request time. Use an approved tombstone/soft-delete state and immutable request/evidence.
3. After approved execution, enqueue idempotent object cleanup. Keep a durable cleanup state, retry failures, and only finalize metadata removal after object deletion is confirmed (or retain a tombstone with explicit cleanup-failed state). Never lose the storage path before cleanup is complete.
4. Guard both metadata table writes and storage object deletion. A UI confirmation is not an authority approval. Preserve private bucket, tenant prefix, MIME/size and uploader/admin boundaries.
5. Add tests for metadata stale-version conflict, author/admin permissions, cross-business isolation, self-approval, duplicate request/execution, storage deletion failure/retry and orphan detection.

## Release posture

- No notebook or bill data, object, policy, grant or schema was modified in this audit.
- The notes adapter is blocked because the referenced table is absent in both inspected BizSathi environments; reconcile the application contract before adapter work.
- The bill adapter remains pending; no direct DELETE path has been disabled yet.
- Both domains remain release blockers for universal approval coverage.


Production parity check: read-only inspection shows the same bill-gallery RLS policy set in production and staging, including the uploader/admin DELETE policy. The same direct-delete and cleanup-order risk therefore exists in production. No bill metadata, storage object, grant or policy was changed.
