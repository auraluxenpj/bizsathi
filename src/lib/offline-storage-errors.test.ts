import { describe, expect, it } from 'vitest';
import { offlineStorageError } from './offline-storage-errors';

describe('offline storage errors', () => {
  it('explains quota failures and confirms existing drafts are retained', () => {
    const error = offlineStorageError({ name: 'QuotaExceededError' }, 'Fallback');
    expect(error.message).toContain('Device storage is full');
    expect(error.message).toContain('Existing encrypted offline drafts were not deleted');
    expect(error.message).toContain('this change was not saved');
  });

  it('recognizes legacy quota error codes', () => {
    expect(offlineStorageError({ code: 22 }, 'Fallback').message).toContain('Device storage is full');
    expect(offlineStorageError({ code: 1014 }, 'Fallback').message).toContain('Device storage is full');
  });

  it('preserves the operation-specific fallback for other failures', () => {
    expect(offlineStorageError({ name: 'AbortError' }, 'Draft not saved because another tab changed it.').message)
      .toBe('Draft not saved because another tab changed it.');
  });
});
