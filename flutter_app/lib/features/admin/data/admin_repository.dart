// بيانات الإدارة: فريق العمل، إعدادات المالك، الاشتراكات، لوحة السوبر أدمن، الرسائل، الرقابة (نفس جداول/RPC الويب).
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:sahla/core/network/supabase_service.dart';
import 'package:sahla/features/auth/domain/session_context.dart';
import 'package:sahla/features/auth/presentation/auth_controller.dart';

Map<String, dynamic> _m(dynamic e) => Map<String, dynamic>.from(e as Map);
List<Map<String, dynamic>> _l(dynamic d) => ((d as List<dynamic>?) ?? const <dynamic>[]).map(_m).toList();

String adminErr(Object e) {
  final String s = '$e'.replaceFirst('Exception: ', '');
  final RegExpMatch? m = RegExp(r'message: ([^,)]*)').firstMatch(s);
  final String msg = (m?.group(1) ?? s).trim();
  const Map<String, String> known = <String, String>{
    'branch_limit_reached': 'عدد الفروع وصل للحد المسموح في اشتراكك. حدّث عدد الفروع الأول.',
    'branch_name_exists': 'اسم الفرع مستخدم بالفعل.',
    'reference_required': 'اكتب رقم عملية التحويل',
    'code_taken': 'الكود مستخدم لشركة تانية',
    'forbidden': 'مش مسموح',
  };
  for (final MapEntry<String, String> k in known.entries) {
    if (msg.contains(k.key)) return k.value;
  }
  if (msg.contains('row-level')) return 'الإيميل ده مستخدم لشركة تانية';
  return msg;
}

class AdminRepository {
  AdminRepository(this.ctx);
  final SessionContext ctx;
  SupabaseClient get _c => SupabaseService.client;
  String get tenantId => ctx.profile.tenantId ?? '';

  // ---------------------------------------------------- فريق العمل
  Future<List<Map<String, dynamic>>> users(String tid) async => _l(await _c.from('profiles').select('user_id,full_name,email,username,role,branch_ids,screens,is_active').eq('tenant_id', tid));
  Future<List<Map<String, dynamic>>> invites(String tid) async => _l(await _c.from('invites').select('*').eq('tenant_id', tid).isFilter('claimed_at', null));
  Future<void> addInvite(Map<String, dynamic> row) async {
    await _c.from('invites').upsert(row);
  }

  Future<void> deleteInvite(String email) async {
    await _c.from('invites').delete().eq('email', email);
  }

  Future<void> updateMember(String userId, {bool? active, List<String>? screens, List<String>? branches, required bool isSuper}) async {
    if (isSuper) {
      final Map<String, dynamic> patch = <String, dynamic>{if (active != null) 'is_active': active, if (screens != null) 'screens': screens, if (branches != null) 'branch_ids': branches};
      await _c.from('profiles').update(patch).eq('user_id', userId);
    } else {
      await _c.rpc('nv_team_update', params: <String, dynamic>{'p_user': userId, 'p_branch_ids': branches, 'p_screens': screens, 'p_active': active, 'p_set_screens': screens != null, 'p_set_branches': branches != null});
    }
  }

  // ---------------------------------------------------- إعدادات المالك
  Future<List<Map<String, dynamic>>> priceRows(bool menu) async {
    final List<Map<String, dynamic>> d = _l(await _c.from(menu ? 'menu_items' : 'products').select(menu ? 'id,name,price,category_id' : 'id,name,price,category').order('name').limit(5000));
    return d.map((Map<String, dynamic> r) => <String, dynamic>{...r, 'cat': menu ? r['category_id'] : r['category']}).toList();
  }

  Future<int> priceAdjust(double pct, List<String>? ids, int round, bool menu) async =>
      (await _c.rpc('nv_price_adjust', params: <String, dynamic>{'p_percent': pct, 'p_ids': ids, 'p_round': round, 'p_target': menu ? 'menu' : 'products'}) as num).toInt();
  Future<List<Map<String, dynamic>>> activeEmployees() async => _l(await _c.from('employees').select('id,name,salary').eq('is_active', true).order('name').limit(3000));
  Future<int> salaryAdjust(double pct, List<String>? ids) async => (await _c.rpc('nv_salary_adjust', params: <String, dynamic>{'p_percent': pct, 'p_ids': ids}) as num).toInt();
  Future<int> setDiscount(List<String> ids, int pct) async => (await _c.rpc('nv_set_discount', params: <String, dynamic>{'p_ids': ids, 'p_pct': pct}) as num).toInt();
  Future<List<Map<String, dynamic>>> menuItems() async => _l(await _c.from('menu_items').select('id,name,price,discount_pct').order('name').limit(3000));
  Future<void> setModules(List<String> mods) async => _c.rpc('nv_set_modules', params: <String, dynamic>{'p_modules': mods});
  Future<void> setActivities(List<String> acts, String biz) async => _c.rpc('nv_set_activities', params: <String, dynamic>{'p_activities': acts, 'p_biz': biz});
  Future<List<Map<String, dynamic>>> branches() async => _l(await _c.from('branches').select('id,name,code,is_active,created_at').eq('tenant_id', tenantId).order('name'));
  Future<List<Map<String, dynamic>>> branchWarehouses() async => _l(await _c.from('warehouses').select('id,name,branch_id,kind').eq('tenant_id', tenantId).eq('kind', 'branch'));
  Future<void> createBranch(String name) async => _c.rpc('nv_create_branch', params: <String, dynamic>{'p_name': name});

