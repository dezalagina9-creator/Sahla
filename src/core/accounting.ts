export interface JournalAmountLine { account_id?: string; debit: number; credit: number }
export interface JournalTotals { debit: number; credit: number; difference: number }
export const journalTotals = (lines: JournalAmountLine[]): JournalTotals => {
  const debit = lines.reduce((sum, line) => sum + Math.max(0, Number(line.debit) || 0), 0);
  const credit = lines.reduce((sum, line) => sum + Math.max(0, Number(line.credit) || 0), 0);
  return { debit, credit, difference: debit - credit };
};
export const validateJournal = (lines: JournalAmountLine[]): string | null => {
  if (!Array.isArray(lines) || lines.length < 2 || lines.length > 100) return 'لازم القيد يحتوي على سطرين على الأقل وبحد أقصى 100 سطر';
  if (lines.some((line) => !line.account_id || !Number.isSafeInteger(line.debit) || !Number.isSafeInteger(line.credit)
    || line.debit < 0 || line.credit < 0 || !((line.debit > 0 && line.credit === 0) || (line.credit > 0 && line.debit === 0)))) {
    return 'راجع الحسابات والمبالغ: كل سطر لازم يكون مدين أو دائن فقط وبمبلغ صحيح';
  }
  const totals = journalTotals(lines);
  if (totals.debit <= 0 || totals.debit !== totals.credit) return 'القيد غير متوازن: إجمالي المدين لازم يساوي إجمالي الدائن';
  return null;
};
export const accountNormalBalance = (type: string, debitBalance: number, creditBalance: number): number => {
  return type === 'asset' || type === 'expense'
    ? debitBalance - creditBalance
    : creditBalance - debitBalance;
};
