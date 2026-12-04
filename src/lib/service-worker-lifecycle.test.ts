// @vitest-environment node
import { readFileSync } from 'node:fs';
import { runInNewContext } from 'node:vm';
import { describe, expect, it, vi } from 'vitest';

const source = readFileSync(new URL('../../public/sw.js', import.meta.url), 'utf8');

function workerHarness() {
  const handlers = new Map<string, (event: any) => void>();
  const cache = { addAll: vi.fn(async () => undefined), put: vi.fn(async () => undefined) };
  const caches = {
    open: vi.fn(async () => cache),
    keys: vi.fn(async () => [
      'bizsathi-static-v3',
      'bizsathi-static-v4',
      'sutra-static-v2',
      'bizsathi-private-data',
      'unrelated-cache',
    ]),
    delete: vi.fn(async () => true),
  };
  const self = {
    location: { origin: 'https://bizsathi.test' },
    addEventListener: (type: string, handler: (event: any) => void) => handlers.set(type, handler),
    skipWaiting: vi.fn(async () => undefined),
    clients: { claim: vi.fn(async () => undefined) },
  };
  const fetch = vi.fn(async () => ({
    ok: true,
    type: 'basic',
    headers: { get: () => 'text/html; charset=utf-8' },
    clone: () => ({ text: async () => '<!doctype html><html><head></head><body></body></html>' }),
  }));
  runInNewContext(source, { self, caches, fetch, URL, Promise });
  return { handlers, cache, caches, self, fetch };
}

async function runLifecycle(handler: (event: any) => void) {
  let pending: Promise<unknown> | undefined;
  handler({ waitUntil: (promise: Promise<unknown>) => { pending = promise; } });
  await pending;
}

describe('service worker lifecycle safety', () => {
  it('precaches only the declared public fallback and install assets', async () => {
    const worker = workerHarness();
    await runLifecycle(worker.handlers.get('install')!);
    expect(worker.caches.open).toHaveBeenCalledWith('bizsathi-static-v4');
    expect(worker.cache.addAll).toHaveBeenCalledWith([
      '/offline.html',
      '/manifest.webmanifest',
      '/icons/bizsathi-icon.svg',
      '/brand/bizsathi-logo.svg',
    ]);
    expect(worker.self.skipWaiting).toHaveBeenCalledOnce();
  });

  it('does not cache a shell containing visible personalized content', async () => {
    const worker = workerHarness();
    worker.fetch.mockResolvedValue({
      ok: true,
      type: 'basic',
      headers: { get: () => 'text/html' },
      clone: () => ({ text: async () =>
        '<html><head><meta name="bizsathi-pwa-shell" content="public-static-v1"/></head><body>Private dashboard</body></html>',
      }),
    });
    await runLifecycle(worker.handlers.get('install')!);
    expect(worker.cache.put).not.toHaveBeenCalled();
  });

  it('removes only obsolete static caches and preserves unrelated/private cache names', async () => {
    const worker = workerHarness();
    await runLifecycle(worker.handlers.get('activate')!);
    expect(worker.caches.delete.mock.calls).toEqual([
      ['bizsathi-static-v3'],
      ['sutra-static-v2'],
    ]);
    expect(worker.self.clients.claim).toHaveBeenCalledOnce();
  });
});
