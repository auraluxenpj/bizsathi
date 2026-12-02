import { createFileRoute } from '@tanstack/react-router';
import { authenticateCronRequest } from '@/integrations/supabase/cron-auth';

type Db = {
  rpc: (name: string, args: Record<string, unknown>) => Promise<{ data: unknown; error: { message: string } | null }>;
  storage: { from: (bucket: string) => { remove: (paths: string[]) => Promise<{ data: unknown; error: { message: string } | null }> } };
};
type CleanupRow = { id: string; storage_path: string; attempts: number };

function json(body: unknown, status = 200) {
  return Response.json(body, { status, headers: { 'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff' } });
}

export const Route = createFileRoute('/api/internal/bill-storage-cleanup')({
  server: { handlers: { POST: async ({ request }) => {
    const denied = await authenticateCronRequest(request, 'WEBSITE_INVENTORY_SYNC_SECRET');
    if (denied) return denied;
    let body: unknown;
    try { body = await request.json(); } catch { return json({ error: 'Invalid request body' }, 400); }
    if (!body || typeof body !== 'object' || !('action' in body) || body.action !== 'process_bill_cleanup') {
      return json({ error: 'Invalid action' }, 400);
    }
    const lease = crypto.randomUUID();
    try {
      const { supabaseAdmin } = await import('@/integrations/supabase/client.server');
      const db = supabaseAdmin as unknown as Db;
      const claimed = await db.rpc('claim_bill_storage_cleanup', { _lease: lease, _limit: 20 });
      if (claimed.error || !Array.isArray(claimed.data)) return json({ error: 'Bill cleanup queue is unavailable' }, 503);
      const rows = claimed.data as CleanupRow[];
      let completed = 0, failed = 0;
      for (const row of rows) {
        if (!row || typeof row.id !== 'string' || typeof row.storage_path !== 'string'
          || !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\//i.test(row.storage_path)) {
          failed += 1;
          if (typeof row?.id === 'string') await db.rpc('fail_bill_storage_cleanup', {
            _id: row.id, _lease: lease, _error: 'Invalid tenant-prefixed bill storage path',
          });
          continue;
        }
        const removed = await db.storage.from('bills').remove([row.storage_path]);
        if (removed.error) {
          failed += 1;
          await db.rpc('fail_bill_storage_cleanup', {
            _id: row.id, _lease: lease, _error: removed.error.message,
          });
          continue;
        }
        const finished = await db.rpc('finish_bill_storage_cleanup', { _id: row.id, _lease: lease });
        if (finished.error || finished.data !== true) {
          failed += 1;
          await db.rpc('fail_bill_storage_cleanup', {
            _id: row.id, _lease: lease, _error: finished.error?.message ?? 'Cleanup lease was lost after file removal',
          });
          continue;
        }
        completed += 1;
      }
      return json({ claimed: rows.length, completed, failed });
    } catch {
      return json({ error: 'Bill cleanup worker failed' }, 503);
    }
  } } },
});
