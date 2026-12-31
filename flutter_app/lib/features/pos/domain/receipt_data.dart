// بيانات الفاتورة وسطورها (مطابق لـ src/ui/receipt.ts).
import 'package:sahla/core/logic/money.dart';
import 'package:sahla/core/logic/payments.dart';
import 'package:sahla/core/logic/pos_models.dart';

const Map<String, String> kMethodAr = <String, String>{
  'cash': 'نقدي',
  'card': 'كارت',
  'wallet': 'محفظة',
  'loyalty': 'نقاط',
  'credit': 'آجل',
};

String invoiceBarcodeValue(String invoiceNo) => 'SAHLA:INV:$invoiceNo';

class ReceiptData {
  const ReceiptData({
    required this.store,
    required this.branch,
    required this.invoiceNo,
    required this.at,
    required this.cashier,
    required this.lines,
    required this.totals,
    required this.payments,
    required this.change,
    required this.isReturn,
    required this.footer,
    required this.currency,
    this.shift = '',
    this.remoteId,
  });
  final String store, branch, invoiceNo, at, cashier, footer, currency, shift;
  final String? remoteId;
  final List<CartLine> lines;
  final Totals totals;
  final List<Payment> payments;
  final Minor change;
  final bool isReturn;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'store': store,
        'branch': branch,
        'invoiceNo': invoiceNo,
        'at': at,
        'cashier': cashier,
        'lines': lines.map((CartLine l) => l.toJson()).toList(),
        'totals': <String, dynamic>{'subtotal': totals.subtotal, 'discount': totals.discount, 'tax': totals.tax, 'total': totals.total},
        'payments': payments.map((Payment p) => <String, dynamic>{'method': p.method.name, 'amount': p.amount, if (p.ref != null) 'ref': p.ref}).toList(),
        'change': change,
        'isReturn': isReturn,
        'footer': footer,
        'currency': currency,
        'shift': shift,
      };

  factory ReceiptData.fromJson(Map<String, dynamic> j) {
    final t = Map<String, dynamic>.from(j['totals'] as Map);
    return ReceiptData(
      store: '${j['store'] ?? ''}',
      branch: '${j['branch'] ?? ''}',
      invoiceNo: '${j['invoiceNo']}',
      at: '${j['at'] ?? ''}',
      cashier: '${j['cashier'] ?? ''}',
      lines: ((j['lines'] as List<dynamic>?) ?? const <dynamic>[]).map((dynamic e) => CartLine.fromJson(Map<String, dynamic>.from(e as Map))).toList(),
      totals: Totals(
        subtotal: (t['subtotal'] as num).toInt(),
        discount: (t['discount'] as num).toInt(),
        tax: (t['tax'] as num).toInt(),
        total: (t['total'] as num).toInt(),
      ),
      payments: ((j['payments'] as List<dynamic>?) ?? const <dynamic>[]).map((dynamic e) {
        final m = Map<String, dynamic>.from(e as Map);
        return Payment(payMethodFrom('${m['method']}'), (m['amount'] as num).toInt(), m['ref'] as String?);
      }).toList(),
      change: (j['change'] as num? ?? 0).toInt(),
      isReturn: j['isReturn'] == true,
      footer: '${j['footer'] ?? ''}',
      currency: '${j['currency'] ?? 'EGP'}',
      shift: '${j['shift'] ?? ''}',
    );
  }
}

class ReceiptRow {
  const ReceiptRow(this.t, {this.b = false, this.c = false, this.big = false});
  final String t;
  final bool b, c, big;
}

const String _dash = '--------------------------------';

List<ReceiptRow> receiptLines(ReceiptData r) {
  String m(int v) => fmt(v, r.currency);
  final List<ReceiptRow> o = <ReceiptRow>[
    ReceiptRow(r.store.isEmpty ? 'سهلة كاشير' : r.store, b: true, c: true, big: true),
    if (r.branch.isNotEmpty) ReceiptRow(r.branch, c: true),
    ReceiptRow('${r.isReturn ? 'مرتجع ' : 'فاتورة '}${r.invoiceNo}', c: true),
    ReceiptRow('${r.at}  |  ${r.cashier}', c: true),
    const ReceiptRow(_dash, c: true),
  ];
  for (final CartLine l in r.lines) {
    o.add(ReceiptRow(l.name));
    final String q = l.qty == l.qty.roundToDouble() ? '${l.qty.round()}' : '${l.qty}';
    o.add(ReceiptRow('$q × ${m(l.unitPrice)} = ${m(jsRound(l.unitPrice * l.qty) - l.discount)}'));
  }
  o.add(const ReceiptRow(_dash, c: true));
  if (r.totals.discount != 0) o.add(ReceiptRow('الخصم: ${m(r.totals.discount)}'));
  o.add(ReceiptRow('الضريبة (مشمولة): ${m(r.totals.tax)}'));
  o.add(ReceiptRow('الإجمالي: ${m(r.totals.total)}', b: true, big: true));
  for (final Payment p in r.payments) {
    o.add(ReceiptRow('${kMethodAr[p.method.name] ?? p.method.name}: ${m(p.amount)}'));
  }
  if (r.change != 0) o.add(ReceiptRow('الباقي: ${m(r.change)}'));
  o.add(const ReceiptRow(_dash, c: true));
  if (r.footer.isNotEmpty) o.add(ReceiptRow(r.footer, c: true));
  return o;
}
