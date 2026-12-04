import { describe, expect, it } from 'vitest';
import { storagePersistenceMessage } from './offline-storage-persistence';

describe('offline storage persistence status', () => {
  it('reports when persistent storage is granted', () => {
    expect(storagePersistenceMessage(true)).toBe('Persistent storage granted by browser');
  });

  it('warns when the browser declines persistence', () => {
    expect(storagePersistenceMessage(false)).toContain('may be removed by browser cleanup');
  });

  it('warns when the persistence API is unavailable or fails', () => {
    expect(storagePersistenceMessage(undefined)).toContain('status unavailable');
    expect(storagePersistenceMessage(undefined)).toContain('may be removed by browser cleanup');
  });
});
