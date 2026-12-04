const CHANNEL_NAME = 'bizsathi-offline-vault-lock-v1';

type LockMessage = { type: 'lock'; version: 1 };
type LockChannel = {
  addEventListener(type: 'message', listener: (event: MessageEvent<unknown>) => void): void;
  removeEventListener(type: 'message', listener: (event: MessageEvent<unknown>) => void): void;
  postMessage(message: unknown): void;
  close(): void;
};
type LockChannelFactory = () => LockChannel;

/** Broadcasts lock signals only; no account, branch, key, or draft data is sent. */
export function createOfflineVaultLockBridge(
  onLock: () => void,
  createChannel?: LockChannelFactory,
) {
  if (!createChannel && typeof BroadcastChannel === 'undefined') return null;

  let channel: LockChannel;
  try {
    channel = createChannel ? createChannel() : new BroadcastChannel(CHANNEL_NAME);
  } catch {
    // Browser support or channel construction can fail; local-tab locking still works.
    return null;
  }

  const onMessage = (event: MessageEvent<unknown>) => {
    const data = event.data as Partial<LockMessage> | null;
    if (data?.type === 'lock' && data.version === 1) onLock();
  };
  channel.addEventListener('message', onMessage);
  return {
    broadcastLock() {
      const message: LockMessage = { type: 'lock', version: 1 };
      channel.postMessage(message);
    },
    close() {
      channel.removeEventListener('message', onMessage);
      channel.close();
    },
  };
}
