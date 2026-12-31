// الدفع المقسّم والآجل (مطابق لـ src/core/payments.ts).
import 'money.dart';

enum PayMethod { cash, card, wallet, loyalty, credit }

PayMethod payMethodFrom(String s) => PayMethod.values.firstWhere((PayMethod m) => m.name == s, orElse: () => PayMethod.cash);

class Payment {
  const Payment(this.method, this.amount, [this.ref]);
  final PayMethod method;
  final Minor amount;
  final String? ref;
}

class PayResult {
  const PayResult({required this.ok, this.error, required this.paid, required this.change, required this.remaining});
  final bool ok;
  final String? error;
  final Minor paid;
  final Minor change;
  final Minor remaining;
}

PayResult settle(Minor total, List<Payment> pays) {
  if (pays.any((Payment p) => p.amount <= 0)) {
    return PayResult(ok: false, error: 'مبلغ دفع غير صالح', paid: 0, change: 0, remaining: total);
  }
  int nonCash = 0, cash = 0;
  for (final Payment p in pays) {
    if (p.method == PayMethod.cash) {
      cash += p.amount;
    } else {
      nonCash += p.amount;
    }
  }
  if (nonCash > total) {
    return PayResult(ok: false, error: 'الدفع غير النقدي أكبر من الإجمالي', paid: nonCash + cash, change: 0, remaining: 0);
  }
  final int paid = nonCash + cash;
  final int remaining = total - paid > 0 ? total - paid : 0;
  final int change = paid - total > 0 ? paid - total : 0;
  if (change > cash) {
    return PayResult(ok: false, error: 'الباقي أكبر من النقدي المدفوع', paid: paid, change: change, remaining: remaining);
  }
  return PayResult(ok: remaining == 0, error: remaining != 0 ? 'المبلغ ناقص' : null, paid: paid, change: change, remaining: remaining);
}

Minor creditOf(List<Payment> pays) =>
    pays.where((Payment p) => p.method == PayMethod.credit).fold<int>(0, (int s, Payment p) => s + p.amount);

List<Payment> withCustomer(List<Payment> pays, String? customerId) => <Payment>[
      for (final Payment p in pays)
        p.method == PayMethod.credit ? Payment(p.method, p.amount, (customerId == null || customerId.isEmpty) ? null : customerId) : p
    ];

class CreditCust {
  const CreditCust({required this.id, required this.balance, required this.limit});
  final String id;
  final Minor balance;
  final Minor limit;
}

class CreditCheck {
  const CreditCheck({required this.ok, this.error, this.after});
  final bool ok;
  final String? error;
  final Minor? after;
}

CreditCheck checkCredit(List<Payment> pays, CreditCust? cust, {bool isReturn = false, bool canOverride = false}) {
  final int c = creditOf(pays);
  if (c <= 0) return const CreditCheck(ok: true);
  if (cust == null) return const CreditCheck(ok: false, error: 'اختار العميل الأول للبيع الآجل');
  if (isReturn) return CreditCheck(ok: true, after: cust.balance - c);
  final int after = cust.balance + c;
  if (cust.limit > 0 && after > cust.limit && !canOverride) {
    return CreditCheck(ok: false, error: 'الدين هيتخطى حد الائتمان بتاع العميل', after: after);
  }
  return CreditCheck(ok: true, after: after);
}
