// @vitest-environment node
import { describe, expect, it, vi } from 'vitest';
import { createOfflineVaultLockBridge } from './offline-vault-lock';

type Listener = (event: MessageEvent<unknown>) => void;
function channelPair() {
  const listeners: Listener[][] = [[], []];
  const make = (index: number) => ({
    addEventListener: (_type: 'message', listener: Listener) => listeners[index]!.push(listener),
    removeEventListener: (_type: 'message', listener: Listener) => { listeners[index] = listeners[index]!.filter(item => item !== listener); },
    postMessage: (data: unknown) => { listeners[1 - index]!.forEach(listener => listener({ data } as MessageEvent<unknown>)); },
    close: vi.fn(),
  });
  return [() => make(0), () => make(1)] as const;
}

describe('offline vault cross-tab lock bridge', () => {
  it('notifies another tab using a lock-only message', () => {
    const [first, second] = channelPair();
    const lockInSecondTab = vi.fn();
    const firstBridge = createOfflineVaultLockBridge(vi.fn(), first);
    const secondBridge = createOfflineVaultLockBridge(lockInSecondTab, second);
    firstBridge?.broadcastLock();
    expect(lockInSecondTab).toHaveBeenCalledTimes(1);
    firstBridge?.close();
    secondBridge?.close();
  });

  it('ignores messages that are not the versioned lock signal', () => {
    const [first, second] = channelPair();
    const lockInSecondTab = vi.fn();
    const firstBridge = createOfflineVaultLockBridge(vi.fn(), first);
    const secondBridge = createOfflineVaultLockBridge(lockInSecondTab, second);
    const channel = first();
    channel.postMessage({ type: 'draft', payload: 'must never be handled' });
    channel.postMessage({ type: 'lock', version: 2 });
    expect(lockInSecondTab).not.toHaveBeenCalled();
    firstBridge?.close();
    secondBridge?.close();
  });

  it('detaches its listener when closed', () => {
    const [first, second] = channelPair();
    const lockInSecondTab = vi.fn();
    const firstBridge = createOfflineVaultLockBridge(vi.fn(), first);
    const secondBridge = createOfflineVaultLockBridge(lockInSecondTab, second);
    secondBridge?.close();
    firstBridge?.broadcastLock();
    expect(lockInSecondTab).not.toHaveBeenCalled();
    firstBridge?.close();
  });
});
