// @vitest-environment node
import { readFileSync } from 'node:fs';
import { runInNewContext } from 'node:vm';
import { describe, expect, it, vi } from 'vitest';

const source = readFileSync(new URL('../../public/sw.js', import.meta.url), 'utf8');
const emptyShell = '<html><head></head><body></body></html>';

function installHarness(response: unknown) {
  const handlers = new Map<string, (event: { waitUntil: (promise: Promise<unknown>) => void }) => void>();
  const cache = { addAll: vi.fn(async () => undefined), put: vi.fn(async () => undefined) };
  const caches = { open: vi.fn(async () => cache) };
  const self = {
    location: { origin: 'https://bizsathi.test' },
    addEventListener: (type: string, handler: (event: { waitUntil: (promise: Promise<unknown>) => void }) => void) => handlers.set(type, handler),
    skipWaiting: vi.fn(async () => undefined),
  };
  const fetch = vi.fn(async () => response);
  runInNewContext(source, { self, caches, fetch, URL, Promise });
  return { handlers, cache, caches, self, fetch };
}

async function install(worker: ReturnType<typeof installHarness>) {
  let completion: Promise<unknown> | undefined;
  worker.handlers.get('install')?.({ waitUntil: (promise) => { completion = promise; } });
  await completion;
}

function htmlResponse(html: string, options: { type?: string; contentType?: string; ok?: boolean } = {}) {
  return {
    ok: options.ok ?? true,
    type: options.type ?? 'basic',
    headers: { get: () => options.contentType ?? 'text/html; charset=utf-8' },
    clone: () => ({ text: async () => html }),
  };
}

describe('public PWA shell cache guards', () => {
  it('caches only a same-origin basic HTML response with an empty public shell body', async () => {
    const worker = installHarness(htmlResponse(emptyShell));
    await install(worker);
    expect(worker.cache.put).toHaveBeenCalledTimes(1);
    expect(worker.cache.put).toHaveBeenCalledWith('/_shell.html', expect.anything());
  });

  it.each([
    ['opaque response', htmlResponse(emptyShell, { type: 'opaque' })],
    ['non-HTML response', htmlResponse(emptyShell, { contentType: 'application/json' })],
    ['unsuccessful response', htmlResponse(emptyShell, { ok: false })],
    ['HTML with a visible email', htmlResponse('<html><head></head><body></body><!-- user@example.com --></html>')],
    ['HTML with a UUID', htmlResponse('<html><head></head><body></body><!-- 123e4567-e89b-42d3-a456-426614174000 --></html>')],
    ['HTML with a form', htmlResponse('<html><head></head><body><form></form></body></html>')],
    ['HTML with an input', htmlResponse('<html><head></head><body><input /></body></html>')],
    ['HTML with visible content', htmlResponse('<html><head></head><body><main>Private workspace</main></body></html>')],
    ['HTML with missing closing body tag', htmlResponse('<html><head></head><body>')],
  ])('does not cache %s', async (_label, response) => {
    const worker = installHarness(response);
    await install(worker);
    expect(worker.cache.put).not.toHaveBeenCalled();
  });

  it('keeps installation successful when the optional shell fetch fails', async () => {
    const worker = installHarness(null);
    worker.fetch.mockRejectedValueOnce(new Error('shell route unavailable'));
    await expect(install(worker)).resolves.toBeUndefined();
    expect(worker.cache.addAll).toHaveBeenCalledWith([
      '/offline.html',
      '/manifest.webmanifest',
      '/icons/bizsathi-icon.svg',
      '/brand/bizsathi-logo.svg',
    ]);
    expect(worker.self.skipWaiting).toHaveBeenCalledOnce();
  });
});
