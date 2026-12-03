import { describe, expect, it } from 'vitest';
import { MAX_NEW_PASSWORD_LENGTH, MIN_NEW_PASSWORD_LENGTH, validateNewPassword } from './password-policy';

describe('new password policy', () => {
  it('requires a 12-character minimum for password changes and recovery', () => {
    expect(MIN_NEW_PASSWORD_LENGTH).toBe(12);
    expect(validateNewPassword('short-pass')).toContain('12 characters');
    expect(validateNewPassword('long-enough-pass')).toBeNull();
  });

  it('allows long passphrases up to the supported input limit', () => {
    expect(validateNewPassword('a'.repeat(MAX_NEW_PASSWORD_LENGTH))).toBeNull();
    expect(validateNewPassword('a'.repeat(MAX_NEW_PASSWORD_LENGTH + 1))).toContain('128 characters');
  });
});