  // ---------------------------------------------------- الاشتراك
  Future<Map<String, dynamic>?> mySubscription() async {
    final dynamic d = await _c.rpc('nv_my_subscription');
    return d is Map ? _m(d) : null;
  }

  Future<String> contactWhatsapp() async {
    final dynamic d = await _c.rpc('nv_contact');
    return d is Map ? '${d['whatsapp'] ?? ''}'.replaceAll(RegExp(r'\D'), '') : '';
  }

  Future<void> requestPayment(int months, String ref, String? note) async => _c.rpc('nv_request_payment', params: <String, dynamic>{'p_months': months, 'p_reference': ref, 'p_note': note});

  Future<void> deleteAccount() async => _c.rpc('nv_delete_account');

  // ---------------------------------------------------- لوحة السوبر أدمن
  Future<Map<String, String>> platformSettings() async => <String, String>{for (final Map<String, dynamic> r in _l(await _c.from('platform_settings').select('*'))) '${r['key']}': '${r['value'] ?? ''}'};
  Future<void> savePlatformSetting(String key, String value) async {
    await _c.from('platform_settings').upsert(<String, dynamic>{'key': key, 'value': value});
  }

  Future<List<Map<String, dynamic>>> paymentRequests() async => _l(await _c.from('payment_requests').select('*').order('created_at', ascending: false).limit(50));
  Future<void> decidePayment(String id, bool ok) async => _c.rpc('nv_decide_payment', params: <String, dynamic>{'p_req': id, 'p_ok': ok});
  Future<List<Map<String, dynamic>>> tenants() async => _l(await _c.from('tenants').select('*').order('created_at', ascending: false));
  Future<void> updateTenant(String id, Map<String, dynamic> patch) async {
    await _c.from('tenants').update(patch).eq('id', id);
  }

  Future<String> addOwner({required String email, required String name, required String code, required int branches, required String status}) async =>
      '${await _c.rpc('nv_admin_add_owner', params: <String, dynamic>{'p_email': email, 'p_name': name, 'p_code': code, 'p_branches': branches, 'p_status': status, 'p_engines': <String>[]})}';
  Future<void> adminCreateBranch(String tid, String name) async => _c.rpc('nv_admin_create_branch', params: <String, dynamic>{'p_tenant_id': tid, 'p_name': name});
  Future<void> setEngines(String tid, List<String> engines) async => _c.rpc('nv_set_engines', params: <String, dynamic>{'p_tenant': tid, 'p_engines': engines});
  Future<void> resetActivity(String tid, String biz) async => _c.rpc('nv_admin_reset_activity', params: <String, dynamic>{'p_tenant': tid, 'p_activities': <String>[biz], 'p_biz': biz});
  Future<List<Map<String, dynamic>>> supportReports() async => _l(await _c.from('support_reports').select('*').order('created_at', ascending: false).limit(200));
  Future<void> setReportStatus(String id, String status) async {
    await _c.from('support_reports').update(<String, dynamic>{'status': status, 'updated_at': DateTime.now().toUtc().toIso8601String()}).eq('id', id);
  }

  List<Map<String, dynamic>> parseTiers(String? raw) {
    try {
      final dynamic p = jsonDecode(raw == null || raw.isEmpty ? '[]' : raw);
      return p is List ? p.map(_m).toList() : <Map<String, dynamic>>[];
    } catch (_) {
      return <Map<String, dynamic>>[];
    }
  }

  // ---------------------------------------------------- رسائل العملاء
  Future<List<Map<String, dynamic>>> conversations(String status) async => _l(await _c.rpc('customer_list_conversations', params: <String, dynamic>{'p_status': status}));
  Future<Map<String, dynamic>> thread(String id) async {
    final Map<String, dynamic> d = _m(await _c.rpc('customer_get_business_conversation', params: <String, dynamic>{'p_conversation_id': id}));
    await _c.rpc('customer_mark_conversation_read', params: <String, dynamic>{'p_conversation_id': id});
    return d;
  }

  Future<void> reply(String id, String text) async => _c.rpc('customer_reply', params: <String, dynamic>{'p_conversation_id': id, 'p_message': text});
  Future<void> closeConversation(String id) async => _c.rpc('customer_close_conversation', params: <String, dynamic>{'p_conversation_id': id});

  // ---------------------------------------------------- الرقابة
  Future<List<Map<String, dynamic>>> cameras(String branch) async => _l(await _c.from('surveillance_cameras').select('*').eq('branch_id', branch));
  Future<List<Map<String, dynamic>>> events(String branch) async => _l(await _c.from('surveillance_events').select('*').eq('branch_id', branch).order('occurred_at', ascending: false).limit(100));
  Future<void> addCamera(Map<String, dynamic> row) async {
    await _c.from('surveillance_cameras').insert(<String, dynamic>{...row, 'tenant_id': tenantId});
  }

  Future<void> setCameraEnabled(String id, bool on) async {
    await _c.from('surveillance_cameras').update(<String, dynamic>{'is_enabled': on}).eq('id', id);
  }

  Future<void> reviewEvent(String id, String branch, String status) async {
    final String? uid = _c.auth.currentUser?.id;
    if (uid == null) throw Exception('انتهت جلسة الدخول');
    await _c.from('surveillance_events').update(<String, dynamic>{'status': status, 'reviewed_by': uid, 'reviewed_at': DateTime.now().toUtc().toIso8601String()}).eq('id', id).eq('branch_id', branch);
  }
}

final Provider<AdminRepository?> adminRepositoryProvider = Provider<AdminRepository?>((Ref ref) {
  final SessionContext? c = ref.watch(sessionContextProvider);
  return c == null ? null : AdminRepository(c);
});
