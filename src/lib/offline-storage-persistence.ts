/** Describe whether the browser granted persistent storage; this is not an eviction guarantee. */
export function storagePersistenceMessage(persisted: boolean | undefined): string {
  if (persisted === true) return 'Persistent storage granted by browser';
  if (persisted === false) return 'Browser did not grant persistent storage; offline drafts may be removed by browser cleanup';
  return 'Persistent storage status unavailable; offline drafts may be removed by browser cleanup';
}
