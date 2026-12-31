// طبقة بيانات الكاشير (مطابق لـ src/ui/Pos.tsx + store.ts): المنتجات والعملاء كاش، الوردية، البيع والمرتجع عبر الـ Outbox.
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import 'package:sahla/core/logic/cart.dart';
import 'package:sahla/core/logic/invoice_builder.dart';
import 'package:sahla/core/logic/money.dart';
import 'package:sahla/core/logic/payments.dart';
import 'package:sahla/core/logic/pos_models.dart';
import 'package:sahla/core/logic/shift_logic.dart';
import 'package:sahla/core/logic/sync.dart';
import 'package:sahla/core/network/supabase_service.dart';
import 'package:sahla/core/storage/app_database.dart';
import 'package:sahla/core/storage/local_store.dart';
import 'package:sahla/features/auth/domain/session_context.dart';
import 'package:sahla/features/pos/domain/receipt_data.dart';

const Uuid _uuid = Uuid();

class LocalCust {
  const LocalCust({required this.id, required this.name, this.phone, this.limit = 0, this.balance = 0});
  final String id, name;
  final String? phone;
  final Minor limit, balance;

  LocalCust withBalance(Minor b) => LocalCust(id: id, name: name, phone: phone, limit: limit, balance: b);
  Map<String, dynamic> toJson() => <String, dynamic>{'id': id, 'name': name, 'phone': phone, 'limit': limit, 'balance': balance};
  factory LocalCust.fromJson(Map<String, dynamic> j) => LocalCust(
        id: '${j['id']}',
        name: '${j['name'] ?? ''}',
        phone: j['phone'] as String?,
        limit: (j['limit'] as num? ?? 0).toInt(),
        balance: (j['balance'] as num? ?? 0).toInt(),
      );
}

class ShiftState {
  const ShiftState({required this.id, required this.seq, required this.opening, required this.branchId});
  final String id, branchId;
  final int seq, opening;
  Map<String, dynamic> toJson() => <String, dynamic>{'id': id, 'seq': seq, 'opening': opening, 'branchId': branchId};
  factory ShiftState.fromJson(Map<String, dynamic> j) => ShiftState(
        id: '${j['id']}',
        seq: (j['seq'] as num).toInt(),
        opening: (j['opening'] as num? ?? 0).toInt(),
        branchId: '${j['branchId'] ?? ''}',
      );
}

class ReturnInvoiceHead {
  const ReturnInvoiceHead({required this.id, required this.invoiceNo, required this.createdAt, required this.total, this.customerId});
  final String id, invoiceNo;
  final DateTime createdAt;
  final Minor total;
  final String? customerId;
}

/// بند من الفاتورة الأصلية قابل للإرجاع (مع المرتجع سابقاً).
class ReturnLine {
  const ReturnLine({
    required this.id,
    required this.productId,
    required this.name,
    required this.qty,
    required this.unitPrice,
    required this.discount,
    required this.tax,
    this.cost,
    required this.returnedQty,
    required this.returnedDiscount,
    required this.returnedTax,
  });
  final String id, productId, name;
  final double qty, returnedQty;
  final Minor unitPrice, discount, tax, returnedDiscount, returnedTax;
  final Minor? cost;
  double get remaining => qty - returnedQty;
}

class ChosenReturn {
  const ChosenReturn(this.line, this.qty, this.discount, this.tax);
  final ReturnLine line;
  final double qty;
  final Minor discount, tax;
}

class SaleResult {
  const SaleResult({required this.sale, required this.receipt, required this.creditAmount});
  final Map<String, dynamic> sale;
  final ReceiptData receipt;
  final Minor creditAmount;
}

class PosRepository {
  PosRepository(this.ctx, this.store, this.db);
  final SessionContext ctx;
  final LocalStore store;
  final AppDatabase db;

  SupabaseClient get _s => SupabaseService.client;
  String get _tenant => ctx.profile.tenantId ?? '';

  // ------------------------------------------------------------ products
  Future<List<Product>> localProducts() async =>
      (await db.allProducts()).map(Product.fromJson).toList()..sort((Product a, Product b) => a.name.compareTo(b.name));

