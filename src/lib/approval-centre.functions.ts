import { createServerFn } from '@tanstack/react-start';
import { z } from 'zod';
import { requireSupabaseAuth } from '@/integrations/supabase/auth-middleware';

const id = z.string().uuid();
const inboxInput = z.object({ businessId: id });

export type ApprovalInboxRow = {
  request_id: string;
  source_record_id: string;
  action_code: string;
  operation: string;
  reason: string;
  source_snapshot: Record<string, unknown>;
  proposed_snapshot: Record<string, unknown> | null;
  requested_by: string;
  requested_at: string;
  decision: string;
  decision_reason: string | null;
  decided_by: string | null;
  decided_at: string | null;
  execution_id: string | null;
  execution_outcome: string | null;
  executed_at: string | null;
};

function fail(message: string, error?: { code?: string; message?: string }): never {
  if (error) console.error(message, error.code, error.message);
  throw new Error(message);
}

export const getApprovalInbox = createServerFn({ method: 'GET' })
  .middleware([requireSupabaseAuth])
  .inputValidator(inboxInput)
  .handler(async ({ data, context }) => {
    const [vehicle, financial] = await Promise.all([
      context.supabase.rpc('list_vehicle_record_change_requests', { _business_id: data.businessId }),
      context.supabase.rpc('list_vehicle_financial_record_change_requests', { _business_id: data.businessId }),
    ]);
    if (vehicle.error) fail('Vehicle approval requests could not be loaded.', vehicle.error);
    if (financial.error) fail('Vehicle financial approval requests could not be loaded.', financial.error);
    const rows = [
      ...((vehicle.data ?? []) as ApprovalInboxRow[]),
      ...((financial.data ?? []) as ApprovalInboxRow[]),
    ].sort((a, b) => Date.parse(b.requested_at) - Date.parse(a.requested_at));
    return { userId: context.userId, rows };
  });

const decisionInput = z.object({
  requestId: id,
  decision: z.enum(['approved', 'rejected']),
  reason: z.string().trim().min(3).max(1000),
});

export const decideApprovalInboxRequest = createServerFn({ method: 'POST' })
  .middleware([requireSupabaseAuth])
  .inputValidator(decisionInput)
  .handler(async ({ data, context }) => {
    const { data: decisionId, error } = await context.supabase.rpc('decide_record_change_request', {
      _request_id: data.requestId,
      _decision: data.decision,
      _decision_reason: data.reason,
    });
    if (error || !decisionId) fail('Approval decision could not be recorded. Check reviewer authority and separation of duties.', error ?? undefined);
    return { decisionId: decisionId as string };
  });

const executeInput = z.object({ businessId: id, requestId: id });

export const executeApprovalInboxRequest = createServerFn({ method: 'POST' })
  .middleware([requireSupabaseAuth])
  .inputValidator(executeInput)
  .handler(async ({ data, context }) => {
    const [vehicle, financial] = await Promise.all([
      context.supabase.rpc('list_vehicle_record_change_requests', { _business_id: data.businessId }),
      context.supabase.rpc('list_vehicle_financial_record_change_requests', { _business_id: data.businessId }),
    ]);
    if (vehicle.error) fail('Approval request could not be verified.', vehicle.error);
    if (financial.error) fail('Approval request could not be verified.', financial.error);
    const vehicleRequest = ((vehicle.data ?? []) as ApprovalInboxRow[]).find(row => row.request_id === data.requestId);
    const financialRequest = ((financial.data ?? []) as ApprovalInboxRow[]).find(row => row.request_id === data.requestId);
    const request = vehicleRequest ?? financialRequest;
    if (!request || request.decision !== 'approved' || request.execution_id) {
      fail('This request is not approved and ready for execution, or it is outside your accessible approval scope.');
    }
    const idempotencyKey = 'approval-centre-exec-' + request.request_id;
    const rpc = vehicleRequest
      ? 'execute_vehicle_record_change'
      : 'execute_vehicle_financial_record_change';
    const { data: executionId, error } = await context.supabase.rpc(rpc, {
      _request_id: request.request_id,
      _idempotency_key: idempotencyKey,
    });
    if (error || !executionId) fail('Approved change could not be executed. Check current authority, source version and posting status.', error ?? undefined);
    return { executionId: executionId as string };
  });
