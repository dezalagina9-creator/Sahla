// القيد المزدوج (مطابق لـ src/core/accounting.ts).

const int _maxSafe = 9007199254740991;

class JournalAmountLine {
  const JournalAmountLine({this.accountId, required this.debit, required this.credit, this.description});
  final String? accountId;
  final int debit;
  final int credit;
  final String? description;

  Map<String, dynamic> toRpc() => <String, dynamic>{
        'account_id': accountId,
        'debit': debit,
        'credit': credit,
        'description': (description ?? '').trim().isEmpty ? null : description!.trim(),
      };
}

class JournalTotals {
  const JournalTotals(this.debit, this.credit);
  final int debit;
  final int credit;
  int get difference => debit - credit;

  @override
  bool operator ==(Object other) => other is JournalTotals && other.debit == debit && other.credit == credit;
  @override
  int get hashCode => Object.hash(debit, credit);
  @override
  String toString() => 'JournalTotals($debit, $credit)';
}

JournalTotals journalTotals(List<JournalAmountLine> lines) {
  var d = 0, c = 0;
  for (final l in lines) {
    if (l.debit > 0) d += l.debit;
    if (l.credit > 0) c += l.credit;
  }
  return JournalTotals(d, c);
}

bool _safe(int v) => v.abs() <= _maxSafe;

/// بترجّع رسالة الخطأ، أو null لو القيد سليم.
String? validateJournal(List<JournalAmountLine> lines) {
  if (lines.length < 2 || lines.length > 100) {
    return 'لازم القيد يحتوي على سطرين على الأقل وبحد أقصى 100 سطر';
  }
  final bad = lines.any((JournalAmountLine l) =>
      l.accountId == null ||
      l.accountId!.isEmpty ||
      !_safe(l.debit) ||
      !_safe(l.credit) ||
      l.debit < 0 ||
      l.credit < 0 ||
      !((l.debit > 0 && l.credit == 0) || (l.credit > 0 && l.debit == 0)));
  if (bad) return 'راجع الحسابات والمبالغ: كل سطر لازم يكون مدين أو دائن فقط وبمبلغ صحيح';
  final t = journalTotals(lines);
  if (t.debit <= 0 || t.debit != t.credit) {
    return 'القيد غير متوازن: إجمالي المدين لازم يساوي إجمالي الدائن';
  }
  return null;
}

/// رصيد الحساب حسب طبيعته: أصول/مصروفات = مدين − دائن، والباقي دائن − مدين.
int accountNormalBalance(String type, int debitBalance, int creditBalance) =>
    (type == 'asset' || type == 'expense') ? debitBalance - creditBalance : creditBalance - debitBalance;

/// ملخص القوائم المالية من أرصدة ميزان المراجعة (نفس حسابات شاشة المحاسبة في الويب).
class FinancialStatements {
  const FinancialStatements({
    required this.revenue,
    required this.expense,
    required this.assets,
    required this.liabilities,
    required this.equity,
  });
  final int revenue;
  final int expense;
  final int assets;
  final int liabilities;
  final int equity;

  int get netIncome => revenue - expense;

  /// الميزانية متوازنة: الأصول = الالتزامات + حقوق الملكية + صافي الدخل.
  int get balanceCheck => assets - (liabilities + equity + netIncome);
  bool get isBalanced => balanceCheck == 0;
}

class TrialBalanceRow {
  const TrialBalanceRow({
    required this.accountId,
    required this.code,
    required this.name,
    required this.accountType,
    required this.debit,
    required this.credit,
    required this.debitBalance,
    required this.creditBalance,
  });

  final String accountId;
  final String code;
  final String name;
  final String accountType;
  final int debit;
  final int credit;
  final int debitBalance;
  final int creditBalance;

  factory TrialBalanceRow.fromJson(Map<String, dynamic> j) => TrialBalanceRow(
        accountId: j['account_id'] as String,
        code: (j['code'] ?? '') as String,
        name: (j['name'] ?? '') as String,
        accountType: (j['account_type'] ?? '') as String,
        debit: (j['debit'] as num? ?? 0).toInt(),
        credit: (j['credit'] as num? ?? 0).toInt(),
        debitBalance: (j['debit_balance'] as num? ?? 0).toInt(),
        creditBalance: (j['credit_balance'] as num? ?? 0).toInt(),
      );
}

FinancialStatements financialStatements(List<TrialBalanceRow> rows) {
  int sum(String type, bool debitSide) => rows
      .where((TrialBalanceRow r) => r.accountType == type)
      .fold<int>(0, (int s, TrialBalanceRow r) => s + (debitSide ? r.debitBalance : r.creditBalance));
  return FinancialStatements(
    revenue: sum('revenue', false) - sum('revenue', true),
    expense: sum('expense', true) - sum('expense', false),
    assets: sum('asset', true) - sum('asset', false),
    liabilities: sum('liability', false) - sum('liability', true),
    equity: sum('equity', false) - sum('equity', true),
  );
}
