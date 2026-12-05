import { describe, expect, it } from 'vitest';
import { classifyLoginIdentifier, normalizeLoginMobile, normalizeVerifiedNepalMobile } from './login-identifier';

describe('login identifier', () => {
  it('recognizes email addresses without regard to case', () => {
    expect(classifyLoginIdentifier(' Admin@Example.com ')).toEqual({
      type: 'email', value: 'admin@example.com',
    });
  });
  it('accepts a ten-digit Nepal mobile number', () => {
    expect(classifyLoginIdentifier('9812345678')).toEqual({
      type: 'mobile', value: '9812345678',
    });
  });
  it('normalizes Nepal country prefixes and separators', () => {
    expect(normalizeLoginMobile('+977 981-234-5678')).toBe('9812345678');
    expect(normalizeLoginMobile('9779812345678')).toBe('9812345678');
  });
  it('accepts Nepal mobile series 96, 97 and 98, including the 971 allocation', () => {
    expect(normalizeVerifiedNepalMobile('+977 961-234-5678')).toBe('9612345678');
    expect(normalizeVerifiedNepalMobile('9701234567')).toBe('9701234567');
    expect(normalizeVerifiedNepalMobile('9711234567')).toBe('9711234567');
    expect(normalizeVerifiedNepalMobile('9812345678')).toBe('9812345678');
    expect(normalizeVerifiedNepalMobile('8812345678')).toBeNull();
    expect(normalizeVerifiedNepalMobile('981234567')).toBeNull();
  });
  it('rejects incomplete or malformed mobile identifiers', () => {
    expect(normalizeLoginMobile('981234567')).toBeNull();
    expect(normalizeLoginMobile('98abc45678')).toBeNull();
  });
  it('recognizes ALEMP employee IDs case-insensitively', () => {
    expect(classifyLoginIdentifier('ALEMP0001')).toEqual({ type: 'employee', value: 'ALEMP0001' });
    expect(classifyLoginIdentifier('alemp0012')).toEqual({ type: 'employee', value: 'ALEMP0012' });
    expect(classifyLoginIdentifier('AL0001')).toBeNull();
  });
  it('does not classify an invalid identifier', () => {
    expect(classifyLoginIdentifier('not-an-email-or-mobile')).toBeNull();
  });
});