  Future<int> refreshProducts() async {
    final List<dynamic> ps = await _s
        .from('products')
        .select('id,sku,name,price,cost,tax_rate,unit,track_batches,is_active')
        .eq('is_active', true)
        .limit(20000);
    final List<dynamic> bs = await _s.from('product_barcodes').select('product_id,barcode,unit_name,unit_factor').limit(50000);
    final Map<String, List<String>> by = <String, List<String>>{};
    final Map<String, List<ProductUnit>> units = <String, List<ProductUnit>>{};
    for (final dynamic raw in bs) {
      final Map<String, dynamic> b = Map<String, dynamic>.from(raw as Map);
      final String pid = '${b['product_id']}';
      (by[pid] ??= <String>[]).add('${b['barcode']}');
      final num? f = b['unit_factor'] as num?;
      if (b['unit_name'] != null && f != null && f.toDouble() != 1) {
        (units[pid] ??= <ProductUnit>[]).add(ProductUnit(name: '${b['unit_name']}', factor: f.toDouble()));
      }
    }
    final int now = DateTime.now().millisecondsSinceEpoch;
    final List<({String id, String json, int updatedAt})> rows = <({String id, String json, int updatedAt})>[];
    for (final dynamic raw in ps) {
      final Map<String, dynamic> p = Map<String, dynamic>.from(raw as Map);
      final String id = '${p['id']}';
      final Product pr = Product(
        id: id,
        sku: '${p['sku'] ?? ''}',
        name: '${p['name'] ?? ''}',
        price: (p['price'] as num? ?? 0).toInt(),
        cost: (p['cost'] as num?)?.toInt(),
        taxRate: (p['tax_rate'] as num? ?? 0).toDouble(),
        unit: '${p['unit'] ?? ''}',
        barcodes: by[id] ?? <String>['${p['sku'] ?? ''}'],
        units: units[id] ?? const <ProductUnit>[],
        trackBatches: p['track_batches'] == true,
      );
      rows.add((id: id, json: jsonEncode(pr.toJson()), updatedAt: now));
    }
    await db.putProducts(rows);
    return rows.length;
  }

  // ------------------------------------------------------------ customers
  Future<List<LocalCust>> localCustomers() async => (await store.customers()).map(LocalCust.fromJson).toList();
  Future<void> _saveCusts(List<LocalCust> l) => store.saveCustomers(l.map((LocalCust c) => c.toJson()).toList());

  Future<int> refreshCustomers() async {
    final List<dynamic> cs = await _s.from('customers').select('id,name,phone,credit_limit').order('name').limit(5000);
    List<dynamic> bs = <dynamic>[];
    try {
      bs = (await _s.rpc('nv_party_balances', params: <String, dynamic>{'p_kind': 'customer', 'p_q': null, 'p_limit': 100, 'p_offset': 0})) as List<dynamic>;
    } catch (_) {}
    final Map<String, int> bal = <String, int>{
      for (final dynamic b in bs) '${(b as Map)['id']}': (b['balance'] as num? ?? 0).toInt(),
    };
    final Map<String, LocalCust> old = <String, LocalCust>{for (final LocalCust c in await localCustomers()) c.id: c};
    final List<LocalCust> list = <LocalCust>[
      for (final dynamic raw in cs)
        () {
          final Map<String, dynamic> c = Map<String, dynamic>.from(raw as Map);
          final String id = '${c['id']}';
          return LocalCust(
            id: id,
            name: '${c['name'] ?? ''}',
            phone: c['phone'] as String?,
            limit: (c['credit_limit'] as num? ?? 0).toInt(),
            balance: bal[id] ?? old[id]?.balance ?? 0,
          );
        }()
    ];
    for (final OutboxItem it in await db.outboxItems()) {
      if (it.table != 'customer') continue;
      final String id = '${it.payload['id']}';
      if (!list.any((LocalCust l) => l.id == id)) {
        list.add(LocalCust(id: id, name: '${it.payload['name'] ?? ''}', phone: it.payload['phone'] as String?));
      }
    }
    await _saveCusts(list);
    return list.length;
  }

