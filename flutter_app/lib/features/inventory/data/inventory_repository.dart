// بيانات المخازن والجرد والمشتريات (نفس جداول وRPC نسخة الويب، من غير أي تغيير على السيرفر).
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import 'package:sahla/core/logic/money.dart';
import 'package:sahla/core/logic/stocktake_logic.dart';
import 'package:sahla/core/network/supabase_service.dart';
import 'package:sahla/features/auth/presentation/auth_controller.dart';

const Uuid _uuid = Uuid();

Map<String, dynamic> _m(dynamic e) => Map<String, dynamic>.from(e as Map);
List<Map<String, dynamic>> _l(dynamic d) => ((d as List<dynamic>?) ?? const <dynamic>[]).map(_m).toList();
String friendly(Object e) => '$e'.replaceFirst('Exception: ', '').replaceFirst('PostgrestException(message: ', '').split(', code:').first;

const Map<String, String> kWhKinds = <String, String>{
  'main': 'مخزن رئيسي',
  'sales': 'مخزن بيع (اللي بيتعرض في المتجر والكاشير)',
  'raw': 'مخزن خامات (مطاعم / مصانع)',
  'maintenance': 'مخزن صيانة (الأجهزة والمعدات)',
  'maint_supplies': 'مخزن مستلزمات الصيانة',
  'branch': 'مخزن فرع',
  'returns': 'مرتجعات',
  'transit': 'تحت النقل',
  'damaged': 'هالك',
};

class Wh {
  const Wh({required this.id, required this.name, required this.kind, this.branchId});
  final String id, name, kind;
  final String? branchId;
  factory Wh.fromJson(Map<String, dynamic> j) => Wh(id: '${j['id']}', name: '${j['name']}', kind: '${j['kind']}', branchId: j['branch_id'] as String?);
}

class Loc {
  const Loc({required this.id, required this.warehouseId, required this.code});
  final String id, warehouseId, code;
  factory Loc.fromJson(Map<String, dynamic> j) => Loc(id: '${j['id']}', warehouseId: '${j['warehouse_id']}', code: '${j['code']}');
}

class Prod {
  const Prod({required this.id, required this.name, required this.sku, required this.unit, required this.reorder});
  final String id, name, sku, unit;
  final double reorder;
  factory Prod.fromJson(Map<String, dynamic> j) => Prod(
        id: '${j['id']}',
        name: '${j['name'] ?? ''}',
        sku: '${j['sku'] ?? ''}',
        unit: '${j['unit'] ?? ''}',
        reorder: (j['reorder_level'] as num? ?? 0).toDouble(),
      );
}

class LowRow {
  const LowRow({required this.productId, required this.name, required this.qty, required this.reorder});
  final String productId, name;
  final double qty, reorder;
}

class PoLine {
  PoLine({required this.productId, required this.name, this.qty = '1', this.cost = ''});
  final String productId, name;
  String qty, cost;
}

class PurchaseOrder {
  const PurchaseOrder({required this.id, required this.status, required this.payKind, required this.total, required this.createdAt, this.supplierId, required this.warehouseId});
  final String id, status, payKind, warehouseId;
  final int total;
  final DateTime createdAt;
  final String? supplierId;
}

class InventoryRepository {
  InventoryRepository(this.tenantId);
  final String tenantId;
  SupabaseClient get _s => SupabaseService.client;

  // ------------------------------------------------------------ warehouses
  Future<List<Wh>> warehouses() async => _l(await _s.from('warehouses').select('id,name,kind,branch_id').eq('tenant_id', tenantId).order('name')).map(Wh.fromJson).toList();

  Future<void> addWarehouse({required String name, required String kind, String? branchId}) async {
    await _s.from('warehouses').insert(<String, dynamic>{'tenant_id': tenantId, 'name': name.trim(), 'kind': kind, 'branch_id': branchId});
  }

