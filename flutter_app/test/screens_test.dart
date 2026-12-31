import 'package:flutter_test/flutter_test.dart';

import 'package:sahla/core/logic/permissions.dart';
import 'package:sahla/core/logic/screens.dart';

// القيم المرجعية اتحسبت من src/core/screens.ts نفسه (تطابق كامل مع الويب).
void main() {
  test('عدد الشاشات والصلاحيات الافتراضية', () {
    expect(kAllScreens.length, 55);
    expect(defaultScreens(Role.cfo).length, 53);
    expect(defaultScreens(Role.accountant).length, 19);
    expect(defaultScreens(Role.cashier), <String>['pos', 'invoices', 'rs_orders', 'store_orders', 'svc_bookings', 'svc_clients', 'hardware']);
    expect(defaultScreens(Role.superAdmin), isEmpty);
  });

  test('screens=null = الافتراضي، وغير كده بيتصفّى', () {
    expect(allowedScreens(Role.cashier, null), defaultScreens(Role.cashier));
    expect(allowedScreens(Role.cashier, <String>['pos', 'not_a_screen']), <String>['pos']);
    expect(hasScreen(Role.accountant, null, 'acc_journals'), isTrue);
    expect(hasScreen(Role.cashier, null, 'acc_journals'), isFalse);
  });

  test('moduleEnabled', () {
    expect(moduleEnabled('store_orders', <String>['inventory']), isFalse);
    expect(moduleEnabled('store_driver', <String>['store']), isTrue);
    expect(moduleEnabled('store_orders', null), isTrue);
    expect(moduleEnabled('pos', <String>[]), isTrue);
  });

  test('screensForBusiness', () {
    expect(screensForBusiness(<String>['rs_orders', 'pos'], 'retail'), <String>['pos']);
    expect(screensForBusiness(<String>['rs_orders', 'pos'], 'restaurant', engines: <String>['restaurant']), <String>['rs_orders', 'pos']);
  });
}
