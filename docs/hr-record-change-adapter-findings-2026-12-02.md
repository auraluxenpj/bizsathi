# HR record-change adapter findings

Audit date: 2026-12-02
Branch: `feat/universal-record-change-approvals`
Status: staging/source audit only; no HR action is registered or active.

## Business and branch scope

HR records are business-scoped and many are branch-linked. Existing authorization uses `hr_is_manager(business_id)`, payroll-specific `hr_can_manage_payroll`, and delegated leave authority through `hr_is_leave_delegate(business_id, employee_user_id)`. Branch delegation is checked against `delegation_grants` and `can_access_branch`. A future adapter must retain these exact boundaries; do not convert delegated branch leave authority into general HR edit or delete permission.

## Existing record families and direct mutation paths

The current `src/lib/hrm.functions.ts` includes:
- Employee profile create/update on `hr_employee_records`.
- Attendance policy upsert and attendance insert/upsert, plus the separate `hr_clock_attendance` RPC.
- Leave type creation, leave request creation and the specialized `hr_review_leave_request` RPC.
- Leave balance adjustment through `hr_adjust_leave_balance`.
- Shift creation and shift-assignment upsert.
- Salary structure upsert.
- Payroll generation, approval and payment through dedicated RPCs.

Staging RLS confirms managers can update employee records, attendance, attendance policies, leave types, shifts, shift assignments and salary structures. Shift assignments also have a manager DELETE policy. Employees can update only their own pending leave request into pending/cancelled states; managers use the separate review policy/RPC. Payroll tables are read-only to ordinary API roles and use dedicated posting/review functions.

## Dependencies and immutable evidence

Staging confirms composite business-scoped foreign keys with `ON DELETE RESTRICT`:
- Employee records reference business membership and optional branch.
- Attendance, leave requests, leave balances, salary structures and shift assignments reference the employee within the same business.
- Leave balances reference leave types and source leave requests.
- Payroll items reference payroll runs and employees.
- Shift assignments reference shifts and branches.

Physical employee deletion is therefore unsafe and should not be supported. Employee exit should use the existing employment-status model after downstream access and payroll dependencies are evaluated.

Existing database guards:
- Approved leave requests are balance-checked before status transition and generate append-only leave-balance ledger entries after approval.
- Leave balance adjustment is a dedicated SECURITY DEFINER RPC with delegated branch-manager checks and a required reason for adjustments.
- Payroll item mutation is blocked after the payroll run leaves draft.
- Payroll run identity is immutable; approved runs cannot be rewritten, with only the controlled approved-to-paid transition allowed.
- Payroll generation, approval and payment use dedicated RPCs.

Leave-balance entries and overrides are ledger/evidence tables with read policies but no ordinary client mutation policy. Payroll items and runs are protected by mutation triggers. Preserve all these existing controls and bridge their outcomes into the common approval history rather than replacing them.

## Risks and required adapter boundaries

1. Employee profile corrections and employment-status changes are currently direct manager updates. They need a typed, business/branch-scoped adapter; preserve the employee's linked business membership and branch assignment. Do not treat access-role or membership changes as ordinary employee profile edits.
2. Attendance corrections are direct manager updates/upserts. Keep `hr_clock_attendance` as the trusted clock-in path; a correction adapter must distinguish source punches from manager corrections and retain actor/reason/history.
3. Attendance policy, leave type, shift, salary structure and shift-assignment updates are direct mutable paths. Each needs its own allowlist and stale-version check. Shift-assignment deletion currently has a direct manager RLS policy and is a specific delete-approval gap.
4. Leave request review is already a specialized approval workflow with delegated branch-manager exceptions only for balance overrides. Preserve it; bridge its request/reviewer/override evidence into the common history instead of adding a second approval that could double-approve or double-debit leave.
5. Leave balance entries, payroll items, payroll runs and payment status are not generic editable records. Corrections must use the existing leave ledger and payroll domain RPCs with linked compensating evidence.
6. Salary changes can alter generated payroll snapshots. Do not retroactively rewrite approved payroll items when salary structures are corrected.
7. Review whether all HR tables have append-only audit evidence. Staging showed leave/payroll enforcement triggers but no general before/after audit trigger for employee, attendance, shift, salary and policy rows. The common execution evidence and existing module audit must be made atomic for those mutable paths.

## Current disposition

No HR action has been registered or activated. No HR table, RLS policy, branch delegation, employee record, attendance entry, leave balance, payroll run, salary structure or payment was changed by this audit. HR adapter work remains pending and must preserve the specialized leave and payroll workflows.


## Follow-up privilege verification

A read-only staging inspection reconfirmed RLS is enabled on employee, attendance, attendance-policy, salary-structure, shift-assignment and bill tables. Authenticated has broad UPDATE grants on the HR mutable tables; RLS policies are currently the effective authorization boundary. Authenticated also has DELETE table privilege on these HR tables, but the inspected policies expose a manager DELETE policy specifically for shift assignments; the other HR tables have no corresponding DELETE policy in the policy inventory and therefore remain denied by RLS. Do not infer that a table-level grant alone permits a delete.

The employee, attendance, policy, shift-assignment and salary-structure UPDATE policies still permit direct manager mutation, so a UI-only approval workflow would be bypassable. The next HR database change must install typed source guards/capabilities and route the existing handlers through the adapter before any action is activated. Keep hr_clock_attendance, leave review/adjustment and payroll RPCs as distinct domain transitions.

No HR data, policies, grants or triggers were modified during this follow-up.


Production parity check: a read-only production policy inventory shows the same HR UPDATE policy set and the same shift-assignment DELETE policy as staging. This confirms the identified HR direct-mutation gaps are not staging-only. No production grants or policies were changed.
