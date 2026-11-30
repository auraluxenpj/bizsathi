import { describe, expect, it } from 'vitest';
import { adToBsDate, bsToAdDate, formatBsDate } from './nepali-date';

describe('Nepali calendar conversion', () => {
  it('converts AD to BS using English numerals', () => {
    expect(adToBsDate('2024-07-24')).toBe('2081-04-09');
    expect(formatBsDate('2024-07-24')).toBe('2081 Shrawan 09');
  });

  it('converts BS back to the original AD date', () => {
    expect(bsToAdDate('2081-04-09')).toBe('2024-07-24');
  });

  it('rejects invalid BS dates instead of silently rolling them over', () => {
    expect(bsToAdDate('2081-13-01')).toBeNull();
    expect(bsToAdDate('2081-04-33')).toBeNull();
    expect(bsToAdDate('not-a-date')).toBeNull();
  });

  it('keeps empty or malformed AD values safe', () => {
    expect(adToBsDate('')).toBe('');
    expect(formatBsDate('')).toBe('');
  });
});
