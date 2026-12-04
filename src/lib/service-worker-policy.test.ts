// @vitest-environment node
import { readFileSync } from 'node:fs';
import { runInNewContext } from 'node:vm';
import { describe, expect, it, vi } from 'vitest';

type RequestLike = { method: string; url: string; mode: string };
type FetchEventLike = {
  request: RequestLike;
  respondWith: (response: Promise<unknown>) => void;
};
type FetchHandler = (event: FetchEventLike) => void;

const workerSource = readFileSync(new URL('../../public/sw.js', import.meta.url), 'utf8');

function createWorker(cachedResponse: unknown = null) {
  const handlers = new Map<string, FetchHandler>();
  const cache = { put: vi.fn(async () => undefined) };
  const caches = {
    match: vi.fn(async () => cachedResponse),
    open: vi.fn(async () => cache),
    keys: vi.fn(async () => []),
    delete: vi.fn(async () => true),
  };
  const networkFetch = vi.fn(async () => ({ ok: true, type: 'basic', clone: () => ({ cached: true }) }));
  const self = {
    location: { origin: 'https://bizsathi.test' },
    addEventListener: (type: string, handler: unknown) => {
      handlers.set(type, handler as FetchHandler);
    },
    skipWaiting: vi.fn(async () => undefined),
    clients: { claim: vi.fn(async () => undefined) },
  };

  runInNewContext(workerSource, { self, caches, fetch: networkFetch, URL, Promise });

  return {
    handleFetch(request: RequestLike) {
      const respondWith = vi.fn();
      handlers.get('fetch')?.({ request, respondWith });
      return { respondWith };
    },
    caches,
    cache,
    networkFetch,
  };
}

describe('service worker cache boundaries', () => {
  it('does not intercept POST requests, including navigations', () => {
    const worker = createWorker();
    const { respondWith } = worker.handleFetch({
      method: 'POST',
      url: 'https://bizsathi.test/api/transactions',
      mode: 'navigate',
    });

    expect(respondWith).not.toHaveBeenCalled();
    expect(worker.caches.open).not.toHaveBeenCalled();
  });

  it.each([
    '/rest/v1/products',
    '/auth/v1/token',
    '/functions/v1/confirm-sale',
    '/storage/v1/object/private/report.pdf',
    '/rpc/post_sale',
    '/api/transactions',
  ])('does not intercept protected endpoint %s', (path) => {
    const worker = createWorker();
    const { respondWith } = worker.handleFetch({
      method: 'GET',
      url: `https://bizsathi.test${path}`,
      mode: 'cors',
    });

    expect(respondWith).not.toHaveBeenCalled();
    expect(worker.caches.open).not.toHaveBeenCalled();
  });

  it('does not intercept requests to another origin', () => {
    const worker = createWorker();
    const { respondWith } = worker.handleFetch({
      method: 'GET',
      url: 'https://supabase.example.test/rest/v1/products',
      mode: 'cors',
    });

    expect(respondWith).not.toHaveBeenCalled();
  });

  it('uses network-first navigation and falls back without caching HTML', async () => {
    const shell = { source: 'public-shell' };
    const worker = createWorker();
    worker.networkFetch.mockRejectedValue(new Error('offline'));
    worker.caches.match.mockImplementation(async (key: unknown) =>
      key === '/_shell.html' ? shell : null,
    );

    const { respondWith } = worker.handleFetch({
      method: 'GET',
      url: 'https://bizsathi.test/dashboard',
      mode: 'navigate',
    });

    expect(respondWith).toHaveBeenCalledTimes(1);
    const response = await respondWith.mock.calls[0]?.[0];
    expect(response).toBe(shell);
    expect(worker.caches.open).not.toHaveBeenCalled();
  });

  it('serves a cached build asset without a network request', async () => {
    const asset = { source: 'cached-build-asset' };
    const worker = createWorker(asset);

    const { respondWith } = worker.handleFetch({
      method: 'GET',
      url: 'https://bizsathi.test/assets/app-abc123.js',
      mode: 'cors',
    });

    expect(respondWith).toHaveBeenCalledTimes(1);
    await expect(respondWith.mock.calls[0]?.[0]).resolves.toBe(asset);
    expect(worker.networkFetch).not.toHaveBeenCalled();
  });

  it('caches a successful same-origin build asset only after network fetch', async () => {
    const cachedCopy = { cached: true };
    const response = { ok: true, type: 'basic', clone: () => cachedCopy };
    const request = {
      method: 'GET',
      url: 'https://bizsathi.test/assets/app-abc123.js',
      mode: 'cors',
    };
    const worker = createWorker();
    worker.networkFetch.mockResolvedValue(response);

    const { respondWith } = worker.handleFetch(request);

    await expect(respondWith.mock.calls[0]?.[0]).resolves.toBe(response);
    expect(worker.caches.open).toHaveBeenCalledWith('bizsathi-static-v4');
    expect(worker.cache.put).toHaveBeenCalledWith(request, cachedCopy);
  });
});
