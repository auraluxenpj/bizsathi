import { createServerFn } from '@tanstack/react-start';
import { z } from 'zod';
import type { Json } from '@/integrations/supabase/types';
import { requireSupabaseAuth } from '@/integrations/supabase/auth-middleware';
import { tenantInput } from './business-schemas';

const partyChangeInput = z.object({
  businessId: z.string().uuid(),
  partyId: z.string().uuid(),
  operation: z.enum(['edit', 'delete']),
  proposed: z.object({
    name: z.string().trim().min(1).max(200).optional(),
    phone: z.string().max(50).optional(),
    email: z.string().max(254).optional(),
    address: z.string().max(500).optional(),
    pan_vat_number: z.string().max(50).optional(),
    category: z.string().max(60).optional(),
    credit_limit: z.number().finite().nonnegative().max(999999999)
      .refine(value => Math.abs(value * 100 - Math.round(value * 100)) < 0.00001).nullable().optional(),
  }).strict().optional(),
  reason: z.string().trim().min(3).max(1000),
  idempotencyKey: z.string().min(8).max(160),
}).superRefine((value, ctx) => {
  if (value.operation === 'edit' && (!value.proposed || Object.keys(value.proposed).length === 0)) {
    ctx.addIssue({ code: 'custom', path: ['proposed'], message: 'Enter at least one contact field to change.' });
  }
  if (value.operation === 'delete' && value.proposed) {
    ctx.addIssue({ code: 'custom', path: ['proposed'], message: 'Deactivation does not accept edit fields.' });
  }
});

const decisionInput = z.object({
  requestId: z.string().uuid(),
  decision: z.enum(['approved', 'rejected']),
  reason: z.string().trim().min(3).max(1000),
});
const executionInput = z.object({ requestId: z.string().uuid(), idempotencyKey: z.string().min(8).max(160) });
type ApprovalRpc = (name: string, args: Record<string, unknown>) => Promise<{ data: unknown; error: { message: string } | null }>;

export type PartyApprovalRow = {
  request_id: string; source_record_id: string; operation: 'edit' | 'delete'; reason: string;
  source_snapshot: Record<string, unknown>; proposed_snapshot: Record<string, unknown> | null;
  requested_by: string; requested_at: string; decision: 'pending' | 'approved' | 'rejected' | 'withdrawn';
  decision_reason: string | null; decided_by: string | null; decided_at: string | null;
  execution_id: string | null; execution_outcome: 'executed' | 'failed' | 'stale' | 'blocked' | null; executed_at: string | null;
};

function rpc(client: Parameters<Parameters<typeof createServerFn>[0]['handler']>[0]['context']['supabase']) {
  return client.rpc as unknown as ApprovalRpc;
}

export const requestPartyRecordChange = createServerFn({ method: 'POST' })
  .middleware([requireSupabaseAuth]).inputValidator(partyChangeInput)
  .handler(async ({ data, context }) => {
    const { data: requestId, error } = await rpc(context.supabase)('request_party_record_change', {
      _business_id: data.businessId, _party_id: data.partyId, _operation: data.operation,
      _proposed: (data.proposed ?? null) as Json, _reason: data.reason, _idempotency_key: data.idempotencyKey,
    });
    if (error || typeof requestId !== 'string') throw new Error(error?.message ?? 'Contact approval request could not be created.');
    return { requestId };
  });

export const listPartyRecordChangeRequests = createServerFn({ method: 'GET' })
  .middleware([requireSupabaseAuth]).inputValidator(tenantInput)
  .handler(async ({ data, context }) => {
    const { data: rows, error } = await rpc(context.supabase)('list_party_record_change_requests', { _business_id: data.businessId });
    if (error) throw new Error('Contact approval history could not be loaded.');
    return (rows ?? []) as PartyApprovalRow[];
  });

export const decidePartyRecordChange = createServerFn({ method: 'POST' })
  .middleware([requireSupabaseAuth]).inputValidator(decisionInput)
  .handler(async ({ data, context }) => {
    const { data: decisionId, error } = await rpc(context.supabase)('decide_record_change_request', {
      _request_id: data.requestId, _decision: data.decision, _decision_reason: data.reason,
    });
    if (error || typeof decisionId !== 'string') throw new Error(error?.message ?? 'Contact approval decision could not be recorded.');
    return { decisionId };
  });

export const executePartyRecordChange = createServerFn({ method: 'POST' })
  .middleware([requireSupabaseAuth]).inputValidator(executionInput)
  .handler(async ({ data, context }) => {
    const { data: executionId, error } = await rpc(context.supabase)('execute_party_record_change', {
      _request_id: data.requestId, _idempotency_key: data.idempotencyKey,
    });
    if (error || typeof executionId !== 'string') throw new Error(error?.message ?? 'Approved contact change could not be executed.');
    return { executionId };
  });
