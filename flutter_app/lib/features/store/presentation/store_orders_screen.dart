// طلبات المتجر العام للنشاط + شاشة المندوب — مطابق لـ StoreOrders.tsx. بيتحدّث كل 5 ثواني.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:sahla/core/localization/app_localizations.dart';
import 'package:sahla/core/logic/money.dart';
import 'package:sahla/core/logic/store.dart';
import 'package:sahla/features/activities/presentation/act_common.dart';
import 'package:sahla/features/auth/presentation/auth_controller.dart';
import 'package:sahla/features/store/data/store_repository.dart';

class StoreOrdersScreen extends ConsumerStatefulWidget {
  const StoreOrdersScreen({super.key, this.driverMode = false});
  final bool driverMode;
  @override
  ConsumerState<StoreOrdersScreen> createState() => _S();
}

class _S extends ConsumerState<StoreOrdersScreen> with ActState<StoreOrdersScreen> {
  late final StoreRepository _repo;
  late final String _cur;
  List<Map<String, dynamic>> _orders = <Map<String, dynamic>>[], _drivers = <Map<String, dynamic>>[], _returns = <Map<String, dynamic>>[], _proofs = <Map<String, dynamic>>[];
  final Map<String, String> _qr = <String, String>{};
  final Map<String, TextEditingController> _refs = <String, TextEditingController>{};
  final Map<String, Set<String>> _damaged = <String, Set<String>>{};
  final Map<String, bool> _verified = <String, bool>{};
  Timer? _t;

  @override
  void initState() {
    super.initState();
    _repo = ref.read(storeRepositoryProvider)!;
    _cur = ref.read(sessionContextProvider)!.currency;
    _load();
    _t = Timer.periodic(const Duration(seconds: 5), (_) => _load());
  }

  @override
  void dispose() {
    _t?.cancel();
    for (final TextEditingController c in _refs.values) {
      c.dispose();
    }
    super.dispose();
  }

  TextEditingController _ref(String k) => _refs.putIfAbsent(k, () => TextEditingController());

  Future<void> _load() async {
    try {
      final List<Map<String, dynamic>> o = await _repo.orders(driver: widget.driverMode);
      List<Map<String, dynamic>> d = _drivers, r = _returns, p = _proofs;
      if (!widget.driverMode) {
        d = await _repo.drivers();
        r = await _repo.returns();
        p = await _repo.proofs();
      }
      if (mounted) setState(() {
        _orders = o;
        _drivers = d;
        _returns = r;
        _proofs = p;
      });
    } catch (e) {
      say(storeErr(e), error: true);
    }
  }

  Future<void> _do(Future<void> Function() f, [String? ok]) async {
    if (await guard(() async {
      await f();
    }, lock: true)) {
      if (ok != null) say(ok);
      await _load();
    }
  }

  Minor _m(Object? v) => v is num ? v.round() : 0;

  @override
  Widget build(BuildContext context) {
    final bool drv = widget.driverMode;
    return Scaffold(
      appBar: AppBar(title: Text(context.tr(drv ? 'طلبات التوصيل بتاعتي' : 'طلبات المتجر')), actions: <Widget>[IconButton(icon: const Icon(Icons.refresh), onPressed: _load)]),
      body: ListView(padding: const EdgeInsets.all(12), children: <Widget>[
        if (!drv) ..._proofCards(),
        if (!drv) ..._returnCards(),
        for (final Map<String, dynamic> o in _orders) _orderCard(o),
        if (_orders.isEmpty) Card(child: Padding(padding: const EdgeInsets.all(16), child: Text(context.tr(drv ? 'مفيش طلبات توصيل متعيّنة ليك.' : 'مفيش طلبات متجر دلوقتي.')))),
      ]),
    );
  }

