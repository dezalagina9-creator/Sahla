// المخزون: FEFO + الصلاحية + الرصيد من الحركات (مطابق لـ src/core/inventory.ts).

class Batch {
  const Batch({required this.id, required this.productId, required this.warehouseId, required this.qty, this.expiry});
  final String id, productId, warehouseId;
  final double qty;
  final String? expiry; // yyyy-MM-dd
}

class Alloc {
  const Alloc(this.batchId, this.qty);
  final String batchId;
  final double qty;
}

class FefoResult {
  const FefoResult({required this.ok, required this.allocs, required this.short, required this.expiredSkipped});
  final bool ok;
  final List<Alloc> allocs;
  final double short;
  final int expiredSkipped;
}

/// صرف FEFO: اللي ينتهي أولاً يتصرف أولاً، من غير تاريخ في الآخر، والمنتهي يتخطّى.
FefoResult allocateFEFO(List<Batch> batches, String productId, String warehouseId, double qty, [String? today]) {
  final List<Batch> live = batches.where((Batch b) => b.productId == productId && b.warehouseId == warehouseId && b.qty > 0).toList();
  final List<Batch> valid = live.where((Batch b) => today == null || b.expiry == null || b.expiry!.compareTo(today) >= 0).toList();
  final int expiredSkipped = live.length - valid.length;
  valid.sort((Batch a, Batch b) => (a.expiry ?? '9999-99-99').compareTo(b.expiry ?? '9999-99-99'));
  double need = qty;
  final List<Alloc> allocs = <Alloc>[];
  for (final Batch b in valid) {
    if (need <= 0) break;
    final double t = b.qty < need ? b.qty : need;
    allocs.add(Alloc(b.id, t));
    need -= t;
  }
  return FefoResult(ok: need <= 0, allocs: allocs, short: need > 0 ? need : 0, expiredSkipped: expiredSkipped);
}

/// دفعات هتنتهي خلال [days] يوم.
List<Batch> expiringSoon(List<Batch> batches, String today, int days) {
  final DateTime d = DateTime.parse(today).add(Duration(days: days));
  final String l = '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  return batches.where((Batch b) => b.qty > 0 && b.expiry != null && b.expiry!.compareTo(l) <= 0).toList();
}

class Move {
  const Move(this.productId, this.warehouseId, this.qty);
  final String productId, warehouseId;
  final double qty; // موجب = دخول، سالب = خروج
}

double stockOf(List<Move> moves, String productId, String warehouseId) => moves
    .where((Move m) => m.productId == productId && m.warehouseId == warehouseId)
    .fold<double>(0, (double s, Move m) => s + m.qty);
