import 'package:flutter_test/flutter_test.dart';
import 'package:sahla/core/logic/subscription.dart';

void main() {
  test('مبلغ الاشتراك', () {
    expect(subscriptionAmount(10000, 3, 2), 60000);
    expect(subscriptionAmount(10000, 0, 99), 240000); // فرع واحد، 24 شهر حد أقصى
  });

  test('التمديد', () {
    const int day = 86400000;
    expect(extendUntil(null, 1000, 1), 1000 + 30 * day);
    expect(extendUntil(1000 + 5 * day, 1000, 2), 1000 + 5 * day + 60 * day);
    expect(extendUntil(500, 1000, 1), 1000 + 30 * day); // منتهي: من النهارده
  });

  test('خطة المديولات', () {
    final PlanOut p = planTotal(modules: 4, months: 3, extraBranches: 2, branchDiscountPct: 50, store: true);
    expect(p.branchFactor, 2.0);
    expect(p.perMonth, 4000);
    expect(p.modulesTotal, 12000);
    expect(p.storeTotal, 1000);
    expect(p.total, 13000);
    final PlanOut q = planTotal(modules: 1, months: 13, extraBranches: 0, branchDiscountPct: 0, store: true);
    expect(q.storeTotal, 1000); // سنتين
    expect(q.total, 500 * 13 + 1000);
  });

  test('تعديل الأسعار', () {
    expect(adjustedPrice(1000, 10, 1), 1100);
    expect(adjustedPrice(1234, 10, 100), 1400);
    expect(adjustedPrice(1, -90, 1), 1);
    expect(validAdjustPct(10, max: 500), isTrue);
    expect(validAdjustPct(0, max: 500), isFalse);
    expect(validAdjustPct(-95, max: 500), isFalse);
    expect(validAdjustPct(400, max: 300), isFalse);
  });
}
