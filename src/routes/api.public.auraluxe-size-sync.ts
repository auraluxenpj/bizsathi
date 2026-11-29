import { createFileRoute } from '@tanstack/react-router';
import { z } from 'zod';

const BUSINESS_ID = 'c0f0ed15-97e4-4859-ac8f-a2d4e81f5b01';
const AURALUXE_URL = 'https://www.auraluxe.com.np/api/public/auraluxe-size-catalogue';
const schema = z.object({
  ok: z.literal(true),
  count: z.number().int().min(1).max(500),
  items: z.array(z.object({
    product_id: z.string().uuid(),
    sizes: z.array(z.string().min(1).max(30)).max(30),
  }).strict()).min(1).max(500),
}).strict();
type Db = { rpc: (name: string, args: Record<string, unknown>) => Promise<{ data: unknown; error: { message: string } | null }> };
function equal(a: string, b: string): boolean {
  const x = new TextEncoder().encode(a), y = new TextEncoder().encode(b);
  let diff = x.length ^ y.length;
  for (let i = 0; i < Math.max(x.length, y.length); i += 1) diff |= (x[i] ?? 0) ^ (y[i] ?? 0);
  return diff === 0;
}
function json(body: unknown, status = 200): Response {
  return Response.json(body, { status, headers: { 'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff' } });
}

/** Internal scheduled pull: the remote endpoint exposes only mapped product IDs and size lists. */
export const Route = createFileRoute('/api/public/auraluxe-size-sync')({
  server: { handlers: { POST: async ({ request }) => {
    const secret = process.env['WEBSITE_INVENTORY_SYNC_SECRET'] ?? '';
    const authorization = request.headers.get('authorization') ?? '';
    const supplied = authorization.startsWith('Bearer ') ? authorization.slice(7) : '';
    if (secret.length < 24 || !supplied || !equal(secret, supplied)) return json({ error: 'Unauthorized' }, 401);
    let body: unknown;
    try { body = await request.json(); } catch { return json({ error: 'Invalid request' }, 400); }
    if (!body || typeof body !== 'object' || !('action' in body) || body.action !== 'sync_sizes') {
      return json({ error: 'Invalid action' }, 400);
    }
    try {
      const response = await fetch(AURALUXE_URL, {
        method: 'GET',
        redirect: 'manual',
        signal: AbortSignal.timeout(20000),
        headers: { Authorization: `Bearer ${secret}`, Accept: 'application/json' },
      });
      if (!response.ok) return json({ error: `AURALUXE size feed returned HTTP ${response.status}` }, 503);
      const parsed = schema.safeParse(await response.json());
      if (!parsed.success || parsed.data.count !== parsed.data.items.length) return json({ error: 'AURALUXE returned an incomplete size snapshot' }, 503);
      const seen = new Set<string>();
      for (const item of parsed.data.items) {
        if (seen.has(item.product_id)) return json({ error: 'AURALUXE returned duplicate product IDs' }, 503);
        seen.add(item.product_id);
        const sizes = new Set<string>();
        for (const size of item.sizes) {
          if (sizes.has(size.toLowerCase())) return json({ error: 'AURALUXE returned duplicate size labels' }, 503);
          sizes.add(size.toLowerCase());
        }
      }
      const { supabaseAdmin } = await import('@/integrations/supabase/client.server');
      const db = supabaseAdmin as unknown as Db;
      const result = await db.rpc('apply_auraluxe_product_sizes', {
        _business_id: BUSINESS_ID,
        _items: parsed.data.items,
      });
      if (result.error || !result.data || typeof result.data !== 'object') {
        console.error('[auraluxe-size-sync] database rejected complete size snapshot', result.error?.message ?? 'invalid RPC response');
        return json({ error: 'BizSathi did not confirm size synchronization' }, 503);
      }
      return json({ ok: true, result: result.data });
    } catch (error) {
      console.error('[auraluxe-size-sync] failed', error);
      return json({ error: 'AURALUXE size synchronization unavailable' }, 503);
    }
  } } },
});
