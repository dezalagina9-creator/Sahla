// بيانات محرك الأنشطة: مطاعم، تصنيع، صيانة، خدمات، مشاريع (نفس جداول وRPC نسخة الويب بدون تغيير على السيرفر).
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import 'package:sahla/core/network/supabase_service.dart';
import 'package:sahla/features/auth/presentation/auth_controller.dart';

const Uuid _uuid = Uuid();
Map<String, dynamic> _m(dynamic e) => Map<String, dynamic>.from(e as Map);
List<Map<String, dynamic>> _l(dynamic d) => ((d as List<dynamic>?) ?? const <dynamic>[]).map(_m).toList();

/// رسالة خطأ مفهومة للمستخدم.
String actErr(Object e) {
  final String s = '$e'.replaceFirst('Exception: ', '');
  final RegExpMatch? m = RegExp(r'message: ([^,)]*)').firstMatch(s);
  final String msg = (m?.group(1) ?? s).trim();
  const Map<String, String> known = <String, String>{'bad_transition': 'الحالة دي مش متاحة للطلب', 'not_yours': 'الطلب ده مش بتاعك', 'forbidden': 'مش مسموح'};
  return known[msg] ?? msg;
}

class ActivityRepository {
  ActivityRepository(this.tenantId);
  final String tenantId;
  SupabaseClient get _s => SupabaseService.client;

  Future<List<Map<String, dynamic>>> rpcList(String fn, [Map<String, dynamic>? p]) async => _l(await _s.rpc(fn, params: p));
  Future<Map<String, dynamic>> rpcMap(String fn, [Map<String, dynamic>? p]) async {
    final dynamic d = await _s.rpc(fn, params: p);
    return d is Map ? _m(d) : <String, dynamic>{};
  }

  Future<void> rpc(String fn, [Map<String, dynamic>? p]) async {
    await _s.rpc(fn, params: p);
  }

  // ------------------------------------------------------------ مطاعم
  Future<List<Map<String, dynamic>>> restOrders() async {
    final String since = DateTime.now().toUtc().subtract(const Duration(hours: 18)).toIso8601String();
    return _l(await _s.from('rest_orders').select('*, rest_order_items(*), invoices(invoice_no)').gte('created_at', since).order('created_at', ascending: false).limit(200));
  }

  Future<List<Map<String, dynamic>>> drivers() => rpcList('rs_drivers');
  Future<void> setStatus(String id, String status) => rpc('rs_set_status', <String, dynamic>{'p_order': id, 'p_status': status});
  Future<void> assignDriver(String id, String? driver) => rpc('rs_assign_driver', <String, dynamic>{'p_order': id, 'p_driver': driver});
  Future<void> verifyPayment(String id, bool ok) => rpc('rs_verify_payment', <String, dynamic>{'p_order': id, 'p_ok': ok});
  Future<void> driverPing(double lat, double lng) => rpc('rs_driver_ping', <String, dynamic>{'p_lat': lat, 'p_lng': lng});
  Future<String> issueDeliveryQr(String id) async => '${(await rpcMap('rs_issue_delivery_qr', <String, dynamic>{'p_order': id}))['qr_token']}';
  Future<Map<String, String>> tableLabels() async => <String, String>{for (final Map<String, dynamic> x in _l(await _s.from('dining_tables').select('id,label'))) '${x['id']}': '${x['label']}'};

  Future<List<Map<String, dynamic>>> tables() async => _l(await _s.from('dining_tables').select('*').order('label'));
  Future<void> addTables(List<Map<String, dynamic>> rows) async {
    await _s.from('dining_tables').insert(rows);
  }

  Future<void> deleteTable(String id) async {
    await _s.from('dining_tables').delete().eq('id', id);
  }

  Future<List<Map<String, dynamic>>> menuCategories() async => _l(await _s.from('menu_categories').select('*').order('sort').order('name'));
  Future<List<Map<String, dynamic>>> menuItems() async => _l(await _s.from('menu_items').select('*').order('sort').order('name'));
  Future<void> addCategory(String name, String? nameEn, int sort) async {
    await _s.from('menu_categories').insert(<String, dynamic>{'tenant_id': tenantId, 'name': name, 'name_en': nameEn, 'sort': sort});
  }

  Future<void> deleteCategory(String id) async {
    await _s.from('menu_categories').delete().eq('id', id);
  }

  Future<void> addMenuItem(Map<String, dynamic> row) async {
    await _s.from('menu_items').insert(<String, dynamic>{'tenant_id': tenantId, ...row});
  }

  Future<void> updateMenuItem(String id, Map<String, dynamic> patch) async {
    await _s.from('menu_items').update(patch).eq('id', id);
  }

  Future<void> deleteMenuItem(String id) async {
    await _s.from('menu_items').delete().eq('id', id);
  }

  Future<Map<String, Map<String, dynamic>>> branchMenuRules(String branchId) async => <String, Map<String, dynamic>>{
        for (final Map<String, dynamic> x in _l(await _s.from('restaurant_branch_menu_items').select('menu_item_id,is_available,price').eq('tenant_id', tenantId).eq('branch_id', branchId))) '${x['menu_item_id']}': x
      };

