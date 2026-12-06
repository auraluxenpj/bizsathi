import { createServerFn } from '@tanstack/react-start';
import { z } from 'zod';
import type { Json } from '@/integrations/supabase/types';
import type { SupabaseClient } from '@supabase/supabase-js';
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

function rpc(client: SupabaseClient) {
  return client.rpc as unknown as ApprovalRpc;
}

export const requestPartyRecordChange = createServerFn({ method: 'POST' })
  .middleware([requireSupabaseAuth]).inputValidator(partyChangeInput)
  .handler(async ({ data, context }) => {
    const { data: requestId, error } = await rpc(context.supabase)('request_party_record_change', {
      _business_id: data.businessId, _party_id: data.partyId, _operation: data.operation,
      _proposed: (data.proposed ?? null) as Json, _reason: data.reason, _idempotency_key: data.idempotencyKey,
    });
    if (error?.message === 'Party approval action is not active') {
      // Safe zero-downtime rollout: before migration 0203, preserve the existing
      // permission-checked edit path. Once the action is active, this branch is
      // unreachable; after the database guard is installed, direct writes fail closed.
      const { data: party, error: partyError } = await context.supabase.from('parties')
        .select('kind').eq('business_id', data.businessId).eq('id', data.partyId).maybeSingle();
      if (partyError || !party) throw new Error('Contact record could not be verified for the temporary rollout path.');
      const area = party.kind === 'customer' ? 'customers' : party.kind === 'supplier' ? 'suppliers' : null;
      if (!area) throw new Error('Unsupported contact type.');
      if (data.operation === 'delete') {
        const permission = rpc(context.supabase);
        const [edit, remove] = await Promise.all([
          permission('has_permission', { _business: data.businessId, _perm: `${area}.edit` }),
          permission('has_permission', { _business: data.businessId, _perm: `${area}.delete` }),
        ]);
        if (edit.error || remove.error || !edit.data || !remove.data) {
          throw new Error('Contact deactivation requires both edit and delete permission.');
        }
      }
      const legacyUpdate = data.operation === 'delete' ? { is_active: false } : data.proposed;
      const { data: updated, error: updateError } = await context.supabase.from('parties')
        .update(legacyUpdate!).eq('business_id', data.businessId).eq('id', data.partyId).select('id').maybeSingle();
      if (updateError || !updated) throw new Error(updateError?.message ?? 'Contact could not be updated.');
      return { status: 'legacy_saved' as const };
    }
    if (error || typeof requestId !== 'string') throw new Error(error?.message ?? 'Contact approval request could not be created.');
    return { status: 'requested' as const, requestId };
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
