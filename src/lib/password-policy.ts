export const MIN_NEW_PASSWORD_LENGTH = 12;
export const MAX_NEW_PASSWORD_LENGTH = 128;

export function validateNewPassword(password: string): string | null {
  if (password.length < MIN_NEW_PASSWORD_LENGTH) {
    return `Use at least ${MIN_NEW_PASSWORD_LENGTH} characters. A longer, unique passphrase is recommended.`;
  }
  if (password.length > MAX_NEW_PASSWORD_LENGTH) {
    return `Use no more than ${MAX_NEW_PASSWORD_LENGTH} characters.`;
  }
  return null;
}
