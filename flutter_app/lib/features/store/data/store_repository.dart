// بيانات المتجر: طلبات، شحن، لوحة أرقام، واجهة العميل (نفس جداول وRPC الويب بدون تغيير على السيرفر).
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import 'package:sahla/core/network/supabase_service.dart';
import 'package:sahla/features/auth/presentation/auth_controller.dart';

const Uuid _uuid = Uuid();
Map<String, dynamic> _m(dynamic e) => Map<String, dynamic>.from(e as Map);
List<Map<String, dynamic>> _l(dynamic d) => ((d as List<dynamic>?) ?? const <dynamic>[]).map(_m).toList();

class StoreRepository {
  StoreRepository(this.tenantId);
  final String tenantId;
  SupabaseClient get _s => SupabaseService.client;

  Future<List<Map<String, dynamic>>> _list(String fn, [Map<String, dynamic>? p]) async => _l(await _s.rpc(fn, params: p));
  Future<Map<String, dynamic>> _map(String fn, [Map<String, dynamic>? p]) async {
    final dynamic d = await _s.rpc(fn, params: p);
    return d is Map ? _m(d) : <String, dynamic>{};
  }

  // ------------------------------------------------ جهة النشاط
  Future<List<Map<String, dynamic>>> orders({bool driver = false}) => _list(driver ? 'store_driver_orders' : 'store_manage_orders');
  Future<List<Map<String, dynamic>>> drivers() => _list('rs_drivers');
  Future<List<Map<String, dynamic>>> returns() => _list('store_manage_returns');
  Future<List<Map<String, dynamic>>> proofs() => _list('store_manage_payment_proofs');
  Future<void> setStatus(String id, String status) async => _s.rpc('store_set_status', params: <String, dynamic>{'p_order': id, 'p_status': status});
  Future<void> assignDriver(String id, String? driver) async => _s.rpc('store_assign_driver', params: <String, dynamic>{'p_order': id, 'p_driver': driver});
  Future<String> issueQr(String id) async => '${(await _map('store_issue_delivery_qr', <String, dynamic>{'p_order': id}))['qr_token']}';
  Future<void> reviewProof(String id, bool approve) async => _s.rpc('store_review_payment_proof', params: <String, dynamic>{'p_proof': id, 'p_decision': approve ? 'approve' : 'reject', 'p_note': null});
  Future<void> reviewReturn(String id, bool approve, List<String> damaged) async =>
      _s.rpc('store_review_return', params: <String, dynamic>{'p_return': id, 'p_decision': approve ? 'approve' : 'reject', 'p_note': null, 'p_damaged_items': approve ? damaged : <String>[]});
  Future<void> confirmRefund(String id, String ref) async => _s.rpc('store_confirm_return_refund', params: <String, dynamic>{'p_return': id, 'p_reference': ref});
  Future<void> refundCancel(String id, String ref) async => _s.rpc('store_refund_cancel_pre_delivery', params: <String, dynamic>{'p_order': id, 'p_reference': ref, 'p_note': null});
  Future<void> resetPayment(String id) async => _s.rpc('store_reset_payment_attempt', params: <String, dynamic>{'p_order': id, 'p_verified_no_charge': true});

  Future<List<Map<String, dynamic>>> shipping() async => _l(await _s.from('shipping_companies').select('id,name,fee,is_active').eq('tenant_id', tenantId).order('name'));
  Future<void> addShipping(String name, int fee) async {
    await _s.from('shipping_companies').insert(<String, dynamic>{'tenant_id': tenantId, 'name': name, 'fee': fee});
  }

  Future<void> setShippingActive(String id, bool v) async {
    await _s.from('shipping_companies').update(<String, dynamic>{'is_active': v}).eq('id', id);
  }

  Future<void> deleteShipping(String id) async {
    await _s.from('shipping_companies').delete().eq('id', id);
  }

  Future<Map<String, dynamic>> analytics(int days) => _map('store_analytics_summary', <String, dynamic>{
        'p_from': DateTime.now().toUtc().subtract(Duration(days: days)).toIso8601String(),
        'p_to': DateTime.now().toUtc().add(const Duration(minutes: 1)).toIso8601String(),
      });

  // إعدادات الدفع
  Future<Map<String, dynamic>> paymentSettings() async => (await _s.from('store_payment_settings').select('*').eq('tenant_id', tenantId).maybeSingle()) ?? <String, dynamic>{};
  Future<void> savePaymentSettings(Map<String, dynamic> row) async {
    await _s.from('store_payment_settings').upsert(<String, dynamic>{...row, 'tenant_id': tenantId}, onConflict: 'tenant_id');
  }

  Future<Map<String, dynamic>> branchAccount(String branchId) async =>
      (await _s.from('store_branch_transfer_accounts').select('instapay_address,mobile_wallet_number,bank_name,bank_account_name,bank_account_number,is_enabled').eq('tenant_id', tenantId).eq('branch_id', branchId).maybeSingle()) ?? <String, dynamic>{};
  Future<void> saveBranchAccount(String branchId, Map<String, dynamic> a) async {
    await _s.from('store_branch_transfer_accounts').upsert(<String, dynamic>{...a, 'tenant_id': tenantId, 'branch_id': branchId}, onConflict: 'tenant_id,branch_id');
  }

