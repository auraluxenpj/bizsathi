// @vitest-environment node
import { readFileSync } from 'node:fs';
import { runInNewContext } from 'node:vm';
import { describe, expect, it, vi } from 'vitest';

type LifecycleEvent = { waitUntil: (promise: Promise<unknown>) => void };

const workerSource = readFileSync(new URL('../../public/sw.js', import.meta.url), 'utf8');

function installWorker(shellResponse: unknown, fetchError?: Error) {
  const handlers = new Map<string, (event: LifecycleEvent) => void>();
  const cache = {
    addAll: vi.fn(async () => undefined),
    put: vi.fn(async () => undefined),
  };
  const caches = {
    open: vi.fn(async () => cache),
    keys: vi.fn(async () => []),
    delete: vi.fn(async () => true),
  };
  const fetch = vi.fn(async () => {
    if (fetchError) throw fetchError;
    return shellResponse;
  });
  const self = {
    location: { origin: 'https://bizsathi.test' },
    addEventListener: (type: string, handler: unknown) => {
      handlers.set(type, handler as (event: LifecycleEvent) => void);
    },
    skipWaiting: vi.fn(async () => undefined),
    clients: { claim: vi.fn(async () => undefined) },
  };

  runInNewContext(workerSource, { self, caches, fetch, URL, Promise });

  return {
    async install() {
      let pending: Promise<unknown> | undefined;
      handlers.get('install')?.({
        waitUntil: (promise) => { pending = promise; },
      });
      await pending;
    },
    cache,
    caches,
    fetch,
    self,
  };
}

function htmlResponse(html: string, options: {
  ok?: boolean;
  type?: string;
  contentType?: string;
} = {}) {
  return {
    ok: options.ok ?? true,
    type: options.type ?? 'basic',
    headers: { get: (name: string) => name === 'content-type' ? options.contentType ?? 'text/html; charset=utf-8' : null },
    clone: () => ({ text: async () => html }),
  };
}

const safeShell = '<!doctype html><html><head><meta name="bizsathi-pwa-shell" content="public-static-v1"/></head><body><!-- app mounts here --><script>/* bootstrap */</script></body></html>';

describe('service worker public-shell install boundary', () => {
  it('caches only the explicitly marked empty public shell', async () => {
    const worker = installWorker(htmlResponse(safeShell));
    await worker.install();

    expect(worker.fetch).toHaveBeenCalledWith('/_shell.html', { cache: 'reload' });
    expect(worker.cache.put).toHaveBeenCalledTimes(1);
    expect(worker.cache.put).toHaveBeenCalledWith('/_shell.html', expect.anything());
    expect(worker.cache.addAll).toHaveBeenCalledWith([
      '/offline.html',
      '/manifest.webmanifest',
      '/icons/bizsathi-icon.svg',
      '/brand/bizsathi-logo.svg',
    ]);
    expect(worker.self.skipWaiting).toHaveBeenCalledTimes(1);
  });

  it.each([
    ['missing public marker', safeShell.replace('<meta name="bizsathi-pwa-shell" content="public-static-v1"/>', '')],
    ['interactive form', safeShell.replace('</body>', '<form><button>Sign in</button></form></body>')],
    ['input control', safeShell.replace('</body>', '<input name="email"/></body>')],
    ['visible body content', safeShell.replace('<!-- app mounts here -->', '<main>Private dashboard</main>')],
    ['missing body element', safeShell.replace('<body><!-- app mounts here --><script>/* bootstrap */</script></body>', '<div>no body element</div>')],
  ])('does not cache a shell with %s', async (_label, html) => {
    const worker = installWorker(htmlResponse(html));
    await worker.install();

    expect(worker.cache.put).not.toHaveBeenCalled();
    expect(worker.self.skipWaiting).toHaveBeenCalledTimes(1);
  });

  it.each([
    ['non-HTML response', htmlResponse(safeShell, { contentType: 'application/json' })],
    ['opaque response', htmlResponse(safeShell, { type: 'opaque' })],
    ['failed response', htmlResponse(safeShell, { ok: false })],
  ])('does not cache a %s', async (_label, response) => {
    const worker = installWorker(response);
    await worker.install();

    expect(worker.cache.put).not.toHaveBeenCalled();
  });

  it('keeps the static offline install usable when the optional shell fetch fails', async () => {
    const worker = installWorker(null, new Error('network unavailable'));
    await expect(worker.install()).resolves.toBeUndefined();

    expect(worker.cache.addAll).toHaveBeenCalledTimes(1);
    expect(worker.cache.put).not.toHaveBeenCalled();
    expect(worker.self.skipWaiting).toHaveBeenCalledTimes(1);
  });
});
