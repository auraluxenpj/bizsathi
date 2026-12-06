import { createFileRoute } from '@tanstack/react-router';
import { ApprovalCentre } from '@/components/approval-centre';
import { pageHead } from '@/lib/head';

export const Route = createFileRoute('/_authenticated/approvals')({
  head: () => pageHead('Approval Centre', 'Review controlled record corrections with independent approval and audit history.'),
  component: ApprovalCentre,
});
