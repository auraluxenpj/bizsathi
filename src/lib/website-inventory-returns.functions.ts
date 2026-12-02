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

    const candidates = await userDb.rpc('list_website_inventory_return_candidates', {
      _business_id: data.businessId,
      _branch_id: data.branchId,
    });
    if (candidates.error) throw new Error('Website return eligibility could not be verified.');
    const parsed = candidatesSchema.parse(candidates.data ?? []);
    const sale = parsed.find(candidate => candidate.reservationId === data.reservationId);
    if (!sale || sale.branchId !== data.branchId) throw new Error('This website sale is not eligible for return at the selected branch.');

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

    const { supabaseAdmin } = await import('@/integrations/supabase/client.server');
    const result = await (supabaseAdmin as unknown as RpcClient).rpc('accept_website_inventory_return', {
      _business_id: data.businessId,
      _return_id: data.returnId,
      _reservation_id: data.reservationId,
      _reference: data.reference,
      _items: data.items,
    });
    if (result.error) throw new Error('Website return was not accepted. Refresh the return list before trying again.');
    return result.data;
  });
