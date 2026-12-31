import 'package:flutter_test/flutter_test.dart';
import 'package:sahla/core/logic/barcode.dart';
import 'package:sahla/core/logic/cart.dart';
import 'package:sahla/core/logic/escpos.dart';
import 'package:sahla/core/logic/invoice_builder.dart';
import 'package:sahla/core/logic/labels.dart';
import 'package:sahla/core/logic/payments.dart';
import 'package:sahla/core/logic/pos_models.dart';
import 'package:sahla/core/logic/promotions.dart';
import 'package:sahla/core/logic/shift_logic.dart';

Product p([List<ProductUnit> units = const <ProductUnit>[]]) =>
    Product(id: 'p1', name: 'صنف', price: 1000, taxRate: 14, units: units);

void main() {
  group('cart', () {
    test('تجميع نفس الصنف', () {
      var c = addProduct(const Cart(), p());
      c = addProduct(c, p());
      expect(c.lines.length, 1);
      expect(c.lines[0].qty, 2);
    });
    test('إجمالي وضريبة مشمولة', () {
      final c = addProduct(const Cart(), p(), qty: 9);
      final t = totals(c);
      expect(t.total, 9000);
      expect(t.tax, 9000 - jsRoundTest(9000 / 1.14));
    });
    test('خصم أكبر من الفاتورة يتقيّد', () {
      final c = addProduct(const Cart(), p());
      expect(totals(c, 99999).total, 0);
    });
    test('كمية صفر تحذف السطر', () {
      var c = addProduct(const Cart(), p());
      c = setQty(c, 0, 0);
      expect(c.lines, isEmpty);
    });
    test('وحدة كرتونة بمعامل', () {
      final c = addProduct(const Cart(), p(const <ProductUnit>[ProductUnit(name: 'كرتونة', factor: 12)]), unitName: 'كرتونة');
      expect(c.lines[0].unitPrice, 12000);
    });
  });

  group('promos', () {
    test('اشترِ 2 واحصل 1', () {
      var c = addProduct(const Cart(), p(), qty: 3);
      c = applyPromos(c, const <Promo>[Promo(id: 'x', kind: PromoKind.bogo, productId: 'p1', buy: 2, get: 1)]);
      expect(c.lines[0].discount, 1000);
      expect(totals(c).total, 2000);
    });
    test('جملة وأفضل عرض بس', () {
      var c = addProduct(const Cart(), p(), qty: 10);
      c = applyPromos(c, const <Promo>[
        Promo(id: 'w', kind: PromoKind.wholesale, productId: 'p1', minQty: 10, unitPrice: 800),
        Promo(id: 'p', kind: PromoKind.percent, productId: 'p1', rate: 5),
      ]);
      expect(c.lines[0].discount, 2000);
    });
    test('هابي آور', () {
      final c = addProduct(const Cart(), p());
      const promo = <Promo>[Promo(id: 'h', kind: PromoKind.percent, productId: 'p1', rate: 50, hoursFrom: 14, hoursTo: 16)];
      expect(applyPromos(c, promo, DateTime(2026, 1, 1, 10)).lines[0].discount, 0);
      expect(applyPromos(c, promo, DateTime(2026, 1, 1, 15)).lines[0].discount, 500);
    });
    test('الخصم اليدوي مش بيتلمس', () {
      var c = addProduct(const Cart(), p(), qty: 2);
      c = applyPercentDiscount(c, 0, 10);
      final d = c.lines[0].discount;
      c = applyPromos(c, const <Promo>[Promo(id: 'p', kind: PromoKind.percent, productId: 'p1', rate: 50)]);
      expect(c.lines[0].discount, d);
    });
  });

  group('payments', () {
    test('نقدي زيادة = باقي', () {
      final r = settle(8750, const <Payment>[Payment(PayMethod.cash, 10000)]);
      expect(r.ok, true);
      expect(r.change, 1250);
    });
    test('مقسّم', () {
      final r = settle(10000, const <Payment>[Payment(PayMethod.card, 6000), Payment(PayMethod.cash, 4000)]);
      expect(r.ok, true);
      expect(r.change, 0);
    });
    test('كارت أكبر مرفوض', () => expect(settle(1000, const <Payment>[Payment(PayMethod.card, 2000)]).ok, false));
    test('ناقص', () {
      final r = settle(1000, const <Payment>[Payment(PayMethod.cash, 500)]);
      expect(r.ok, false);
      expect(r.remaining, 500);
    });
    test('باقي من كارت+كاش', () {
      final r = settle(1000, const <Payment>[Payment(PayMethod.card, 900), Payment(PayMethod.cash, 500)]);
      expect(r.ok, true);
      expect(r.change, 400);
    });
    test('آجل: لازم عميل وحد ائتمان', () {
      const pays = <Payment>[Payment(PayMethod.credit, 500)];
      expect(checkCredit(pays, null).ok, false);
      expect(checkCredit(pays, const CreditCust(id: 'c', balance: 800, limit: 1000)).ok, false);
      expect(checkCredit(pays, const CreditCust(id: 'c', balance: 800, limit: 1000), canOverride: true).ok, true);
      expect(checkCredit(pays, const CreditCust(id: 'c', balance: 800, limit: 0)).ok, true);
    });
  });

  test('shift: عجز وزيادة وتوازن', () {
    const inv = <ShiftInvoice>[
      ShiftInvoice(total: 5000, payments: <Payment>[Payment(PayMethod.cash, 6000)], change: 1000),
      ShiftInvoice(total: 3000, payments: <Payment>[Payment(PayMethod.card, 3000)], change: 0),
      ShiftInvoice(total: 1000, payments: <Payment>[Payment(PayMethod.cash, 1000)], change: 0, isReturn: true),
    ];
    var r = shiftReport(10000, inv, 0, 0, 14000);
    expect(r.expectedCash, 14000);
    expect(r.status, ShiftStatus.balanced);
    expect(r.sales, 8000);
    expect(r.returns, 1000);
    expect(r.byMethod['cash'], 5000);
    r = shiftReport(10000, inv, 0, 0, 13500);
    expect(r.status, ShiftStatus.short);
    expect(r.variance, -500);
    r = shiftReport(10000, inv, 0, 0, 14100);
    expect(r.status, ShiftStatus.over);
  });

  group('barcode', () {
    test('رقم التدقيق EAN13', () {
      expect(checkDigit('400638133393'), 1); // 4006381333931
      expect(isValidBarcode('4006381333931'), true);
      expect(isValidBarcode('4006381333932'), false);
    });
    test('كود داخلي صالح', () {
      final c = makeInternalEan13(7, 42);
      expect(c.length, 13);
      expect(c.startsWith('2'), true);
      expect(isValidBarcode(c), true);
    });
    test('فلتر التكرار', () {
      var r = acceptScan(const ScanState(), 'ABC', 1000);
      expect(r.ok, true);
      r = acceptScan(r.next, 'ABC', 1500);
      expect(r.ok, false);
      r = acceptScan(r.next, 'ABC', 2500);
      expect(r.ok, true);
    });
    test('قارئ الكيبورد: سريع يقبل وبطيء يرفض', () {
      var s = const WedgeState();
      int t = 0;
      for (final k in '12345678'.split('')) {
        s = wedgeKey(s, k, t += 10).next;
      }
      expect(wedgeKey(s, 'Enter', t + 10).code, '12345678');
      s = const WedgeState();
      t = 0;
      for (final k in '1234'.split('')) {
        s = wedgeKey(s, k, t += 200).next;
      }
      expect(wedgeKey(s, 'Enter', t + 10).code, isNull);
    });
  });

  test('buildSale: بيع ومرتجع', () {
    var n = 0;
    String uuid() => 'u${n++}';
    var c = addProduct(const Cart(), p(), qty: 2);
    final ctx = SaleCtx(id: 's1', branchId: 'b', warehouseId: 'w', shiftId: 'sh', device: 'D1A2', shiftSeq: 3, seq: 17, uuid: uuid, now: 'T');
    final sale = buildSale(c, const <Payment>[Payment(PayMethod.cash, 2000)], ctx);
    expect(sale['invoice_no'], 'D1A2-0003-00017');
    expect(sale['total'], 2000);
    expect(((sale['movements'] as List).first as Map)['qty'], -2);
    final ret = buildSale(c, const <Payment>[Payment(PayMethod.cash, 2000)], ctx, isReturn: true);
    expect(ret['invoice_no'], 'R-D1A2-0003-00017');
    expect(((ret['movements'] as List).first as Map)['qty'], 2);
    expect(() => buildSale(const Cart(), const <Payment>[], ctx), throwsException);
  });

  test('escpos: أوامر أساسية', () {
    final b = (EscPos().init().align('c').feed(1).drawer().cut()).bytes();
    expect(b.sublist(0, 2), <int>[0x1b, 0x40]);
    expect(b.contains(0x70), true);
  });

  test('labels: ZPL وTSPL', () {
    const d = LabelData(name: 'شاي', price: 1250, barcode: '4006381333931');
    expect(zpl(const LabelSpec(50, 30), d, 2), contains('^PQ2'));
    expect(zpl(const LabelSpec(50, 30), d), contains('^BEN'));
    expect(tspl(const LabelSpec(50, 30), d), contains('SIZE 50 mm,30 mm'));
    expect(tspl(const LabelSpec(50, 30), d), contains('12.50 EGP'));
  });
}

int jsRoundTest(double x) => (x + 0.5).floor();