  Future<List<LocalCust>> addCustomer(String name, String phone) async {
    final String id = _uuid.v4();
    final Map<String, dynamic> c = <String, dynamic>{
      'id': id,
      'tenant_id': ctx.profile.tenantId,
      'name': name.trim(),
      'phone': phone.trim().isEmpty ? null : phone.trim(),
    };
    await store.addOutbox(id: 'cust-$id', table: 'customer', op: OutboxOp.upsert, payload: c);
    final List<LocalCust> l = <LocalCust>[...await localCustomers(), LocalCust(id: id, name: c['name'] as String, phone: c['phone'] as String?)];
    await _saveCusts(l);
    return l;
  }

  Future<void> applyCredit(String customerId, Minor delta) async {
    final List<LocalCust> l = <LocalCust>[
      for (final LocalCust c in await localCustomers()) c.id == customerId ? c.withBalance(c.balance + delta) : c
    ];
    await _saveCusts(l);
  }

  // ------------------------------------------------------------ warehouse + shift
  Future<String?> branchWarehouse(String branchId) async {
    final List<dynamic> r = await _s
        .from('warehouses')
        .select('id')
        .eq('tenant_id', _tenant)
        .eq('branch_id', branchId)
        .eq('kind', 'branch')
        .order('name')
        .limit(1);
    return r.isEmpty ? null : '${(r.first as Map)['id']}';
  }

  Future<ShiftState?> currentShift() async {
    final Map<String, dynamic>? m = await store.getShift();
    return m == null ? null : ShiftState.fromJson(m);
  }

  Future<ShiftState> openShift(String branchId, Minor opening) async {
    final String id = _uuid.v4();
    final int seq = await store.shiftCount() + 1;
    final ShiftState sh = ShiftState(id: id, seq: seq, opening: opening, branchId: branchId);
    await store.setShift(sh.toJson());
    await store.addOutbox(
      id: 'so-$id',
      table: 'shift_open',
      op: OutboxOp.upsert,
      payload: <String, dynamic>{
        'id': id,
        'tenant_id': ctx.profile.tenantId,
        'branch_id': branchId,
        'cashier_id': ctx.profile.userId,
        'device_id': await store.deviceId(),
        'opening_cash': opening,
      },
    );
    return sh;
  }

  /// فواتير الوردية المحلية (inv:) لتقرير X/Z.
  Future<List<ShiftInvoice>> shiftInvoices(String shiftId) async {
    final List<MapEntry<String, Map<String, dynamic>>> rows = await store.mapsByPrefix('inv:');
    final List<ShiftInvoice> out = <ShiftInvoice>[];
    for (final MapEntry<String, Map<String, dynamic>> e in rows) {
      final Map<String, dynamic> v = e.value;
      if (v['shift'] != shiftId) continue;
      out.add(ShiftInvoice(
        total: (v['total'] as num).toInt(),
        payments: ((v['payments'] as List<dynamic>?) ?? const <dynamic>[]).map((dynamic p) {
          final Map<String, dynamic> m = Map<String, dynamic>.from(p as Map);
          return Payment(payMethodFrom('${m['method']}'), (m['amount'] as num).toInt(), m['ref'] as String?);
        }).toList(),
        change: (v['change'] as num? ?? 0).toInt(),
        isReturn: v['isReturn'] == true,
      ));
    }
    return out;
  }

  Future<ShiftReport> xReport(ShiftState sh) async => shiftReport(sh.opening, await shiftInvoices(sh.id), 0, 0);

  Future<ShiftReport> closeShift(ShiftState sh, Minor counted) async {
    final ShiftReport rep = shiftReport(sh.opening, await shiftInvoices(sh.id), 0, 0, counted);
    await store.addOutbox(
      id: 'sc-${sh.id}',
      table: 'shift_close',
      op: OutboxOp.upsert,
      payload: <String, dynamic>{
        'id': sh.id,
        'closed_at': DateTime.now().toUtc().toIso8601String(),
        'counted_cash': rep.counted,
        'expected_cash': rep.expectedCash,
        'variance': rep.variance,
      },
    );
    await store.setShift(null);
    return rep;
  }

