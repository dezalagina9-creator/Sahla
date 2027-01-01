// الجرد والهالك والإعدام (مطابق لـ src/core/stocktake.ts).
import 'inventory.dart';

enum CountMode { count, damage, destroy }

class CountLine {
  const CountLine(this.productId, this.qty, this.mode);
  final String productId;
  final double qty;
  final CountMode mode;
  CountLine withQty(double q) => CountLine(productId, q, mode);
  Map<String, dynamic> toJson() => <String, dynamic>{'productId': productId, 'qty': qty, 'mode': mode.name};
  factory CountLine.fromJson(Map<String, dynamic> j) => CountLine(
        '${j['productId']}',
        (j['qty'] as num).toDouble(),
        CountMode.values.firstWhere((CountMode m) => m.name == j['mode'], orElse: () => CountMode.count),
      );
}

/// يضيف كمية لصنف في اتجاه؛ نفس الصنف والاتجاه بيتجمّعوا، وصفر/سالب يمسح.
List<CountLine> addCount(List<CountLine> lines, String productId, double qty, CountMode mode) {
  final int i = lines.indexWhere((CountLine l) => l.productId == productId && l.mode == mode);
  final List<CountLine> out = List<CountLine>.of(lines);
  if (i < 0) return qty > 0 ? <CountLine>[...out, CountLine(productId, qty, mode)] : out;
  final double q = out[i].qty + qty;
  if (q <= 0) {
    out.removeAt(i);
  } else {
    out[i] = out[i].withQty(q);
  }
  return out;
}

List<CountLine> setCountQty(List<CountLine> lines, String productId, CountMode mode, double qty) {
  if (qty <= 0) return lines.where((CountLine l) => !(l.productId == productId && l.mode == mode)).toList();
  if (lines.any((CountLine l) => l.productId == productId && l.mode == mode)) {
    return lines.map((CountLine l) => l.productId == productId && l.mode == mode ? l.withQty(qty) : l).toList();
  }
  return <CountLine>[...lines, CountLine(productId, qty, mode)];
}

enum VarStatus { ok, short, over }

class Variance {
  const Variance({
    required this.productId,
    required this.system,
    required this.physical,
    required this.counted,
    required this.damaged,
    required this.destroyed,
    required this.diff,
    required this.status,
  });
  final String productId;
  final double system, physical, counted, damaged, destroyed, diff;
  final VarStatus status;
}

/// الفرق = الموجود فعلاً (سليم + هالك + إعدام) − رصيد السيستم. جرد كامل: الأصناف اللي ما اتعدّتش = صفر.
List<Variance> computeVariance(Map<String, double> system, List<CountLine> lines, bool full) {
  final Set<String> ids = <String>{for (final CountLine l in lines) l.productId};
  if (full) ids.addAll(system.keys);
  double q(String id, CountMode m) => lines.where((CountLine l) => l.productId == id && l.mode == m).fold<double>(0, (double s, CountLine l) => s + l.qty);
  return ids.map((String id) {
    final double counted = q(id, CountMode.count), damaged = q(id, CountMode.damage), destroyed = q(id, CountMode.destroy);
    final double physical = counted + damaged + destroyed;
    final double diff = physical - (system[id] ?? 0);
    return Variance(
      productId: id,
      system: system[id] ?? 0,
      physical: physical,
      counted: counted,
      damaged: damaged,
      destroyed: destroyed,
      diff: diff,
      status: diff == 0 ? VarStatus.ok : (diff < 0 ? VarStatus.short : VarStatus.over),
    );
  }).toList();
}

class StocktakeMove {
  const StocktakeMove({required this.id, required this.productId, required this.warehouseId, required this.qty, required this.kind, required this.reason});
  final String id, productId, warehouseId, kind, reason;
  final double qty;
  Move get move => Move(productId, warehouseId, qty);
  Map<String, dynamic> toJson() => <String, dynamic>{'id': id, 'warehouse_id': warehouseId, 'product_id': productId, 'qty': qty, 'kind': kind, 'reason': reason};
}

/// تسوية الفرق على مخزن الفرع، نقل الهالك لمخزن الهالك، وإعدام (خروج نهائي).
List<StocktakeMove> buildStocktakeMoves(List<Variance> v, String branchWh, String damagedWh, String Function() uuid) {
  final List<StocktakeMove> out = <StocktakeMove>[];
  for (final Variance r in v) {
    if (r.diff != 0) {
      out.add(StocktakeMove(id: uuid(), productId: r.productId, warehouseId: branchWh, qty: r.diff, kind: 'count', reason: r.diff < 0 ? 'عجز جرد' : 'زيادة جرد'));
    }
    if (r.damaged > 0) {
      out.add(StocktakeMove(id: uuid(), productId: r.productId, warehouseId: branchWh, qty: -r.damaged, kind: 'damage', reason: 'هالك: خروج من مخزن الفرع'));
      out.add(StocktakeMove(id: uuid(), productId: r.productId, warehouseId: damagedWh, qty: r.damaged, kind: 'damage', reason: 'هالك: دخول مخزن الهالك'));
    }
    if (r.destroyed > 0) {
      out.add(StocktakeMove(id: uuid(), productId: r.productId, warehouseId: branchWh, qty: -r.destroyed, kind: 'destroy', reason: 'إعدام'));
    }
  }
  return out;
}
