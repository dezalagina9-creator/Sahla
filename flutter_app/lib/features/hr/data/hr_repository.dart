// بيانات الموارد البشرية + حفظ الاستيراد (نفس جداول الويب بدون تغيير على السيرفر).
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import 'package:sahla/core/logic/import_engine.dart';
import 'package:sahla/core/logic/money.dart';
import 'package:sahla/core/network/supabase_service.dart';
import 'package:sahla/features/auth/domain/session_context.dart';
import 'package:sahla/features/auth/presentation/auth_controller.dart';

const Uuid _uuid = Uuid();
Map<String, dynamic> _m(dynamic e) => Map<String, dynamic>.from(e as Map);
List<Map<String, dynamic>> _l(dynamic d) => ((d as List<dynamic>?) ?? const <dynamic>[]).map(_m).toList();
String _s0(Object? v) => v == null ? '' : '$v';

String hrErr(Object e) {
  final String s = '$e'.replaceFirst('Exception: ', '');
  if (s.contains('emp_pin_uq')) return 'رقم البصمة مستخدم لموظف تاني';
  if (s.contains('attdev_serial_uq')) return 'الرقم التسلسلي مسجّل لجهاز تاني';
  final RegExpMatch? m = RegExp(r'message: ([^,)]*)').firstMatch(s);
  return (m?.group(1) ?? s).trim();
}

class ImportOutcome {
  const ImportOutcome(this.inserted, {this.error, this.note});
  final int inserted;
  final String? error, note;
}

class HrRepository {
  HrRepository(this.ctx);
  final SessionContext ctx;
  SupabaseClient get _c => SupabaseService.client;
  String get tenantId => ctx.profile.tenantId!;

  // ------------------------------------------------ موظفين
  Future<List<Map<String, dynamic>>> employees() async {
    var q = _c.from('employees').select('*').eq('tenant_id', tenantId);
    final List<String> b = ctx.profile.branchIds;
    final String role = ctx.profile.role.wire;
    if (role != 'cfo' && role != 'super_admin' && b.isNotEmpty) q = q.inFilter('branch_id', b);
    return _l(await q.order('name'));
  }

  Future<void> addEmployee(Map<String, dynamic> row) async {
    await _c.from('employees').insert(<String, dynamic>{...row, 'tenant_id': tenantId});
  }

  Future<void> setEmployeeActive(String id, bool v) async {
    await _c.from('employees').update(<String, dynamic>{'is_active': v}).eq('id', id);
  }

  // ------------------------------------------------ أجهزة البصمة
  Future<List<Map<String, dynamic>>> devices() async => _l(await _c.from('att_devices').select('*').order('created_at'));
  Future<List<Map<String, dynamic>>> pendingDevices() async => _l(await _c.from('att_pending_devices').select('*'));
  Future<void> saveDevice(String? id, Map<String, dynamic> row, {String? pendingSerial}) async {
    if (id != null) {
      await _c.from('att_devices').update(row).eq('id', id);
    } else {
      await _c.from('att_devices').insert(<String, dynamic>{'tenant_id': tenantId, ...row});
    }
    if (pendingSerial != null) await _c.from('att_pending_devices').delete().eq('serial_no', pendingSerial);
  }

  Future<void> setDeviceActive(String id, bool v) async {
    await _c.from('att_devices').update(<String, dynamic>{'is_active': v}).eq('id', id);
  }

  Future<void> deleteDevice(String id) async {
    await _c.from('att_devices').delete().eq('id', id);
  }

  // ------------------------------------------------ حضور
  Future<List<Map<String, dynamic>>> logs(String from, String toExclusive, {String? employeeId, String? branchId, int limit = 20000}) async {
    var q = _c.from('att_logs').select('employee_id,pin,ts').gte('ts', '$from 00:00:00').lt('ts', '$toExclusive 00:00:00');
    if (employeeId != null) q = q.eq('employee_id', employeeId);
    if (branchId != null) q = q.eq('branch_id', branchId);
    return _l(await q.order('ts').limit(limit));
  }