  // ------------------------------------------------------------ sale
  Future<SaleResult> completeSale({
    required ShiftState shift,
    required String branchId,
    required String? warehouseId,
    required Cart priced,
    required List<Payment> pays,
    required List<Product> products,
    required HwLike hw,
    String? customerId,
    LocalCust? customer,
    bool isReturn = false,
    String? returnInvoiceId,
    List<ChosenReturn> chosen = const <ChosenReturn>[],
  }) async {
    if (warehouseId == null || warehouseId.isEmpty || branchId.isEmpty || shift.branchId != branchId) {
      throw Exception('الوردية أو المخزن لا يطابق الفرع المختار. اقفل الوردية وافتح واحدة للفرع الصحيح.');
    }
    final List<Payment> all2 = withCustomer(pays, customerId);
    final bool canOverride = <String>['cfo', 'branch_manager'].contains(ctx.profile.role.wire);
    final CreditCheck cc = checkCredit(
      all2,
      customer == null ? null : CreditCust(id: customer.id, balance: customer.balance, limit: customer.limit),
      isReturn: isReturn,
      canOverride: canOverride,
    );
    if (!cc.ok) throw Exception(cc.error);
    if (isReturn && (returnInvoiceId == null || returnInvoiceId.isEmpty)) throw Exception('اختار الفاتورة الأصلية قبل إتمام المرتجع.');

    final String id = _uuid.v4();
    final int seq = await store.nextSeq(shift.id);
    final Totals t = totals(priced);
    final Map<String, int> costs = <String, int>{
      for (final Product p in products)
        if (p.cost != null) p.id: p.cost!
    };
    Map<String, dynamic> sale = buildSale(
      priced,
      all2,
      SaleCtx(
        id: id,
        branchId: branchId,
        warehouseId: warehouseId,
        shiftId: shift.id,
        device: await store.deviceId(),
        shiftSeq: shift.seq,
        seq: seq,
        uuid: _uuid.v4,
        costs: costs,
        customerId: isReturn ? null : customerId,
      ),
      isReturn: isReturn,
      refInvoiceId: isReturn ? returnInvoiceId : null,
    );
    if (isReturn && sale['change_given'] != 0) throw Exception('مبلغ رد المرتجع يجب أن يكون مضبوطًا بدون باقي.');
    if (isReturn) {
      int subtotal = 0, discount = 0, tax = 0;
      for (final ChosenReturn c in chosen) {
        subtotal += jsRound(c.line.unitPrice * c.qty);
        discount += c.discount;
        tax += c.tax;
      }
      final int total = subtotal - discount;
      if (t.subtotal != subtotal || t.discount != discount || t.tax != tax || t.total != total) {
        throw Exception('إجماليات المرتجع تغيرت؛ أعد تحديد الأصناف قبل الإتمام.');
      }
      final List<dynamic> items = sale['items'] as List<dynamic>;
      sale = <String, dynamic>{
        ...sale,
        'ref_invoice_id': returnInvoiceId,
        'subtotal': subtotal,
        'discount': discount,
        'tax': tax,
        'total': total,
        'items': <Map<String, dynamic>>[
          for (int i = 0; i < items.length; i++)
            <String, dynamic>{
              ...Map<String, dynamic>.from(items[i] as Map),
              'product_id': chosen[i].line.productId,
              'name': chosen[i].line.name,
              'qty': chosen[i].qty,
              'unit_price': chosen[i].line.unitPrice,
              'discount': chosen[i].discount,
              'tax': chosen[i].tax,
              'cost': chosen[i].line.cost ?? '',
              'ref_invoice_item_id': chosen[i].line.id,
            }
        ],
      };
    }
    await store.addOutbox(id: 'sale-$id', table: 'sale', op: OutboxOp.insert, payload: sale);
    await store.setMap('inv:$id', <String, dynamic>{
      'total': sale['total'],
      'payments': all2.map((Payment p) => <String, dynamic>{'method': p.method.name, 'amount': p.amount, if (p.ref != null) 'ref': p.ref}).toList(),
      'change': sale['change_given'],
      'isReturn': isReturn,
      'shift': shift.id,
    });
    final ReceiptData rc = ReceiptData(
      store: hw.storeName,
      branch: ctx.branches.where((Branch b) => b.id == branchId).map((Branch b) => b.name).firstOrNull ?? '',
      invoiceNo: '${sale['invoice_no']}',
      at: DateFormat('yyyy/MM/dd HH:mm').format(DateTime.now()),
      cashier: ctx.profile.fullName ?? '',
      lines: priced.lines,
      totals: t,
      payments: all2,
      change: (sale['change_given'] as num).toInt(),
      isReturn: isReturn,
      footer: hw.footer,
      currency: ctx.currency,
      shift: shift.id,
    );
    await store.setMap('rcpt:$id', <String, dynamic>{...rc.toJson(), 'tenantId': ctx.profile.tenantId});
    final int cr = creditOf(all2);
    if (cr != 0 && customer != null) await applyCredit(customer.id, isReturn ? -cr : cr);
    return SaleResult(sale: sale, receipt: rc, creditAmount: cr);
  }