  Future<void> renameWarehouse(String id, String name) => _s.from('warehouses').update(<String, dynamic>{'name': name.trim()}).eq('tenant_id', tenantId).eq('id', id);

  Future<List<Loc>> locations() async =>
      _l(await _s.from('warehouse_locations').select('id,warehouse_id,code').eq('tenant_id', tenantId).order('code').limit(2000)).map(Loc.fromJson).toList();

  Future<void> addLocations(String whId, List<String> codes) =>
      _s.from('warehouse_locations').insert(<Map<String, dynamic>>[for (final String c in codes) <String, dynamic>{'tenant_id': tenantId, 'warehouse_id': whId, 'code': c}]);

  Future<void> deleteLocation(String id) => _s.from('warehouse_locations').delete().eq('tenant_id', tenantId).eq('id', id);

  /// أرصدة مخزن (للعرض والطباعة): { product_id: qty }.
  Future<Map<String, double>> stockMap(String whId, {bool positiveOnly = false}) async {
    var q = _s.from('warehouse_stock').select('product_id,qty').eq('tenant_id', tenantId).eq('warehouse_id', whId);
    if (positiveOnly) q = q.gt('qty', 0);
    return <String, double>{for (final Map<String, dynamic> r in _l(await q.limit(5000))) '${r['product_id']}': (r['qty'] as num).toDouble()};
  }

  Future<Map<String, Prod>> products() async =>
      <String, Prod>{for (final Map<String, dynamic> p in _l(await _s.from('products').select('id,name,unit,sku,reorder_level').eq('tenant_id', tenantId).limit(10000))) '${p['id']}': Prod.fromJson(p)};

  /// أماكن الأصناف في مخزن: { product_id: location code }.
  Future<Map<String, String>> productLocationCodes(String whId) async => <String, String>{
        for (final Map<String, dynamic> r in _l(await _s.from('product_locations').select('product_id,warehouse_locations(code)').eq('tenant_id', tenantId).eq('warehouse_id', whId).limit(5000)))
          '${r['product_id']}': '${(r['warehouse_locations'] as Map?)?['code'] ?? ''}'
      };

  Future<Map<String, String>> productLocationIds(String whId) async => <String, String>{
        for (final Map<String, dynamic> r in _l(await _s.from('product_locations').select('product_id,location_id').eq('tenant_id', tenantId).eq('warehouse_id', whId).limit(5000)))
          '${r['product_id']}': '${r['location_id']}'
      };

  Future<void> placeProduct(String whId, String productId, String locId) => _s.from('product_locations').upsert(
        <String, dynamic>{'tenant_id': tenantId, 'warehouse_id': whId, 'product_id': productId, 'location_id': locId},
        onConflict: 'warehouse_id,product_id',
      );

  /// باركود → صنف (للمسح في الهالك).
  Future<String?> productIdByBarcode(String code) async {
    final Map<String, dynamic>? r = await _s.from('product_barcodes').select('product_id').eq('tenant_id', tenantId).eq('barcode', code).maybeSingle();
    return r?['product_id'] as String?;
  }

  // ------------------------------------------------------------ disposal
  Future<void> moveToDamaged({required String productId, required String sourceWh, required double qty, String? reason, String? barcode}) =>
      _s.rpc('nv_move_to_damaged', params: <String, dynamic>{
        'p_product': productId,
        'p_source_warehouse': sourceWh,
        'p_qty': qty,
        'p_reason': (reason == null || reason.trim().isEmpty) ? 'نقل إلى مخزن الهالك' : reason.trim(),
        'p_barcode': barcode,
      });

  Future<void> destroyDamaged({required String productId, required String damagedWh, required double qty, String? reason, String? barcode}) =>
      _s.rpc('nv_destroy_damaged', params: <String, dynamic>{
        'p_product': productId,
        'p_damaged_warehouse': damagedWh,
        'p_qty': qty,
        'p_reason': (reason == null || reason.trim().isEmpty) ? 'إعدام نهائي للهالك' : reason.trim(),
        'p_barcode': barcode,
      });

