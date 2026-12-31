// تقرير الوردية X/Z (مطابق لـ src/core/shift.ts).
import 'money.dart';
import 'payments.dart';

class ShiftInvoice {
  const ShiftInvoice({required this.total, required this.payments, required this.change, this.isReturn = false});
  final Minor total;
  final List<Payment> payments;
  final Minor change;
  final bool isReturn;
}

enum ShiftStatus { balanced, short, over }

class ShiftReport {
  const ShiftReport({
    required this.sales,
    required this.returns,
    required this.byMethod,
    required this.expectedCash,
    this.counted,
    this.variance,
    this.status,
  });
  final Minor sales;
  final Minor returns;
  final Map<String, Minor> byMethod;
  final Minor expectedCash;
  final Minor? counted;
  final Minor? variance;
  final ShiftStatus? status;
}

ShiftReport shiftReport(Minor openingCash, List<ShiftInvoice> invs, Minor cashIn, Minor cashOut, [Minor? counted]) {
  final Map<String, Minor> by = <String, Minor>{};
  int sales = 0, returns = 0, cashNet = 0;
  for (final ShiftInvoice i in invs) {
    if (i.isReturn) {
      returns += i.total;
      for (final Payment p in i.payments) {
        if (p.method == PayMethod.cash) cashNet -= p.amount;
      }
      continue;
    }
    sales += i.total;
    for (final Payment p in i.payments) {
      by[p.method.name] = (by[p.method.name] ?? 0) + p.amount;
      if (p.method == PayMethod.cash) cashNet += p.amount;
    }
    cashNet -= i.change;
    by['cash'] = (by['cash'] ?? 0) - i.change;
  }
  final int expected = openingCash + cashNet + cashIn - cashOut;
  if (counted == null) {
    return ShiftReport(sales: sales, returns: returns, byMethod: by, expectedCash: expected);
  }
  final int v = counted - expected;
  return ShiftReport(
    sales: sales,
    returns: returns,
    byMethod: by,
    expectedCash: expected,
    counted: counted,
    variance: v,
    status: v == 0 ? ShiftStatus.balanced : (v < 0 ? ShiftStatus.short : ShiftStatus.over),
  );
}
