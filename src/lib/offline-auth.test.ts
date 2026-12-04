import { describe, expect, it } from 'vitest';
import { shouldAllowAuthenticatedRoute } from './offline-auth';

describe('offline authenticated route access', () => {
  it('allows a persisted session to enter the app shell while offline', () => {
    expect(shouldAllowAuthenticatedRoute({
      hasSession: true,
      isOnline: false,
      hasValidatedUser: false,
    })).toBe(true);
  });

  it('requires server validation when online', () => {
    expect(shouldAllowAuthenticatedRoute({
      hasSession: true,
      isOnline: true,
      hasValidatedUser: false,
    })).toBe(false);
    expect(shouldAllowAuthenticatedRoute({
      hasSession: true,
      isOnline: true,
      hasValidatedUser: true,
    })).toBe(true);
  });

  it('never allows access without a locally persisted session', () => {
    expect(shouldAllowAuthenticatedRoute({
      hasSession: false,
      isOnline: false,
      hasValidatedUser: false,
    })).toBe(false);
    expect(shouldAllowAuthenticatedRoute({
      hasSession: false,
      isOnline: true,
      hasValidatedUser: true,
    })).toBe(false);
  });
});