  // ------------------------------------------------------------ returns
  Future<List<ReturnInvoiceHead>> returnableInvoices(String branchId) async {
    final List<dynamic> r = await _s
        .from('invoices')
        .select('id,invoice_no,created_at,total,customer_id')
        .eq('tenant_id', _tenant)
        .eq('branch_id', branchId)
        .eq('channel', 'pos')
        .eq('is_return', false)
        .order('created_at', ascending: false)
        .limit(200);
    return r.map((dynamic e) {
      final Map<String, dynamic> m = Map<String, dynamic>.from(e as Map);
      return ReturnInvoiceHead(
        id: '${m['id']}',
        invoiceNo: '${m['invoice_no']}',
        createdAt: DateTime.tryParse('${m['created_at']}')?.toLocal() ?? DateTime.now(),
        total: (m['total'] as num? ?? 0).toInt(),
        customerId: m['customer_id'] as String?,
      );
    }).toList();
  }

  Future<({List<ReturnLine> lines, String? customerId})> loadReturnLines(String invoiceId, String branchId) async {
    final Map<String, dynamic>? head = await _s
        .from('invoices')
        .select('id,customer_id')
        .eq('id', invoiceId)
        .eq('tenant_id', _tenant)
        .eq('branch_id', branchId)
        .maybeSingle();
    if (head == null) throw Exception('الفاتورة الأصلية غير موجودة.');
    final List<dynamic> items = await _s
        .from('invoice_items')
        .select('id,product_id,name,qty,unit_price,discount,tax,cost')
        .eq('tenant_id', _tenant)
        .eq('invoice_id', invoiceId)
        .order('id');
    final List<dynamic> priorHeads =
        await _s.from('invoices').select('id').eq('tenant_id', _tenant).eq('ref_invoice_id', invoiceId).eq('is_return', true);
    final List<String> priorIds = priorHeads.map((dynamic x) => '${(x as Map)['id']}').toList();
    final Map<String, List<num>> sums = <String, List<num>>{};
    if (priorIds.isNotEmpty) {
      final List<dynamic> pr = await _s
          .from('invoice_items')
          .select('ref_invoice_item_id,qty,discount,tax')
          .eq('tenant_id', _tenant)
          .inFilter('invoice_id', priorIds);
      for (final dynamic raw in pr) {
        final Map<String, dynamic> x = Map<String, dynamic>.from(raw as Map);
        final String? ref = x['ref_invoice_item_id'] as String?;
        if (ref == null) continue;
        final List<num> o = sums[ref] ??= <num>[0, 0, 0];
        o[0] += (x['qty'] as num? ?? 0);
        o[1] += (x['discount'] as num? ?? 0);
        o[2] += (x['tax'] as num? ?? 0);
      }
    }
    final List<ReturnLine> lines = items.map((dynamic raw) {
      final Map<String, dynamic> x = Map<String, dynamic>.from(raw as Map);
      final List<num> old = sums['${x['id']}'] ?? <num>[0, 0, 0];
      return ReturnLine(
        id: '${x['id']}',
        productId: '${x['product_id'] ?? ''}',
        name: '${x['name'] ?? ''}',
        qty: (x['qty'] as num).toDouble(),
        unitPrice: (x['unit_price'] as num).toInt(),
        discount: (x['discount'] as num? ?? 0).toInt(),
        tax: (x['tax'] as num? ?? 0).toInt(),
        cost: (x['cost'] as num?)?.toInt(),
        returnedQty: old[0].toDouble(),
        returnedDiscount: old[1].toInt(),
        returnedTax: old[2].toInt(),
      );
    }).toList();
    return (lines: lines, customerId: head['customer_id'] as String?);
  }

