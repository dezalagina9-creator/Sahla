// بناء حمولة البيع لـ RPC cx_post_sale (مطابق لـ src/core/invoice.ts).
import 'cart.dart';
import 'payments.dart';
import 'pos_models.dart';
import 'sync.dart';

class SaleCtx {
  const SaleCtx({
    required this.id,
    required this.branchId,
    required this.warehouseId,
    this.shiftId,
    required this.device,
    required this.shiftSeq,
    required this.seq,
    required this.uuid,
    this.now,
    this.costs,
    this.customerId,
  });
  final String id, branchId, warehouseId, device;
  final String? shiftId, now, customerId;
  final int shiftSeq, seq;
  final String Function() uuid;
  final Map<String, int>? costs;
}

Map<String, dynamic> buildSale(Cart cart, List<Payment> pays, SaleCtx ctx,
    {int invoiceDiscount = 0, bool isReturn = false, String? refInvoiceId}) {
  if (cart.lines.isEmpty) throw Exception('السلة فاضية');
  final Totals t = totals(cart, invoiceDiscount);
  final PayResult r = settle(t.total, pays);
  if (!r.ok) throw Exception(r.error ?? 'الدفع غير مكتمل');
  final int sign = isReturn ? -1 : 1;
  double f(CartLine l) => l.factor ?? 1;
  return <String, dynamic>{
    'id': ctx.id,
    'branch_id': ctx.branchId,
    'shift_id': ctx.shiftId ?? '',
    'invoice_no': '${isReturn ? 'R-' : ''}${invoiceNo(ctx.device, ctx.shiftSeq, ctx.seq)}',
    'is_return': isReturn,
    'ref_invoice_id': refInvoiceId ?? '',
    'customer_id': ctx.customerId,
    'subtotal': t.subtotal,
    'discount': t.discount,
    'tax': t.tax,
    'total': t.total,
    'change_given': r.change,
    'created_at': ctx.now ?? DateTime.now().toUtc().toIso8601String(),
    'items': <Map<String, dynamic>>[
      for (final CartLine l in cart.lines)
        <String, dynamic>{
          'id': ctx.uuid(),
          'product_id': l.productId,
          'name': l.name,
          'qty': l.qty * f(l),
          'unit_price': l.unitPrice,
          'discount': l.discount,
          'tax': lineTax(l),
          'cost': ctx.costs?[l.productId] ?? '',
        }
    ],
    'payments': <Map<String, dynamic>>[
      for (final Payment p in pays) <String, dynamic>{'id': ctx.uuid(), 'method': p.method.name, 'amount': p.amount, 'ref': p.ref ?? ''}
    ],
    'movements': <Map<String, dynamic>>[
      for (final CartLine l in cart.lines)
        <String, dynamic>{
          'id': ctx.uuid(),
          'warehouse_id': ctx.warehouseId,
          'product_id': l.productId,
          'qty': -sign * l.qty * f(l),
          'kind': isReturn ? 'return' : 'sale',
        }
    ],
  };
}
