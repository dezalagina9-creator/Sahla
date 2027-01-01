import 'package:flutter_test/flutter_test.dart';
import 'package:sahla/core/logic/projects.dart';
import 'package:sahla/core/logic/restaurant.dart';

void main() {
  group('restaurant', () {
    test('orderTotals: delivery fee only for delivery', () {
      const List<MenuLine> l = <MenuLine>[MenuLine(itemId: 'a', name: 'A', price: 5000, qty: 2), MenuLine(itemId: 'b', name: 'B', price: 1250, qty: 1)];
      expect(orderTotals(l, OrderKind.delivery, 1500).total, 12750);
      expect(orderTotals(l, OrderKind.dineIn, 1500).total, 11250);
      expect(orderTotals(l, OrderKind.pickup, 1500).deliveryFee, 0);
    });
    test('status flow', () {
      expect(nextStatus(OrderKind.delivery, OrderStatus.ready), OrderStatus.out);
      expect(nextStatus(OrderKind.dineIn, OrderStatus.ready), OrderStatus.delivered);
      expect(nextStatus(OrderKind.dineIn, OrderStatus.delivered), isNull);
      expect(canCancel(OrderStatus.ready), false);
      expect(progressPct(OrderKind.delivery, OrderStatus.out), 75);
      expect(progressPct(OrderKind.pickup, OrderStatus.cancelled), 0);
    });
    test('distance and eta', () {
      final int m = distanceM(const LatLng(30.0444, 31.2357), const LatLng(30.0626, 31.2497));
      expect(m, 2431);
      expect(etaMinutes(m), 6);
      expect(etaMinutes(10), 1);
    });
    test('validLatLng / normPhone', () {
      expect(validLatLng(0, 0), false);
      expect(validLatLng(30, 31), true);
      expect(validLatLng(91, 0), false);
      expect(normPhone('+20 100-123-4567'), '+201001234567');
      expect(normPhone('123'), isNull);
    });
    test('guest code round-trip', () {
      final String c = guestCode('abc-1', 'a' * 16);
      expect(parseGuestCode(c)?.code, 'abc-1');
      expect(parseGuestCode('NVO1|ABC|zz'), isNull);
      expect(guestMinutesLeft(0, 29 * 60000), 1);
      expect(guestMinutesLeft(0, 31 * 60000), 0);
    });
    test('menuUrl', () {
      expect(menuUrl('https://x.app/order#a', 'abc', 'tok'), 'https://x.app/order?c=abc&t=tok');
      expect(parseMenuUrl('?c=abc&t=tok').table, 'tok');
    });
  });
  group('projects', () {
    test('summary', () {
      final ProjectSummary s = projectSummary(100000, <Entry>[const Entry(EntryKind.material, 40000), const Entry(EntryKind.labor, 30000), const Entry(EntryKind.other, 5000), const Entry(EntryKind.income, 90000)]);
      expect(s.cost, 75000);
      expect(s.profit, 15000);
      expect(s.budgetLeft, 25000);
      expect(s.usedPct, 75);
      expect(s.overBudget, false);
      expect(projectSummary(0, <Entry>[const Entry(EntryKind.material, 5)]).overBudget, false);
      expect(entryAmount(2.5, 1001), 2503);
    });
  });
}