  /// يحوّل الكميات المختارة لسلة مرتجع (الخصم والضريبة بالتناسب مع الفاتورة الأصلية).
  ({Cart cart, List<ChosenReturn> chosen}) buildReturnCart(List<ReturnLine> lines, Map<String, double> qtys) {
    final List<ChosenReturn> chosen = <ChosenReturn>[];
    final List<double> rates = <double>[];
    for (final ReturnLine x in lines) {
      final double q = qtys[x.id] ?? 0;
      if (q == 0) continue;
      if (q < 0 || q > x.remaining) throw Exception('الكمية المطلوبة أكبر من الكمية المتبقية للصنف ${x.name}');
      final int discount = jsRound(x.discount * (x.returnedQty + q) / x.qty) - x.returnedDiscount;
      final int tax = jsRound(x.tax * (x.returnedQty + q) / x.qty) - x.returnedTax;
      chosen.add(ChosenReturn(x, q, discount, tax));
      final int net = jsRound(x.unitPrice * q) - discount;
      rates.add(tax > 0 && net > tax ? (net / (net - tax) - 1) * 100 : 0);
    }
    if (chosen.isEmpty) throw Exception('حدد كمية واحدة على الأقل للمرتجع.');
    final Cart cart = Cart(<CartLine>[
      for (int i = 0; i < chosen.length; i++)
        CartLine(
          productId: chosen[i].line.productId,
          name: chosen[i].line.name,
          qty: chosen[i].qty,
          unitPrice: chosen[i].line.unitPrice,
          taxRate: rates[i],
          discount: chosen[i].discount,
          manualDiscount: true,
          factor: 1,
        )
    ]);
    final int expectedTax = chosen.fold<int>(0, (int s, ChosenReturn c) => s + c.tax);
    final Totals t = totals(cart);
    if (t.tax != expectedTax) {
      throw Exception('تعذر مطابقة تقريب الضريبة لهذا المرتجع؛ راجع تفاصيل الفاتورة مع المحاسب.');
    }
    return (cart: cart, chosen: chosen);
  }

  // ------------------------------------------------------------ invoice history
  Future<List<ReceiptData>> localReceipts() async {
    final List<MapEntry<String, Map<String, dynamic>>> kv = await store.mapsByPrefix('rcpt:');
    final Set<String> owned = <String>{
      for (final OutboxItem it in await db.outboxItems())
        if (it.table == 'sale' && it.payload['tenant_id'] == _tenant) it.id.replaceFirst('sale-', '')
    };
    final List<ReceiptData> out = <ReceiptData>[];
    for (final MapEntry<String, Map<String, dynamic>> e in kv) {
      final String? tid = e.value['tenantId'] as String?;
      if (tid == _tenant || (tid == null && owned.contains(e.key.substring(5)))) {
        try {
          out.add(ReceiptData.fromJson(e.value));
        } catch (_) {}
      }
    }
    return out.reversed.toList();
  }