  Future<void> importPunches(List<Map<String, dynamic>> recs) async {
    for (final List<Map<String, dynamic>> c in chunk<Map<String, dynamic>>(recs, 500)) {
      await _c.from('att_logs').upsert(c, onConflict: 'tenant_id,pin,ts', ignoreDuplicates: true);
    }
  }

  Map<String, dynamic> punchRow(String pin, String ts, String source, {String? branchId, String? employeeId}) =>
      <String, dynamic>{'tenant_id': tenantId, 'branch_id': branchId, 'employee_id': employeeId, 'pin': pin, 'ts': ts, 'source': source, 'created_by': ctx.profile.userId};

  Future<void> addPunch(Map<String, dynamic> row) async {
    await _c.from('att_logs').insert(row);
  }

  // ------------------------------------------------ رواتب
  Future<Map<String, dynamic>> tenantSettings() async => _m((await _c.from('tenants').select('settings').eq('id', tenantId).single())['settings'] ?? <String, dynamic>{});

  Future<List<Map<String, dynamic>>> financialItems(List<String> empIds, String from, String toEx, List<String> types, {String? branchId}) async {
    if (empIds.isEmpty) return <Map<String, dynamic>>[];
    var q = _c.from('hr_financial_items').select('employee_id,item_type,amount').eq('status', 'active').inFilter('employee_id', empIds).gte('effective_date', from).lt('effective_date', toEx).inFilter('item_type', types);
    if (branchId != null) q = q.eq('branch_id', branchId);
    return _l(await q);
  }

  Future<List<Map<String, dynamic>>> openLoans(List<String> empIds, String toEx, {String? branchId}) async {
    if (empIds.isEmpty) return <Map<String, dynamic>>[];
    var q = _c.from('hr_financial_items').select('employee_id,amount,remaining_amount,installments').eq('status', 'active').inFilter('employee_id', empIds).inFilter('item_type', <String>['advance', 'loan']).lt('effective_date', toEx).gt('remaining_amount', 0);
    if (branchId != null) q = q.eq('branch_id', branchId);
    return _l(await q);
  }

  Future<List<Map<String, dynamic>>> approvedLeaves(List<String> empIds, String from, String toEx, {String? branchId}) async {
    if (empIds.isEmpty) return <Map<String, dynamic>>[];
    var q = _c.from('hr_leave_requests').select('employee_id,leave_type,start_date,end_date,days').eq('status', 'approved').inFilter('employee_id', empIds).lt('start_date', toEx).gte('end_date', from);
    if (branchId != null) q = q.eq('branch_id', branchId);
    return _l(await q);
  }

  // ------------------------------------------------ سلف/مكافآت + إجازات (شاشات HrExtras)
  Future<List<Map<String, dynamic>>> branchEmployees(String branch) async => _l(await _c.from('employees').select('id,name').eq('branch_id', branch).eq('is_active', true));
  Future<List<Map<String, dynamic>>> extrasRows(bool benefits, String branch) async =>
      _l(await _c.from(benefits ? 'hr_financial_items' : 'hr_leave_requests').select('*').eq('branch_id', branch).order('created_at', ascending: false).limit(300));
  Future<void> addExtra(bool benefits, Map<String, dynamic> row) async {
    await _c.from(benefits ? 'hr_financial_items' : 'hr_leave_requests').insert(row);
  }

  // ------------------------------------------------ حفظ الاستيراد
  Future<Set<String>> fetchColumn(String table, String col) async {
    final Set<String> out = <String>{};
    for (int from = 0;; from += 1000) {
      final List<Map<String, dynamic>> d = _l(await _c.from(table).select(col).range(from, from + 999));
      for (final Map<String, dynamic> r in d) {
        if (r[col] != null && '${r[col]}'.isNotEmpty) out.add('${r[col]}');
      }
      if (d.length < 1000) break;
    }
    return out;
  }

