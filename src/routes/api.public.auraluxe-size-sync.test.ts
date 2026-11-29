import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

const mocks = vi.hoisted(() => ({ rpc: vi.fn() }));
vi.mock('@/integrations/supabase/client.server', () => ({ supabaseAdmin: { rpc: mocks.rpc } }));
import { Route } from './api.public.auraluxe-size-sync';

const SECRET = 'isolated-test-secret-with-more-than-24-chars';
const BUSINESS_ID = 'c0f0ed15-97e4-4859-ac8f-a2d4e81f5b01';
const items = [
  { product_id: '11111111-1111-4111-8111-111111111111', sizes: ['S', 'M', 'L'] },
  { product_id: '22222222-2222-4222-8222-222222222222', sizes: [] },
];
const handler = (Route as unknown as { options: { server: { handlers: { POST: (ctx: { request: Request }) => Promise<Response> } } } }).options.server.handlers.POST;
function invoke(body: unknown, token: string | null = SECRET) {
  return handler({ request: new Request('https://bizsathi.test/api/public/auraluxe-size-sync', {
    method: 'POST',
    headers: { 'content-type': 'application/json', ...(token ? { authorization: `Bearer ${token}` } : {}) },
    body: JSON.stringify(body),
  }) });
}
beforeEach(() => {
  process.env['WEBSITE_INVENTORY_SYNC_SECRET'] = SECRET;
  mocks.rpc.mockReset().mockResolvedValue({ data: { ok: true, products_received: 2, products_updated: 1 }, error: null });
});
afterEach(() => {
  vi.unstubAllGlobals();
  delete process.env['WEBSITE_INVENTORY_SYNC_SECRET'];
});

describe('AURALUXE size-only scheduled sync', () => {
  it('rejects unauthenticated requests before fetching the AURALUXE feed', async () => {
    const fetchMock = vi.fn();
    vi.stubGlobal('fetch', fetchMock);
    const response = await invoke({ action: 'sync_sizes' }, null);
    expect(response.status).toBe(401);
    expect(fetchMock).not.toHaveBeenCalled();
    expect(mocks.rpc).not.toHaveBeenCalled();
  });

  it('sends only the authenticated product ID and size snapshot to the size-only RPC', async () => {
    const fetchMock = vi.fn(async (_input: RequestInfo | URL, init?: RequestInit) => {
      expect(init?.method).toBe('GET');
      expect(new Headers(init?.headers).get('authorization')).toBe(`Bearer ${SECRET}`);
      return Response.json({ ok: true, count: items.length, items });
    });
    vi.stubGlobal('fetch', fetchMock);
    const response = await invoke({ action: 'sync_sizes' });
    expect(response.status).toBe(200);
    expect(await response.json()).toMatchObject({ ok: true });
    expect(mocks.rpc).toHaveBeenCalledWith('apply_auraluxe_product_sizes', {
      _business_id: BUSINESS_ID,
      _items: items,
    });
  });

  it('does not call the database for an incomplete or duplicate snapshot', async () => {
    vi.stubGlobal('fetch', vi.fn(async () => Response.json({ ok: true, count: 2, items: [items[0], items[0]] })));
    const response = await invoke({ action: 'sync_sizes' });
    expect(response.status).toBe(503);
    expect(mocks.rpc).not.toHaveBeenCalled();
  });

  it('rejects redirects instead of following a credential-bearing request', async () => {
    vi.stubGlobal('fetch', vi.fn(async () => new Response(null, { status: 302, headers: { location: 'https://attacker.invalid/' } })));
    const response = await invoke({ action: 'sync_sizes' });
    expect(response.status).toBe(503);
    expect(mocks.rpc).not.toHaveBeenCalled();
  });
});
