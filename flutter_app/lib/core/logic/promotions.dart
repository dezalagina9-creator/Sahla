// العروض (مطابق لـ src/core/promotions.ts). أفضل عرض واحد للصنف، والخصم اليدوي مش بيتلمس.
import 'cart.dart';
import 'money.dart';
import 'pos_models.dart';

enum PromoKind { percent, fixed, bogo, wholesale }

class Promo {
  const Promo({
    required this.id,
    required this.kind,
    required this.productId,
    this.rate = 0,
    this.amount = 0,
    this.buy = 0,
    this.get = 0,
    this.minQty = 0,
    this.unitPrice = 0,
    this.from,
    this.to,
    this.hoursFrom,
    this.hoursTo,
  });
  final String id;
  final PromoKind kind;
  final String productId;
  final double rate;
  final Minor amount;
  final int buy;
  final int get;
  final double minQty;
  final Minor unitPrice;
  final String? from; // yyyy-MM-dd
  final String? to;
  final int? hoursFrom;
  final int? hoursTo;

  bool inWindow(DateTime now) {
    if (hoursFrom != null && hoursTo != null) {
      if (!(now.hour >= hoursFrom! && now.hour < hoursTo!)) return false;
    }
    final String d = now.toUtc().toIso8601String().substring(0, 10);
    if (from != null && d.compareTo(from!) < 0) return false;
    if (to != null && d.compareTo(to!) > 0) return false;
    return true;
  }
}

Cart applyPromos(Cart cart, List<Promo> promos, [DateTime? at]) {
  final DateTime now = at ?? DateTime.now();
  return Cart(<CartLine>[
    for (final CartLine l in cart.lines)
      if (l.manualDiscount)
        l
      else
        l.copyWith(discount: _best(l, promos, now))
  ]);
}

int _best(CartLine l, List<Promo> promos, DateTime now) {
  int best = 0;
  final int gross = grossOf(l);
  for (final Promo p in promos) {
    if (p.productId != l.productId || !p.inWindow(now)) continue;
    int d = 0;
    switch (p.kind) {
      case PromoKind.percent:
        d = jsRound(gross * p.rate / 100);
      case PromoKind.fixed:
        final int m = p.amount * l.qty.floor();
        d = gross < m ? gross : m;
      case PromoKind.bogo:
        final int group = p.buy + p.get;
        d = (l.qty / group).floor() * p.get * l.unitPrice;
      case PromoKind.wholesale:
        if (l.qty >= p.minQty && p.unitPrice < l.unitPrice) d = jsRound((l.unitPrice - p.unitPrice) * l.qty);
    }
    if (d > best) best = d;
  }
  return best;
}
