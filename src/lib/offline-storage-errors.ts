/** Convert IndexedDB failures into actionable messages without touching retained records. */
export function offlineStorageError(error: unknown, fallback: string): Error {
  const candidate = error as { name?: unknown; code?: unknown } | null;
  const name = typeof candidate?.name === 'string' ? candidate.name : '';
  const code = typeof candidate?.code === 'number' ? candidate.code : undefined;

  if (name === 'QuotaExceededError' || code === 22 || code === 1014) {
    return new Error('Device storage is full. Free space on this device and try again. Existing encrypted offline drafts were not deleted; this change was not saved.');
  }

  return new Error(fallback);
}
