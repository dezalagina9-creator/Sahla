// منطق السلة (مطابق لـ src/core/cart.ts). الأسعار شاملة الضريبة.
import 'money.dart';
import 'pos_models.dart';

/// بيضيف صنف: لو موجود بنفس الوحدة ومن غير خصم يدوي بنجمّع الكمية، غير كده سطر جديد.
Cart addProduct(Cart cart, Product p, {double qty = 1, String? unitName}) {
  double factor = 1;
  for (final ProductUnit u in p.units) {
    if (u.name == unitName) {
      factor = u.factor;
      break;
    }
  }
  final int i = cart.lines.indexWhere(
      (CartLine l) => l.productId == p.id && (l.unitName ?? '') == (unitName ?? '') && !l.manualDiscount);
  if (i >= 0) {
    final List<CartLine> lines = List<CartLine>.of(cart.lines);
    lines[i] = lines[i].copyWith(qty: lines[i].qty + qty);
    return Cart(lines);
  }
  return Cart(<CartLine>[
    ...cart.lines,
    CartLine(
      productId: p.id,
      name: p.name,
      qty: qty,
      unitPrice: jsRound(p.price * factor),
      taxRate: p.taxRate,
      unitName: unitName,
      factor: factor,
    ),
  ]);
}

Cart setQty(Cart cart, int idx, double qty) {
  if (qty <= 0) {
    return Cart(<CartLine>[for (int i = 0; i < cart.lines.length; i++) if (i != idx) cart.lines[i]]);
  }
  return Cart(<CartLine>[for (int i = 0; i < cart.lines.length; i++) i == idx ? cart.lines[i].copyWith(qty: qty) : cart.lines[i]]);
}

Minor grossOf(CartLine l) => jsRound(l.unitPrice * l.qty);
Minor lineTotal(CartLine l) => grossOf(l) - l.discount;
Minor lineTax(CartLine l) {
  final Minor t = lineTotal(l);
  return t - jsRound(t / (1 + l.taxRate / 100));
}

Totals totals(Cart cart, [Minor invoiceDiscount = 0]) {
  int gross = 0, lineDisc = 0;
  for (final CartLine l in cart.lines) {
    gross += grossOf(l);
    lineDisc += l.discount;
  }
  final int afterLines = gross - lineDisc;
  final int disc = invoiceDiscount < afterLines ? invoiceDiscount : afterLines;
  final int total = afterLines - disc;
  int tax = 0;
  for (final CartLine l in cart.lines) {
    final int lt = lineTotal(l);
    final int share = afterLines != 0 ? jsRound(lt * disc / afterLines) : 0;
    final int net = lt - share;
    tax += net - jsRound(net / (1 + l.taxRate / 100));
  }
  return Totals(subtotal: gross, discount: lineDisc + disc, tax: tax, total: total);
}

Cart applyPercentDiscount(Cart cart, int idx, double rate) => Cart(<CartLine>[
      for (int i = 0; i < cart.lines.length; i++)
        i == idx ? cart.lines[i].copyWith(discount: pct(grossOf(cart.lines[i]), rate), manualDiscount: true) : cart.lines[i]
    ]);
