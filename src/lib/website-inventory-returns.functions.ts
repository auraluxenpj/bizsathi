import { createServerFn } from '@tanstack/react-start';
import { z } from 'zod';
import { requireSupabaseAuth } from '@/integrations/supabase/auth-middleware';
import { AURALUXE_BUSINESS_ID } from './website-sync';

const input = z.object({
  businessId: z.literal(AURALUXE_BUSINESS_ID),
  branchId: z.string().uuid(),
});
const returnItemInput = z.object({
  sku: z.string().trim().min(1).max(80),
  quantity: z.number().int().min(1).max(1_000_000),
  restockQuantity: z.number().int().min(0).max(1_000_000),
}).refine(item => item.restockQuantity <= item.quantity, {
  message: 'Restock quantity cannot exceed returned quantity.',
});
const acceptInput = input.extend({
  returnId: z.string().uuid(),
  reservationId: z.string().uuid(),
  reference: z.string().trim().min(1).max(160),
  items: z.array(returnItemInput).min(1).max(50),
});

const candidatesSchema = z.array(z.object({
  reservationId: z.string().uuid(),
  branchId: z.string().uuid(),
  reference: z.string(),
  finalizationReference: z.string().nullable(),
  committedAt: z.string(),
  items: z.array(z.object({
    sku: z.string(),
    soldQuantity: z.number().int().nonnegative(),
    returnedQuantity: z.number().int().nonnegative(),
    remainingQuantity: z.number().int().nonnegative(),
  })),
}));

type RpcResult = { data: unknown; error: { message?: string } | null };
type RpcClient = { rpc: (name: string, args: Record<string, unknown>) => Promise<RpcResult> };
type ExistingReturnQuery = {
  select: (columns: string) => ExistingReturnQuery;
  eq: (column: string, value: unknown) => ExistingReturnQuery;
  maybeSingle: () => Promise<{ data: { branch_id: string; reservation_id: string } | null; error: { message?: string } | null }>;
};
type AdminClient = RpcClient & { from: (table: string) => ExistingReturnQuery };

export const listWebsiteInventoryReturnCandidates = createServerFn({ method: 'GET' })
  .middleware([requireSupabaseAuth])
  .inputValidator(input)
  .handler(async ({ data, context }) => {
    const result = await (context.supabase as unknown as RpcClient).rpc(
      'list_website_inventory_return_candidates',
      { _business_id: data.businessId, _branch_id: data.branchId },
    );
    if (result.error) throw new Error('Website return list could not be loaded. Check branch access and inventory-view permission.');
    return candidatesSchema.parse(result.data ?? []);
  });

export const acceptWebsiteInventoryReturn = createServerFn({ method: 'POST' })
  .middleware([requireSupabaseAuth])
  .inputValidator(acceptInput)
  .handler(async ({ data, context }) => {
    const userDb = context.supabase as unknown as RpcClient;
    const role = await userDb.rpc('has_business_role', {
      _business_id: data.businessId,
      _min_role: 'admin',
    });
    if (role.error || role.data !== true) throw new Error('Administrator approval is required to accept a website return.');
    const branchAccess = await userDb.rpc('can_access_branch', {
      _business_id: data.businessId,
      _branch_id: data.branchId,
    });
    if (branchAccess.error || branchAccess.data !== true) throw new Error('Access to the selected fulfilment branch is required.');

    const { supabaseAdmin } = await import('@/integrations/supabase/client.server');
    const adminDb = supabaseAdmin as unknown as AdminClient;
    // Check the immutable return ID first. This preserves exact retries after a
    // successful partial return has reduced the remaining quantity in the queue.
    const existing = await adminDb.from('website_inventory_returns')
      .select('branch_id,reservation_id')
      .eq('business_id', data.businessId)
      .eq('id', data.returnId)
      .maybeSingle();
    if (existing.error) throw new Error('Existing return identity could not be checked.');

    if (existing.data) {
      if (existing.data.branch_id !== data.branchId || existing.data.reservation_id !== data.reservationId) {
        throw new Error('This return ID is already assigned to a different sale or branch.');
      }
      // The immutable RPC below compares the complete original payload and rejects edits.
    } else {
      const candidates = await userDb.rpc('list_website_inventory_return_candidates', {
        _business_id: data.businessId,
        _branch_id: data.branchId,
      });
      if (candidates.error) throw new Error('Website return eligibility could not be verified.');
      const parsed = candidatesSchema.parse(candidates.data ?? []);
      const sale = parsed.find(candidate => candidate.reservationId === data.reservationId);
      if (!sale || sale.branchId !== data.branchId) {
        throw new Error('This website sale is no longer eligible for a new return. Refresh the return list.');
      }
      const seen = new Set<string>();
      for (const item of data.items) {
        const key = item.sku.toLocaleLowerCase();
        if (seen.has(key)) throw new Error('Combine duplicate SKU return lines before accepting.');
        seen.add(key);
        const soldLine = sale.items.find(line => line.sku.toLocaleLowerCase() === key);
        if (!soldLine || item.quantity > soldLine.remainingQuantity) {
          throw new Error(`Return quantity exceeds the remaining sold quantity for SKU ${item.sku}.`);
        }
      }
    }

    const result = await adminDb.rpc('accept_website_inventory_return', {
      _business_id: data.businessId,
      _return_id: data.returnId,
      _reservation_id: data.reservationId,
      _reference: data.reference,
      _items: data.items,
    });
    if (result.error) throw new Error('Website return was not accepted. Refresh the return list before trying again.');
    return result.data;
  });
