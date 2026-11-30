import NepaliDate, { dateConfigMap } from 'nepali-date-converter';

const pad = (value: number) => String(value).padStart(2, '0');
const BS_MONTHS = ['Baisakh', 'Jestha', 'Asar', 'Shrawan', 'Bhadra', 'Aswin', 'Kartik', 'Mangsir', 'Poush', 'Magh', 'Falgun', 'Chaitra'] as const;

export function adToBsDate(adDate: string): string {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(adDate)) return '';
  const [year, month, day] = adDate.split('-').map(Number);
  const converted = new NepaliDate(new Date(year, month - 1, day));
  return converted.format('YYYY-MM-DD');
}

export function bsToAdDate(bsDate: string): string | null {
  const match = /^(\d{4})-(\d{2})-(\d{2})$/.exec(bsDate);
  if (!match) return null;

  const [, yearText, monthText, dayText] = match;
  const year = Number(yearText);
  const month = Number(monthText);
  const day = Number(dayText);
  if (month < 1 || month > 12 || day < 1) return null;
  const monthLengths = dateConfigMap[String(year)] as Record<string, number> | undefined;
  const daysInMonth = monthLengths?.[BS_MONTHS[month - 1]];
  if (!daysInMonth || day > daysInMonth) return null;

  const nepali = new NepaliDate(year, month - 1, day);
  const ad = nepali.toJsDate();
  const roundTrip = new NepaliDate(ad).getBS();
  if (roundTrip.year !== year || roundTrip.month !== month - 1 || roundTrip.date !== day) return null;

  return `${ad.getFullYear()}-${pad(ad.getMonth() + 1)}-${pad(ad.getDate())}`;
}

export function formatBsDate(adDate: string): string {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(adDate)) return adDate;
  const [year, month, day] = adDate.split('-').map(Number);
  return new NepaliDate(new Date(year, month - 1, day)).format('YYYY MMMM DD');
}