  Future<List<Map<String, dynamic>>> disposalAudit() async => _l(await _s
      .from('stock_disposal_events')
      .select('id,event_type,source_warehouse_id,damaged_warehouse_id,quantity,barcode,reason,product_snapshot,created_at')
      .eq('tenant_id', tenantId)
      .order('created_at', ascending: false)
      .limit(500));

  // ------------------------------------------------------------ transfers
  Future<List<Map<String, dynamic>>> transfers() async => _l(await _s.rpc('nv_stock_transfers', params: <String, dynamic>{'p_limit': 50}));

  Future<Map<String, dynamic>> createTransfer({required String from, required String to, required List<Map<String, dynamic>> items, String? notes}) async =>
      _m(await _s.rpc('nv_create_stock_transfer', params: <String, dynamic>{'p_source_branch': from, 'p_destination_branch': to, 'p_items': items, 'p_notes': notes}));

  Future<void> receiveTransfer(String id) => _s.rpc('nv_receive_stock_transfer', params: <String, dynamic>{'p_transfer': id});

  // ------------------------------------------------------------ stocktake
  Future<Map<String, double>> systemStock(String whId) async => <String, double>{
        for (final Map<String, dynamic> r in _l(await _s.rpc('cx_warehouse_stock', params: <String, dynamic>{'p_wh': whId}))) '${r['product_id']}': (r['qty'] as num).toDouble()
      };

  Future<String?> damagedWarehouseOfBranch(String branchId) async {
    final List<Map<String, dynamic>> r = _l(await _s.from('warehouses').select('id').eq('branch_id', branchId).eq('kind', 'damaged').limit(1));
    return r.isEmpty ? null : '${r.first['id']}';
  }

  Future<String?> openCountSession(String whId) async {
    final dynamic d = await _s.rpc('nv_count_open', params: <String, dynamic>{'p_wh': whId, 'p_full': true});
    return d == null ? null : '$d';
  }

  Future<List<CountLine>> sessionCounts(String sid) async => _l(await _s.from('stocktake_counts').select('product_id,mode,qty').eq('session_id', sid))
      .map((Map<String, dynamic> r) => CountLine('${r['product_id']}', (r['qty'] as num).toDouble(), CountMode.values.firstWhere((CountMode m) => m.name == r['mode'], orElse: () => CountMode.count)))
      .toList();

  Future<void> countAdd(String sid, String productId, CountMode mode, double qty) =>
      _s.rpc('nv_count_add', params: <String, dynamic>{'p_session': sid, 'p_product': productId, 'p_mode': mode.name, 'p_qty': qty});

  Future<void> countSet(String sid, String productId, CountMode mode, double qty) =>
      _s.rpc('nv_count_set', params: <String, dynamic>{'p_session': sid, 'p_product': productId, 'p_mode': mode.name, 'p_qty': qty});

  Future<void> countClose(String sid, String status) => _s.rpc('nv_count_close', params: <String, dynamic>{'p_session': sid, 'p_status': status});