  Future<List<ReceiptData>> remoteHeaders(Set<String> skipNos) async {
    final List<dynamic> r = await _s
        .from('invoices')
        .select('id,invoice_no,branch_id,subtotal,discount,tax,total,change_given,is_return,created_at')
        .eq('tenant_id', _tenant)
        .order('created_at', ascending: false)
        .limit(500);
    final List<Map<String, dynamic>> heads =
        r.map((dynamic e) => Map<String, dynamic>.from(e as Map)).where((Map<String, dynamic> h) => !skipNos.contains('${h['invoice_no']}')).toList();
    final Set<String> bids = heads.map((Map<String, dynamic> h) => h['branch_id']).whereType<String>().toSet();
    final Map<String, String> names = <String, String>{};
    if (bids.isNotEmpty) {
      final List<dynamic> bs = await _s.from('branches').select('id,name').inFilter('id', bids.toList());
      for (final dynamic b in bs) {
        names['${(b as Map)['id']}'] = '${b['name']}';
      }
    }
    return heads
        .map((Map<String, dynamic> h) => ReceiptData(
              remoteId: '${h['id']}',
              store: '',
              branch: names['${h['branch_id']}'] ?? '',
              invoiceNo: '${h['invoice_no']}',
              at: DateFormat('yyyy/MM/dd HH:mm').format(DateTime.tryParse('${h['created_at']}')?.toLocal() ?? DateTime.now()),
              cashier: '',
              lines: const <CartLine>[],
              totals: Totals(
                subtotal: (h['subtotal'] as num? ?? 0).toInt(),
                discount: (h['discount'] as num? ?? 0).toInt(),
                tax: (h['tax'] as num? ?? 0).toInt(),
                total: (h['total'] as num? ?? 0).toInt(),
              ),
              payments: const <Payment>[],
              change: (h['change_given'] as num? ?? 0).toInt(),
              isReturn: h['is_return'] == true,
              footer: '',
              currency: ctx.currency,
            ))
        .toList();
  }

  /// تفاصيل فاتورة من الخادم (للطباعة) بالرقم أو المعرّف.
  Future<ReceiptData> loadRemote({String? invoiceNo, String? id}) async {
    var q = _s
        .from('invoices')
        .select('id,invoice_no,branch_id,subtotal,discount,tax,total,change_given,is_return,created_at')
        .eq('tenant_id', _tenant);
    q = id != null ? q.eq('id', id) : q.eq('invoice_no', invoiceNo ?? '');
    final Map<String, dynamic>? h = await q.maybeSingle();
    if (h == null) throw Exception('الفاتورة غير موجودة في سجل هذا النشاط.');
    final List<dynamic> li = await _s.from('invoice_items').select('product_id,name,qty,unit_price,discount,tax').eq('invoice_id', h['id'] as String).order('id');
    final List<dynamic> pa = await _s.from('payments').select('method,amount,ref').eq('invoice_id', h['id'] as String);
    final Map<String, dynamic>? br = await _s.from('branches').select('name').eq('id', h['branch_id'] as String).maybeSingle();
    return ReceiptData(
      remoteId: '${h['id']}',
      store: '',
      branch: '${br?['name'] ?? ''}',
      invoiceNo: '${h['invoice_no']}',
      at: DateFormat('yyyy/MM/dd HH:mm').format(DateTime.tryParse('${h['created_at']}')?.toLocal() ?? DateTime.now()),
      cashier: ctx.profile.fullName ?? '',
      lines: li.map((dynamic e) {
        final Map<String, dynamic> x = Map<String, dynamic>.from(e as Map);
        return CartLine(
          productId: '${x['product_id'] ?? ''}',
          name: '${x['name']}',
          qty: (x['qty'] as num).toDouble(),
          unitPrice: (x['unit_price'] as num).toInt(),
          taxRate: 0,
          discount: (x['discount'] as num? ?? 0).toInt(),
        );
      }).toList(),
      totals: Totals(
        subtotal: (h['subtotal'] as num).toInt(),
        discount: (h['discount'] as num).toInt(),
        tax: (h['tax'] as num).toInt(),
        total: (h['total'] as num).toInt(),
      ),
      payments: pa.map((dynamic e) {
        final Map<String, dynamic> x = Map<String, dynamic>.from(e as Map);
        return Payment(payMethodFrom('${x['method']}'), (x['amount'] as num).toInt(), x['ref'] as String?);
      }).toList(),
      change: (h['change_given'] as num? ?? 0).toInt(),
      isReturn: h['is_return'] == true,
      footer: '',
      currency: ctx.currency,
    );
  }
}

/// اللي محتاجه الكاشير من إعدادات الأجهزة (بدل ربط الـ repository بـ HwSettings كلها).
class HwLike {
  const HwLike({required this.storeName, required this.footer});
  final String storeName, footer;
}