  Future<void> saveBranchMenuRule(String branchId, String itemId, bool available, int? price) async {
    await _s.from('restaurant_branch_menu_items').upsert(<String, dynamic>{
      'tenant_id': tenantId,
      'branch_id': branchId,
      'menu_item_id': itemId,
      'is_available': available,
      'price': price,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    }, onConflict: 'tenant_id,branch_id,menu_item_id');
  }

  Future<List<Map<String, dynamic>>> rawProducts() async => _l(await _s.from('products').select('id,name,sku,unit,cost').eq('tenant_id', tenantId).order('name'));
  Future<List<Map<String, dynamic>>> recipes() async => _l(await _s.from('restaurant_recipe_items').select('id,menu_item_id,product_id,qty,waste_pct').order('created_at'));
  Future<void> saveRecipe(String itemId, String productId, double qty, double waste) async {
    await _s.from('restaurant_recipe_items').upsert(<String, dynamic>{'tenant_id': tenantId, 'menu_item_id': itemId, 'product_id': productId, 'qty': qty, 'waste_pct': waste}, onConflict: 'tenant_id,menu_item_id,product_id');
  }

  Future<void> deleteRecipe(String id) async {
    await _s.from('restaurant_recipe_items').delete().eq('id', id);
  }

  // ------------------------------------------------------------ تصنيع
  Future<List<Map<String, dynamic>>> boms() => rpcList('mfg_list_boms');
  Future<List<Map<String, dynamic>>> mfgOrders() => rpcList('mfg_list_orders', <String, dynamic>{'p_limit': 150});
  Future<List<Map<String, dynamic>>> mfgPaymentAccounts() => rpcList('mfg_list_payment_accounts');
  Future<List<Map<String, dynamic>>> activeProducts() async => _l(await _s.from('products').select('id,name,sku,unit,cost').eq('tenant_id', tenantId).eq('is_active', true).order('name').limit(2000));
  Future<List<Map<String, dynamic>>> allWarehouses() async => _l(await _s.from('warehouses').select('id,name,kind,branch_id').eq('tenant_id', tenantId).order('name'));
  Future<Map<String, dynamic>> saveBom({String? id, required String name, required String finished, required List<Map<String, dynamic>> items, String? notes, bool active = true}) =>
      rpcMap('mfg_save_bom', <String, dynamic>{'p_bom_id': id, 'p_name': name, 'p_finished_product_id': finished, 'p_items': items, 'p_notes': notes, 'p_is_active': active});
  Future<Map<String, dynamic>> createMfgOrder(Map<String, dynamic> p) => rpcMap('mfg_create_order', p);
  Future<void> mfgAction(String action, String id) => rpc(
        action == 'approve' ? 'mfg_approve_order' : action == 'start' ? 'mfg_start_order' : 'mfg_cancel_order',
        action == 'cancel' ? <String, dynamic>{'p_order_id': id, 'p_reason': 'إلغاء من شاشة أوامر الإنتاج'} : <String, dynamic>{'p_order_id': id},
      );
  Future<Map<String, dynamic>> completeMfg(Map<String, dynamic> p) => rpcMap('mfg_complete_order', p);

  // ------------------------------------------------------------ صيانة
  Future<List<Map<String, dynamic>>> assets() => rpcList('mtn_list_assets');
  Future<List<Map<String, dynamic>>> mtnOrders() => rpcList('mtn_list_orders', <String, dynamic>{'p_limit': 150});
  Future<List<Map<String, dynamic>>> mtnWarehouses() => rpcList('mtn_list_warehouses');
  Future<List<Map<String, dynamic>>> technicians() => rpcList('mtn_list_technicians');
  Future<List<Map<String, dynamic>>> mtnPaymentAccounts() => rpcList('mtn_list_payment_accounts');
  Future<void> saveAsset(Map<String, dynamic> p) => rpc('mtn_save_asset', p);
  Future<void> setAssetStatus(String id, String status) => rpc('mtn_set_asset_status', <String, dynamic>{'p_asset_id': id, 'p_status': status});
  Future<Map<String, dynamic>> createMtnOrder(Map<String, dynamic> p) => rpcMap('mtn_create_order', p);
  Future<void> mtnAction(String action, String id) => rpc(
        action == 'approve' ? 'mtn_approve_order' : action == 'start' ? 'mtn_start_order' : 'mtn_cancel_order',
        action == 'cancel' ? <String, dynamic>{'p_order_id': id, 'p_reason': 'إلغاء من شاشة الصيانة'} : <String, dynamic>{'p_order_id': id},
      );
  Future<Map<String, dynamic>> completeMtn(Map<String, dynamic> p) => rpcMap('mtn_complete_order', p);