  RealtimeChannel watchCounts(String sid, void Function() onChange) => _s
      .channel('stc-$sid')
      .onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'stocktake_counts',
        filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'session_id', value: sid),
        callback: (PostgresChangePayload _) => onChange(),
      )
      .subscribe();

  Future<void> removeChannel(RealtimeChannel c) => _s.removeChannel(c);

  Future<void> postStocktake({required String whId, required bool full, required List<Variance> v, required List<StocktakeMove> moves, required List<String> unknown}) =>
      _s.rpc('cx_post_stocktake', params: <String, dynamic>{
        'p': <String, dynamic>{
          'id': _uuid.v4(),
          'warehouse_id': whId,
          'full_count': full,
          'note': unknown.isEmpty ? '' : 'باركودات غير معروفة: ${unknown.join(',')}',
          'lines': <Map<String, dynamic>>[
            for (final Variance r in v)
              <String, dynamic>{'product_id': r.productId, 'system': r.system, 'counted': r.counted, 'damaged': r.damaged, 'destroyed': r.destroyed, 'diff': r.diff}
          ],
          'movements': moves.map((StocktakeMove m) => m.toJson()).toList(),
        }
      });

  Future<List<Map<String, dynamic>>> stocktakeHistory(String whId) async => _l(await _s
      .from('stocktakes')
      .select('id,created_at,full_count,stocktake_lines(diff)')
      .eq('warehouse_id', whId)
      .order('created_at', ascending: false)
      .limit(15));

  // ------------------------------------------------------------ purchasing
  Future<List<LowRow>> lowStock(String? branchId) async => _l(await _s.rpc('nv_low_stock', params: <String, dynamic>{'p_branch_id': branchId}))
      .map((Map<String, dynamic> r) => LowRow(productId: '${r['product_id']}', name: '${r['name']}', qty: (r['qty'] as num).toDouble(), reorder: (r['reorder_level'] as num).toDouble()))
      .toList();

  Future<List<Map<String, dynamic>>> suppliers() async => _l(await _s.from('suppliers').select('id,name').eq('tenant_id', tenantId).order('name').limit(500));

  Future<List<PurchaseOrder>> purchaseOrders() async => _l(await _s
          .from('purchase_orders')
          .select('id,status,pay_kind,total,created_at,supplier_id,warehouse_id')
          .eq('tenant_id', tenantId)
          .order('created_at', ascending: false)
          .limit(100))
      .map((Map<String, dynamic> r) => PurchaseOrder(
            id: '${r['id']}',
            status: '${r['status']}',
            payKind: '${r['pay_kind']}',
            total: (r['total'] as num).toInt(),
            createdAt: DateTime.tryParse('${r['created_at']}')?.toLocal() ?? DateTime.now(),
            supplierId: r['supplier_id'] as String?,
            warehouseId: '${r['warehouse_id']}',
          ))
      .toList();

  Future<Map<String, int>> productCosts() async => <String, int>{
        for (final Map<String, dynamic> r in _l(await _s.from('products').select('id,cost').eq('tenant_id', tenantId).limit(2000))) '${r['id']}': (r['cost'] as num? ?? 0).toInt()
      };

  Future<List<Map<String, dynamic>>> searchProducts(String q) async {
    final String s = q.trim().replaceAll(RegExp(r'[%_]'), '');
    return _l(await _s.from('products').select('id,name,cost,unit').eq('tenant_id', tenantId).ilike('name', '%$s%').limit(8));
  }

  Future<Map<String, dynamic>> createPurchaseOrder({
    String? supplierId,
    required String warehouseId,
    required String payKind,
    required List<PoLine> lines,
    required bool receive,
    required String requestKey,
  }) async =>
      _m(await _s.rpc('nv_create_purchase_order', params: <String, dynamic>{
        'p_supplier': supplierId,
        'p_warehouse': warehouseId,
        'p_pay_kind': payKind,
        'p_lines': <Map<String, dynamic>>[
          for (final PoLine l in lines) <String, dynamic>{'product_id': l.productId, 'qty': double.parse(l.qty), 'unit_cost': toMinor(l.cost.isEmpty ? 0 : l.cost)}
        ],
        'p_receive': receive,
        'p_request_key': requestKey,
      }));

  Future<void> receivePo(String id) => _s.rpc('nv_receive_po', params: <String, dynamic>{'p_po': id});
  Future<void> cancelPo(String id) => _s.rpc('nv_cancel_purchase_order', params: <String, dynamic>{'p_po': id});

  // ------------------------------------------------------------ purchase returns
  Future<Map<String, dynamic>> purchaseReturns() async => _m(await _s.rpc('nv_manage_purchase_returns'));

  Future<Map<String, dynamic>> returnPurchase({required String poId, required List<Map<String, dynamic>> lines, String? note, required String requestKey}) async =>
      _m(await _s.rpc('nv_return_purchase', params: <String, dynamic>{'p_po': poId, 'p_lines': lines, 'p_note': (note == null || note.trim().isEmpty) ? null : note.trim(), 'p_request_key': requestKey}));

  // ------------------------------------------------------------ parties
  Future<List<Map<String, dynamic>>> parties(String table) async => _l(await _s
      .from(table)
      .select(table == 'customers' ? 'id,name,phone,address,opening_balance,credit_limit' : 'id,name,phone,address,opening_balance')
      .order('name')
      .limit(1000));

  Future<void> addParty(String table, {required String name, String? phone, String? address, int opening = 0, int limit = 0}) =>
      _s.from(table).insert(<String, dynamic>{
        'tenant_id': tenantId,
        'name': name.trim(),
        'phone': (phone == null || phone.trim().isEmpty) ? null : phone.trim(),
        'address': (address == null || address.trim().isEmpty) ? null : address.trim(),
        'opening_balance': opening,
        if (table == 'customers') 'credit_limit': limit,
      });

  Future<void> setCreditLimit(String customerId, int limit) => _s.from('customers').update(<String, dynamic>{'credit_limit': limit}).eq('id', customerId);

  // ------------------------------------------------------------ products
  Future<List<Map<String, dynamic>>> productRows() async =>
      _l(await _s.from('products').select('id,name,sku,price,cost,category,unit,is_public,reorder_level').order('name').limit(500));

  Future<void> updateProduct(String id, Map<String, dynamic> patch) => _s.from('products').update(patch).eq('id', id);

  /// صنف جديد + باركود + رصيد افتتاحي (لو فيه) — نفس تسلسل الويب.
  Future<void> addProduct({
    required String name,
    required String code,
    String? sku,
    required int price,
    int? cost,
    double tax = 14,
    String? category,
    required String unit,
    bool isPublic = true,
    double reorder = 0,
    double openingQty = 0,
    String? warehouseId,
    required String userId,
  }) async {
    final Map<String, dynamic> p = _m(await _s
        .from('products')
        .insert(<String, dynamic>{
          'tenant_id': tenantId,
          'sku': (sku == null || sku.trim().isEmpty) ? code : sku.trim(),
          'name': name.trim(),
          'price': price,
          'cost': cost,
          'tax_rate': tax,
          'category': (category == null || category.trim().isEmpty) ? null : category.trim(),
          'unit': unit,
          'is_public': isPublic,
          'reorder_level': reorder,
        })
        .select()
        .single());
    await _s.from('product_barcodes').insert(<String, dynamic>{'tenant_id': tenantId, 'product_id': p['id'], 'barcode': code});
    if (openingQty > 0 && warehouseId != null) {
      try {
        await _s.from('stock_movements').insert(<String, dynamic>{
          'id': _uuid.v4(),
          'tenant_id': tenantId,
          'warehouse_id': warehouseId,
          'product_id': p['id'],
          'qty': openingQty,
          'kind': 'opening',
          'reason': 'رصيد افتتاحي للفرع',
          'created_by': userId,
        });
      } catch (e) {
        throw Exception('تم إنشاء الصنف لكن تعذّر تسجيل رصيده الافتتاحي: ${friendly(e)}');
      }
    }
  }

  Future<String?> branchWarehouse(String branchId) async {
    final List<Map<String, dynamic>> r = _l(await _s.from('warehouses').select('id').eq('tenant_id', tenantId).eq('branch_id', branchId).eq('kind', 'branch').limit(1));
    return r.isEmpty ? null : '${r.first['id']}';
  }
}

final Provider<InventoryRepository> inventoryRepositoryProvider = Provider<InventoryRepository>((Ref ref) {
  final String tid = ref.watch(sessionContextProvider)?.profile.tenantId ?? '';
  return InventoryRepository(tid);
});
