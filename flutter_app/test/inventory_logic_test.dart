import 'package:flutter_test/flutter_test.dart';
import 'package:sahla/core/logic/inventory.dart';
import 'package:sahla/core/logic/stocktake_logic.dart';

void main() {
  test('FEFO: الأقرب انتهاءً أولاً + تخطي المنتهي', () {
    const b = <Batch>[
      Batch(id: 'old', productId: 'p', warehouseId: 'w', qty: 5, expiry: '2026-01-01'),
      Batch(id: 'a', productId: 'p', warehouseId: 'w', qty: 5, expiry: '2026-06-01'),
      Batch(id: 'b', productId: 'p', warehouseId: 'w', qty: 5, expiry: '2026-03-01'),
      Batch(id: 'n', productId: 'p', warehouseId: 'w', qty: 5),
    ];
    final r = allocateFEFO(b, 'p', 'w', 8, '2026-02-01');
    expect(r.ok, true);
    expect(r.allocs.map((Alloc a) => '${a.batchId}:${a.qty}').toList(), <String>['b:5.0', 'a:3.0']);
    expect(r.expiredSkipped, 1);
    final r2 = allocateFEFO(b, 'p', 'w', 99, '2026-02-01');
    expect(r2.ok, false);
    expect(r2.short, 99 - 15);
  });
  test('expiringSoon', () {
    const b = <Batch>[Batch(id: 'x', productId: 'p', warehouseId: 'w', qty: 1, expiry: '2026-02-10'), Batch(id: 'y', productId: 'p', warehouseId: 'w', qty: 1, expiry: '2026-09-01')];
    expect(expiringSoon(b, '2026-02-01', 30).map((Batch e) => e.id).toList(), <String>['x']);
  });
  test('stock: مجموع الحركات', () {
    expect(stockOf(const <Move>[Move('p', 'w', 10), Move('p', 'w', -3), Move('p', 'x', 5)], 'p', 'w'), 7);
  });
  test('الجرد: تجميع ومسح', () {
    var l = addCount(const <CountLine>[], 'p', 2, CountMode.count);
    l = addCount(l, 'p', 3, CountMode.count);
    expect(l.single.qty, 5);
    l = addCount(l, 'p', -5, CountMode.count);
    expect(l, isEmpty);
    l = setCountQty(l, 'p', CountMode.damage, 4);
    expect(l.single.qty, 4);
    expect(setCountQty(l, 'p', CountMode.damage, 0), isEmpty);
  });
  test('الفروقات: جرد كامل وجزئي', () {
    final lines = <CountLine>[const CountLine('a', 8, CountMode.count), const CountLine('b', 1, CountMode.damage)];
    final sys = <String, double>{'a': 10, 'b': 1, 'c': 4};
    final full = computeVariance(sys, lines, true);
    expect(full.length, 3);
    expect(full.firstWhere((Variance v) => v.productId == 'a').status, VarStatus.short);
    expect(full.firstWhere((Variance v) => v.productId == 'b').status, VarStatus.ok);
    expect(full.firstWhere((Variance v) => v.productId == 'c').diff, -4);
    expect(computeVariance(sys, lines, false).length, 2);
  });
  test('حركات الجرد', () {
    var n = 0;
    final v = computeVariance(<String, double>{'a': 10}, const <CountLine>[CountLine('a', 6, CountMode.count), CountLine('a', 2, CountMode.damage), CountLine('a', 1, CountMode.destroy)], true);
    final m = buildStocktakeMoves(v, 'br', 'dm', () => 'u${n++}');
    // physical 9, diff -1 → count move, then damage out/in, destroy out
    expect(m.map((StocktakeMove e) => '${e.kind}:${e.warehouseId}:${e.qty}').toList(), <String>['count:br:-1.0', 'damage:br:-2.0', 'damage:dm:2.0', 'destroy:br:-1.0']);
  });
}