  Future<Map<String, Set<String>>> existingFor(String schemaId) async {
    switch (schemaId) {
      case 'products':
        return <String, Set<String>>{'barcode': await fetchColumn('product_barcodes', 'barcode'), 'sku': await fetchColumn('products', 'sku')};
      case 'employees':
        return <String, Set<String>>{'fingerprint_pin': await fetchColumn('employees', 'fingerprint_pin'), 'code': await fetchColumn('employees', 'code')};
      case 'customers':
      case 'suppliers':
        return <String, Set<String>>{'phone': await fetchColumn(schemaId, 'phone')};
    }
    return <String, Set<String>>{};
  }

  Future<ImportOutcome> _run(List<Map<String, Object?>> rows, int size, Future<void> Function(List<Map<String, Object?>>) fn) async {
    int done = 0;
    try {
      for (final List<Map<String, Object?>> c in chunk<Map<String, Object?>>(rows, size)) {
        await fn(c);
        done += c.length;
      }
      return ImportOutcome(done);
    } catch (e) {
      return ImportOutcome(done, error: '${hrErr(e)} — اتحفظ $done من ${rows.length} قبل الخطأ');
    }
  }

  Future<String?> _warehouse(String? branchId) async {
    if (branchId == null && ctx.warehouseId != null) return ctx.warehouseId;
    final String? b = branchId ?? (ctx.branches.isEmpty ? null : ctx.branches.first.id);
    if (b == null) return null;
    final List<Map<String, dynamic>> d = _l(await _c.from('warehouses').select('id').eq('branch_id', b).eq('kind', 'branch').limit(1));
    return d.isEmpty ? null : '${d.first['id']}';
  }

  Future<ImportOutcome> save(String schemaId, List<Map<String, Object?>> rows, {String? branchId}) {
    switch (schemaId) {
      case 'products':
        return _saveProducts(rows, branchId);
      case 'employees':
        return _saveEmployees(rows);
      case 'customers':
      case 'suppliers':
        return _saveParties(schemaId, rows);
      case 'opening_balances':
        return _saveOpening(rows);
    }
    return Future<ImportOutcome>.value(const ImportOutcome(0, error: 'نوع استيراد غير معروف'));
  }

  Future<ImportOutcome> _saveProducts(List<Map<String, Object?>> rows, String? branchId) async {
    final String? wh = await _warehouse(branchId);
    if (rows.any((Map<String, Object?> r) => (r['qty'] as num? ?? 0) > 0) && wh == null) return const ImportOutcome(0, error: 'مفيش مخزن فرع متاح لتسجيل الكمية الافتتاحية. ضيف فرع الأول أو شيل عمود الكمية.');
    return _run(rows, 200, (List<Map<String, Object?>> c) async {
      final List<({String id, Map<String, Object?> r})> items = <({String id, Map<String, Object?> r})>[for (final Map<String, Object?> r in c) (id: _uuid.v4(), r: r)];
      await _c.from('products').insert(<Map<String, dynamic>>[
        for (final ({String id, Map<String, Object?> r}) x in items)
          <String, dynamic>{
            'id': x.id,
            'tenant_id': tenantId,
            'sku': _s0(x.r['sku']).isEmpty ? _s0(x.r['barcode']) : _s0(x.r['sku']),
            'name': _s0(x.r['name']),
            'price': toMinor(x.r['price']),
            'cost': x.r['cost'] == null ? null : toMinor(x.r['cost']),
            'tax_rate': x.r['tax'] ?? 14,
            'unit': _s0(x.r['unit']).isEmpty ? 'قطعة' : _s0(x.r['unit']),
          }
      ]);
      await _c.from('product_barcodes').insert(<Map<String, dynamic>>[for (final ({String id, Map<String, Object?> r}) x in items) <String, dynamic>{'tenant_id': tenantId, 'product_id': x.id, 'barcode': _s0(x.r['barcode'])}]);
      final List<Map<String, dynamic>> mv = <Map<String, dynamic>>[
        for (final ({String id, Map<String, Object?> r}) x in items)
          if ((x.r['qty'] as num? ?? 0) > 0) <String, dynamic>{'id': _uuid.v4(), 'tenant_id': tenantId, 'warehouse_id': wh, 'product_id': x.id, 'qty': x.r['qty'], 'kind': 'opening', 'created_by': ctx.profile.userId}
      ];
      if (mv.isNotEmpty) await _c.from('stock_movements').insert(mv);
    });
  }