  // ------------------------------------------------------------ خدمات
  Future<List<Map<String, dynamic>>> svcClients(String q) async {
    final r = _s.from('svc_clients').select('id,name,phone,notes').eq('tenant_id', tenantId);
    final String s = q.trim().replaceAll(RegExp(r'[%_]'), '');
    final PostgrestTransformBuilder<PostgrestList> t = (s.isEmpty ? r : r.ilike('name', '%$s%')).order('name').limit(100);
    return _l(await t);
  }

  Future<void> addSvcClient(String name, String? phone, String? notes) async {
    await _s.from('svc_clients').insert(<String, dynamic>{'tenant_id': tenantId, 'name': name.trim(), 'phone': _n(phone), 'notes': _n(notes)});
  }

  Future<List<Map<String, dynamic>>> svcServices({bool activeOnly = false}) async {
    final PostgrestFilterBuilder<PostgrestList> q = _s.from('svc_services').select('id,name,price,duration_min,is_active').eq('tenant_id', tenantId);
    return _l(await (activeOnly ? q.eq('is_active', true) : q).order('name').limit(300));
  }

  Future<void> addSvcService(String name, int price, int dur) async {
    await _s.from('svc_services').insert(<String, dynamic>{'tenant_id': tenantId, 'name': name.trim(), 'price': price, 'duration_min': dur});
  }

  Future<void> toggleSvcService(String id, bool active) async {
    await _s.from('svc_services').update(<String, dynamic>{'is_active': active}).eq('tenant_id', tenantId).eq('id', id);
  }

  static const String _bkCols = 'id,client_id,title,starts_at,duration_min,price,paid,status,notes,details,pay_status,amount_due,svc_clients(name)';
  Future<List<Map<String, dynamic>>> bookings({required DateTime day, required bool requestedOnly}) async {
    if (requestedOnly) return _l(await _s.from('svc_bookings').select(_bkCols).eq('tenant_id', tenantId).eq('status', 'requested').order('starts_at').limit(200));
    final DateTime a = DateTime(day.year, day.month, day.day), b = a.add(const Duration(days: 1));
    return _l(await _s.from('svc_bookings').select(_bkCols).eq('tenant_id', tenantId).gte('starts_at', a.toUtc().toIso8601String()).lt('starts_at', b.toUtc().toIso8601String()).order('starts_at').limit(200));
  }

  Future<void> createBooking({required String client, required String service, required DateTime at, String? notes, required int paid, String? method, required String key, String? payKey}) => rpc('svc_create_booking', <String, dynamic>{
        'p_client': client,
        'p_service': service,
        'p_starts_at': at.toUtc().toIso8601String(),
        'p_notes': _n(notes),
        'p_initial_paid': paid,
        'p_method': paid > 0 ? method : null,
        'p_request_key': key,
        'p_payment_request_key': paid > 0 ? payKey : null,
      });
  Future<void> setBookingStatus(String id, String status) => rpc('svc_update_booking_status', <String, dynamic>{'p_booking': id, 'p_status': status});
  Future<void> recordBookingPayment(String id, int amount, String method, String key) => rpc('svc_record_booking_payment', <String, dynamic>{'p_booking': id, 'p_amount': amount, 'p_method': method, 'p_request_key': key, 'p_reference': null});
  Future<List<Map<String, dynamic>>> pendingReviews() => rpcList('svc_pending_reviews');
  Future<void> manageReview(String id, String status) => rpc('svc_manage_review', <String, dynamic>{'p_review': id, 'p_status': status, 'p_reply': null});

  // ------------------------------------------------------------ مشاريع
  Future<List<Map<String, dynamic>>> projects() async => _l(await _s.from('projects').select('*').order('created_at', ascending: false));
  Future<void> addProject(String name, String? client, int budget) async {
    await _s.from('projects').insert(<String, dynamic>{'tenant_id': tenantId, 'name': name.trim(), 'client': _n(client), 'budget': budget});
  }

  Future<void> setProjectStatus(String id, String status) async {
    await _s.from('projects').update(<String, dynamic>{'status': status}).eq('id', id);
  }

  Future<List<Map<String, dynamic>>> projectEntries(String projectId) async => _l(await _s.from('project_entries').select('*').eq('project_id', projectId).order('entry_date', ascending: false));
  Future<void> addProjectEntry({required String projectId, required String kind, required String description, required double qty, required int unitPrice, required int amount, required String date}) async {
    await _s.from('project_entries').insert(<String, dynamic>{'tenant_id': tenantId, 'project_id': projectId, 'kind': kind, 'description': description, 'qty': qty, 'unit_price': unitPrice, 'amount': amount, 'entry_date': date});
  }

  Future<void> deleteProjectEntry(String id) async {
    await _s.from('project_entries').delete().eq('id', id);
  }

  static String newKey() => _uuid.v4();
  static String? _n(String? s) => (s == null || s.trim().isEmpty) ? null : s.trim();
}

final Provider<ActivityRepository> activityRepositoryProvider = Provider<ActivityRepository>((Ref ref) => ActivityRepository(ref.watch(sessionContextProvider)?.profile.tenantId ?? ''));