  // ------------------------------------------------ جهة العميل (tenantId = المتجر المفتوح)
  String newRequestKey() => _uuid.v4();
  Future<List<Map<String, dynamic>>> branches() => _list('store_public_branches', <String, dynamic>{'p_tenant_id': tenantId});
  Future<List<Map<String, dynamic>>> branchCatalog(String branchId) => _list('store_public_branch_catalog', <String, dynamic>{'p_tenant_id': tenantId, 'p_branch_id': branchId});
  Future<Map<String, dynamic>> paymentMethods() => _map('get_store_public_payment_methods', <String, dynamic>{'p_store_id': tenantId});
  Future<Map<String, dynamic>> transferAccount(String branchId) => _map('get_store_branch_transfer_account', <String, dynamic>{'p_tenant_id': tenantId, 'p_branch_id': branchId});
  Future<String> customerToken(String phone, String? name) async => '${(await _map('store_customer_oauth_auth', <String, dynamic>{'p_tenant_id': tenantId, 'p_phone': phone, 'p_name': name}))['token']}';

  Future<String> placeOrder({required String token, required bool delivery, required String? address, required List<Map<String, dynamic>> items, required String branchId, required String requestKey}) async {
    final Map<String, dynamic> r = await _map('store_place_order_idempotent', <String, dynamic>{
      'p_tenant_id': tenantId,
      'p_customer': token,
      'p_fulfillment': delivery ? 'delivery' : 'pickup',
      'p_address': delivery ? address : null,
      'p_notes': null,
      'p_items': items,
      'p_branch_id': branchId,
      'p_request_key': requestKey,
    });
    return '${r['track']}';
  }

  Future<void> setManualTransfer(String track, String token) async => _s.rpc('store_set_order_manual_transfer', params: <String, dynamic>{'p_track': track, 'p_customer': token});
  Future<Map<String, dynamic>> track(String track) => _map('store_track_order', <String, dynamic>{'p_track': track});
  Future<void> submitProof(String track, String token, String method, String ref) async =>
      _s.rpc('store_submit_payment_proof', params: <String, dynamic>{'p_track': track, 'p_customer': token, 'p_method': method, 'p_reference': ref});
  Future<String> startDeliveryConfirmation(String track, String token, String qr) async =>
      '${(await _map('store_start_delivery_confirmation', <String, dynamic>{'p_track': track, 'p_customer': token, 'p_qr_token': qr}))['session_id']}';
  Future<Map<String, dynamic>> confirmDelivery(String track, String token, String session) =>
      _map('store_confirm_delivery', <String, dynamic>{'p_track': track, 'p_customer': token, 'p_session_id': session});
  Future<void> submitReview(String track, String token, int rating, String body) async =>
      _s.rpc('store_submit_review', params: <String, dynamic>{'p_track': track, 'p_customer': token, 'p_rating': rating, 'p_body': body});
  Future<void> requestReturn(String track, String token, String reason, List<Map<String, dynamic>> items) async =>
      _s.rpc('store_request_return', params: <String, dynamic>{'p_track': track, 'p_customer': token, 'p_reason': reason, 'p_items': items});
  Future<String> wholesaleStatus() async => '${(await _map('store_my_wholesale_status', <String, dynamic>{'p_tenant_id': tenantId}))['status'] ?? 'not_requested'}';
  Future<String> requestWholesale(String company, String? tax) async =>
      '${(await _map('store_request_wholesale', <String, dynamic>{'p_tenant_id': tenantId, 'p_company_name': company, 'p_tax_number': tax}))['status'] ?? 'pending'}';

  /// بوابة الدفع (edge function موجودة بالفعل). بترجّع رابط الدفع.
  Future<String> checkoutUrl(String track, String gateway, String returnUrl) async {
    final FunctionResponse r = await _s.functions.invoke('create-store-checkout', body: <String, dynamic>{'track': track, 'gateway': gateway, 'return_url': returnUrl});
    final dynamic d = r.data;
    final String? url = d is Map ? d['url'] as String? : null;
    if (url == null || url.isEmpty) throw Exception(d is Map && d['error'] != null ? '${d['error']}' : 'تعذّر فتح بوابة الدفع');
    return url;
  }

  Future<void> trackEvent(String type, {String? productRef, String? branchId, required String visitor, required String session}) async {
    try {
      await _s.rpc('store_track_event', params: <String, dynamic>{
        'p_tenant_id': tenantId, 'p_event_type': type, 'p_visitor_key': visitor, 'p_session_key': session,
        'p_product_ref': productRef, 'p_source': 'app', 'p_referrer_host': null, 'p_device_type': 'app', 'p_campaign': null, 'p_branch_id': branchId,
      });
    } catch (_) {}
  }
}

final Provider<StoreRepository?> storeRepositoryProvider = Provider<StoreRepository?>((Ref ref) {
  final String? t = ref.watch(sessionContextProvider)?.profile.tenantId;
  return t == null ? null : StoreRepository(t);
});