  Future<ImportOutcome> _saveEmployees(List<Map<String, Object?>> rows) {
    final String? branch = ctx.profile.branchIds.isNotEmpty ? ctx.profile.branchIds.first : (ctx.branches.isEmpty ? null : ctx.branches.first.id);
    return _run(rows, 200, (List<Map<String, Object?>> c) async {
      await _c.from('employees').insert(<Map<String, dynamic>>[
        for (final Map<String, Object?> r in c)
          <String, dynamic>{
            'tenant_id': tenantId,
            'branch_id': branch,
            'name': _s0(r['name']),
            'code': _s0(r['code']).isEmpty ? null : _s0(r['code']),
            'job_title': _s0(r['job_title']).isEmpty ? null : _s0(r['job_title']),
            'phone': _s0(r['phone']).isEmpty ? null : _s0(r['phone']),
            'salary': toMinor(r['salary']),
            'fingerprint_pin': _s0(r['fingerprint_pin']).isEmpty ? null : _s0(r['fingerprint_pin']),
            'hire_date': _s0(r['hire_date']).isEmpty ? null : _s0(r['hire_date']),
          }
      ]);
    });
  }

  Future<ImportOutcome> _saveParties(String table, List<Map<String, Object?>> rows) => _run(rows, 300, (List<Map<String, Object?>> c) async {
        await _c.from(table).insert(<Map<String, dynamic>>[
          for (final Map<String, Object?> r in c)
            <String, dynamic>{
              'tenant_id': tenantId,
              'name': _s0(r['name']),
              'phone': _s0(r['phone']).isEmpty ? null : _s0(r['phone']),
              'address': _s0(r['address']).isEmpty ? null : _s0(r['address']),
              'notes': _s0(r['notes']).isEmpty ? null : _s0(r['notes']),
              'opening_balance': toMinor(r['opening_balance'] ?? 0),
            }
        ]);
      });

  /// أرصدة افتتاحية: بتحدّث عميل/مورد موجود (بالتليفون، وإلا بالاسم).
  Future<ImportOutcome> _saveOpening(List<Map<String, Object?>> rows) async {
    String norm(String s) => s.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
    final Map<String, List<Map<String, dynamic>>> lists = <String, List<Map<String, dynamic>>>{
      'customer': _l(await _c.from('customers').select('id,name,phone').limit(20000)),
      'supplier': _l(await _c.from('suppliers').select('id,name,phone').limit(20000)),
    };
    int ok = 0;
    final List<String> missing = <String>[];
    for (final Map<String, Object?> r in rows) {
      final String kind = _s0(r['kind']);
      final List<Map<String, dynamic>> list = lists[kind] ?? <Map<String, dynamic>>[];
      Map<String, dynamic>? hit;
      if (_s0(r['phone']).isNotEmpty) hit = list.where((Map<String, dynamic> x) => '${x['phone']}' == _s0(r['phone'])).firstOrNull;
      if (hit == null && _s0(r['name']).isNotEmpty) hit = list.where((Map<String, dynamic> x) => norm('${x['name']}') == norm(_s0(r['name']))).firstOrNull;
      if (hit == null) {
        missing.add(_s0(r['name']).isEmpty ? _s0(r['phone']) : _s0(r['name']));
        continue;
      }
      try {
        await _c.from(kind == 'customer' ? 'customers' : 'suppliers').update(<String, dynamic>{'opening_balance': toMinor(r['balance'])}).eq('id', hit['id'] as Object);
        ok++;
      } catch (e) {
        return ImportOutcome(ok, error: hrErr(e));
      }
    }
    return ImportOutcome(ok, note: missing.isEmpty ? null : 'ما لقيناش ${missing.length} (ضيفهم الأول): ${missing.take(8).join('، ')}${missing.length > 8 ? '…' : ''}');
  }
}

final Provider<HrRepository?> hrRepositoryProvider = Provider<HrRepository?>((Ref ref) {
  final SessionContext? c = ref.watch(sessionContextProvider);
  return c == null || c.profile.tenantId == null ? null : HrRepository(c);
});
