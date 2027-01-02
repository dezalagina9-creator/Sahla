import 'package:flutter_test/flutter_test.dart';
import 'package:sahla/core/logic/store.dart';

void main() {
  const StoreBranchInfo br = StoreBranchInfo(id: 'b1', name: 'فرع', deliveryEnabled: true, pickupEnabled: false, deliveryFee: 1500, minimumOrder: 5000);
  const StoreProduct p = StoreProduct(id: 'p1', name: 'س', price: 2500, availableQty: 4, wholesalePrice: 2000, wholesaleMinQty: 10);

  test('سعر الجملة بالحد الأدنى بس', () {
    expect(unitPriceFor(p, 9, wholesale: true), 2500);
    expect(unitPriceFor(p, 10, wholesale: true), 2000);
    expect(unitPriceFor(p, 10), 2500);
  });

  test('إجمالي السلة', () {
    final List<CartLine> l = cartLines(<StoreProduct>[p], <String, double>{'p1': 3});
    expect(cartTotal(l), 7500);
  });

  test('فحوص الطلب', () {
    List<CartLine> l(double q) => cartLines(<StoreProduct>[p], <String, double>{'p1': q});
    expect(checkoutError(branch: br, lines: l(3), signedIn: true, phone: '01012345678', delivery: true, address: 'شارع التحرير 5'), isNull);
    expect(checkoutError(branch: br, lines: l(3), signedIn: false, phone: '01012345678', delivery: true, address: 'شارع التحرير 5'), isNotNull);
    expect(checkoutError(branch: br, lines: l(3), signedIn: true, phone: '123', delivery: true, address: 'شارع التحرير 5'), isNotNull);
    expect(checkoutError(branch: br, lines: l(3), signedIn: true, phone: '01012345678', delivery: false, address: ''), isNotNull); // استلام مقفول
    expect(checkoutError(branch: br, lines: l(1), signedIn: true, phone: '01012345678', delivery: true, address: 'شارع التحرير 5'), isNotNull); // أقل من الحد الأدنى
    expect(checkoutError(branch: br, lines: l(5), signedIn: true, phone: '01012345678', delivery: true, address: 'شارع التحرير 5'), isNotNull); // أكتر من الرصيد
  });

  test('طرق الدفع', () {
    final Map<String, dynamic> acct = <String, dynamic>{'is_enabled': true, 'branch_id': 'b1', 'instapay_address': 'a@b'};
    expect(availablePayments(<String, dynamic>{'manual_transfer': true}, acct, 'b1'), <String>['cod', 'manual_transfer']);
    expect(availablePayments(<String, dynamic>{'manual_transfer': true}, acct, 'b2'), <String>['cod']);
    expect(availablePayments(<String, dynamic>{'is_prepaid_enabled': true, 'kashier': true}, null, 'b1'), <String>['cod', 'kashier']);
  });

  test('QR المندوب', () {
    expect(validDeliveryToken('0123456789abcdef0123456789ABCDEF'), isTrue);
    expect(validDeliveryToken('xyz'), isFalse);
  });

  test('الضمان', () {
    final SettlementBreakdown b = settlementBreakdown(10000, 250);
    expect(b.fee, 250);
    expect(b.net, 9750);
    expect(settlementBreakdown(999, 250).fee, 24);
    expect(() => settlementBreakdown(0, 0), throwsArgumentError);
    expect(() => settlementBreakdown(100, 3001), throwsArgumentError);
    expect(canTransitionSettlement(SettlementState.held, SettlementState.releaseRequested), isTrue);
    expect(canTransitionSettlement(SettlementState.refunded, SettlementState.held), isFalse);
    expect(isDeliveryReviewReady(1000, 5999), isFalse);
    expect(isDeliveryReviewReady(1000, 6000), isTrue);
  });

  test('ترتيب المتاجر', () {
    expect(rankStore(5, 1, 1) < rankStore(4.5, 50, 50), isTrue);
    expect(() => rankStore(6, 1, 1), throwsArgumentError);
  });
}