  List<Widget> _proofCards() => <Widget>[
        if (_proofs.isNotEmpty) Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Text(context.tr('إثباتات التحويل المباشر'), style: const TextStyle(fontWeight: FontWeight.w700))),
        for (final Map<String, dynamic> p in _proofs)
          Card(
              child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
              Text('${context.tr('طلب')} #${p['order_no']}  ${fmt(_m(p['total']), _cur)}', style: const TextStyle(fontWeight: FontWeight.w700)),
              Text('${p['customer_name'] ?? ''}  ${p['phone'] ?? ''}'),
              Text('${transferMethodAr('${p['method']}')} — ${context.tr('المرجع')}: ${p['reference']}', textDirection: TextDirection.ltr),
              Row(children: <Widget>[
                FilledButton(onPressed: busy ? null : () => _do(() => _repo.reviewProof('${p['id']}', true), 'تم اعتماد التحويل'), child: Text(context.tr('تحققت واعتمد الدفع'))),
                const SizedBox(width: 8),
                OutlinedButton(onPressed: busy ? null : () => _do(() => _repo.reviewProof('${p['id']}', false), 'تم رفض الإثبات'), child: Text(context.tr('رفض'))),
              ]),
            ]),
          )),
      ];

  List<Widget> _returnCards() => <Widget>[
        if (_returns.isNotEmpty) Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Text(context.tr('طلبات إرجاع المتجر'), style: const TextStyle(fontWeight: FontWeight.w700))),
        for (final Map<String, dynamic> r in _returns) _returnCard(r),
      ];

  Widget _returnCard(Map<String, dynamic> r) {
    final String id = '${r['id']}', st = '${r['status']}';
    final List<dynamic> items = (r['items'] as List<dynamic>?) ?? <dynamic>[];
    return Card(
        child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
        Row(children: <Widget>[Text('${context.tr('مرتجع طلب')} #${r['order_no']}', style: const TextStyle(fontWeight: FontWeight.w700)), const Spacer(), Chip(label: Text(context.tr(returnStatusAr[st] ?? st)))]),
        Text('${r['customer_name'] ?? ''}  ${r['phone'] ?? ''}'),
        Text('${context.tr('السبب')}: ${r['reason'] ?? ''}'),
        for (final dynamic raw in items)
          () {
            final Map<String, dynamic> it = Map<String, dynamic>.from(raw as Map);
            final String iid = '${it['id']}';
            final String line = '${it['qty']} × ${it['name']} — ${fmt(_m(it['unit_price']) * (numOf(it['qty']).toInt()), _cur)}';
            if (st != 'requested') return Text('$line  (${it['disposition'] == 'damaged' ? context.tr('تالف') : context.tr('سليم')})');
            final Set<String> dm = _damaged.putIfAbsent(id, () => <String>{});
            return CheckboxListTile(dense: true, contentPadding: EdgeInsets.zero, value: dm.contains(iid), title: Text(line), subtitle: Text(context.tr('تالف — يتحوّل لمخزن الهالك')), onChanged: (bool? v) => setState(() => v == true ? dm.add(iid) : dm.remove(iid)));
          }(),
        if (_m(r['refund_amount']) > 0) Text('${context.tr('قيمة المرتجع')}: ${fmt(_m(r['refund_amount']), _cur)}', style: const TextStyle(fontWeight: FontWeight.w700)),
        if (st == 'requested')
          Row(children: <Widget>[
            FilledButton(onPressed: busy ? null : () => _do(() => _repo.reviewReturn(id, true, (_damaged[id] ?? <String>{}).toList()), 'تم اعتماد المرتجع'), child: Text(context.tr('استلام وفحص واعتماد'))),
            const SizedBox(width: 8),
            OutlinedButton(onPressed: busy ? null : () => _do(() => _repo.reviewReturn(id, false, <String>[]), 'تم رفض الطلب'), child: Text(context.tr('رفض'))),
          ]),
        if (st == 'approved_pending_refund') ...<Widget>[
          labeledField(_ref('rr$id'), context.tr('مرجع رد المبلغ بعد تنفيذه فعلاً'), ltr: true),
          FilledButton(
              onPressed: busy
                  ? null
                  : () {
                      final String ref = _ref('rr$id').text.trim();
                      if (ref.length < 3) return say('اكتب رقم مرجع الاسترداد بعد تنفيذه.', error: true);
                      _do(() => _repo.confirmRefund(id, ref), 'تم تسجيل الاسترداد');
                    },
              child: Text(context.tr('تأكيد رد المبلغ'))),
        ],
      ]),
    ));
  }

  Widget _orderCard(Map<String, dynamic> o) {
    final bool drv = widget.driverMode;
    final String id = '${o['id']}', st = '${o['status']}', ful = '${o['fulfillment']}';
    final bool live = st != 'delivered' && st != 'cancelled';
    final List<dynamic> items = (o['items'] as List<dynamic>?) ?? <dynamic>[];
    final String pay = '${o['payment_status']}', pm = '${o['payment_method'] ?? ''}';
    return Card(
        child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
        Wrap(spacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: <Widget>[
          Text('${context.tr('طلب')} #${o['order_no']}', style: const TextStyle(fontWeight: FontWeight.w700)),
          if (o['branch_name'] != null) Chip(label: Text('${o['branch_name']}')),
          Chip(label: Text(context.tr(storeStatusAr[st] ?? st))),
          Chip(label: Text(context.tr(ful == 'delivery' ? 'توصيل' : 'استلام'))),
        ]),
        Row(children: <Widget>[Text('${o['customer_name'] ?? ''}  ', style: const TextStyle(fontWeight: FontWeight.w600)), if (o['phone'] != null) TextButton(onPressed: () => launchUrl(Uri.parse('tel:${o['phone']}')), child: Text('${o['phone']}', textDirection: TextDirection.ltr))]),
        if (o['address'] != null) Text('${o['address']}'),
        for (final dynamic raw in items) Text('${(raw as Map)['qty']} × ${raw['product_name']} — ${fmt(_m(raw['line_total']), _cur)}'),
        Text('${fmt(_m(o['total']), _cur)}  ·  ${context.tr(pay == 'paid' ? 'مدفوع' : pay == 'refunded' ? 'اترد بالكامل' : 'عند الاستلام / غير مدفوع')}', style: const TextStyle(fontWeight: FontWeight.w700)),
        if (o['invoice_no'] != null) Text('${context.tr('فاتورة')}: ${o['invoice_no']}'),
        if (!drv && pay == 'unpaid' && (pm == 'kashier' || pm == 'paymob') && live) ...<Widget>[
          Text(context.tr('محاولة دفع إلكتروني معلّقة. ما تعيدش إتاحة الدفع غير بعد مراجعة لوحة البوابة والتأكد إن مفيش خصم ناجح.'), style: const TextStyle(fontSize: 12)),
          CheckboxListTile(dense: true, contentPadding: EdgeInsets.zero, value: _verified[id] ?? false, title: Text(context.tr('راجعت البوابة ومفيش دفع ناجح')), onChanged: (bool? v) => setState(() => _verified[id] = v ?? false)),
          OutlinedButton(
              onPressed: busy || _verified[id] != true
                  ? null
                  : () => _do(() async {
                        await _repo.resetPayment(id);
                        _verified[id] = false;
                      }, 'اتاحت إعادة الدفع للطلب'),
              child: Text(context.tr('إعادة إتاحة الدفع للعميل'))),
        ],
        if (!drv && live && ful == 'delivery') dropdown<String>(context, label: context.tr('المندوب'), value: o['driver_id'] as String?, items: <DropdownMenuItem<String>>[for (final Map<String, dynamic> d in _drivers) DropdownMenuItem<String>(value: '${d['user_id']}', child: Text('${d['full_name'] ?? d['user_id']}'))], onChanged: (String? v) => _do(() => _repo.assignDriver(id, v))),
        if (!drv && o['pre_delivery_refund'] != null) Text('${context.tr('اترد قبل التسليم')}: ${fmt(_m((o['pre_delivery_refund'] as Map)['refund_amount']), _cur)} — ${(o['pre_delivery_refund'] as Map)['refund_reference']}'),
        if (!drv && o['pre_delivery_refund'] == null && pay == 'paid' && <String>['new', 'preparing', 'ready', 'out'].contains(st)) ...<Widget>[
          Text(context.tr('إلغاء طلب مدفوع قبل التسليم: رد المبلغ الأول فعلياً وبعدين اكتب المرجع.'), style: const TextStyle(fontSize: 12)),
          labeledField(_ref('pd$id'), context.tr('مرجع رد المبلغ'), ltr: true),
          OutlinedButton(
              style: OutlinedButton.styleFrom(foregroundColor: Colors.red),
              onPressed: busy
                  ? null
                  : () async {
                      final String ref = _ref('pd$id').text.trim();
                      if (ref.length < 3) return say('اكتب مرجع الاسترداد بعد رد المبلغ فعلياً.', error: true);
                      if (!await confirm('تأكد إنك رديت كامل المبلغ للعميل', 'هيتلغي الطلب والمخزون المحجوز هيتحرر.')) return;
                      await _do(() => _repo.refundCancel(id, ref), 'تم إلغاء الطلب وتحرير المخزون');
                    },
              child: Text(context.tr('تأكيد رد المبلغ وإلغاء الطلب'))),
        ],
        if (!drv && st == 'new') _act(id, 'preparing', 'بدء التجهيز'),
        if (!drv && st == 'preparing') _act(id, 'ready', 'الطلب جاهز'),
        if (!drv && st == 'ready' && ful == 'pickup') _act(id, 'delivered', 'تأكيد التسليم عند الاستلام'),
        if (!drv && st == 'ready' && ful == 'delivery') Text(context.tr('المندوب بيستلم الطلب من شاشته.'), style: const TextStyle(fontSize: 12)),
        if (!drv && st == 'out') Text(context.tr('بانتظار العميل يمسح الـ QR ويأكد الاستلام.'), style: const TextStyle(fontSize: 12)),
        if (drv && st == 'ready') _act(id, 'out', 'استلمت الطلب وخرجت للتوصيل'),
        if (drv && st == 'out') ...<Widget>[
          FilledButton(onPressed: busy ? null : () => _do(() async {
                    _qr[id] = await _repo.issueQr(id);
                  }), child: Text(context.tr('إصدار QR لتأكيد الاستلام'))),
          if (_qr[id] != null) Center(child: Column(children: <Widget>[const SizedBox(height: 8), QrBox(_qr[id]!, size: 200), Text(context.tr('اعرض الرمز للعميل يمسحه. صالح 15 دقيقة.'), style: const TextStyle(fontSize: 12))])),
        ],
      ]),
    ));
  }

  Widget _act(String id, String status, String label) => Align(alignment: AlignmentDirectional.centerStart, child: FilledButton(onPressed: busy ? null : () => _do(() => _repo.setStatus(id, status)), child: Text(context.tr(label))));
}
