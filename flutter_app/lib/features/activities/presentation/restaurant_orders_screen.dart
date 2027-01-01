// الطلبات والمطبخ (KDS) — مطابق لـ Orders في Restaurant.tsx. بيتحدّث كل 4 ثواني وبيرنّ لما يوصل طلب جديد.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:sahla/core/localization/app_localizations.dart';
import 'package:sahla/core/logic/money.dart';
import 'package:sahla/core/logic/restaurant.dart';
import 'package:sahla/features/activities/data/activity_repository.dart';
import 'package:sahla/features/activities/presentation/act_common.dart';
import 'package:sahla/features/auth/domain/session_context.dart';
import 'package:sahla/features/auth/presentation/auth_controller.dart';

const Map<OrderStatus, String> stAr = <OrderStatus, String>{
  OrderStatus.newOrder: 'جديد',
  OrderStatus.preparing: 'بيتحضّر',
  OrderStatus.ready: 'جاهز',
  OrderStatus.out: 'في الطريق',
  OrderStatus.delivered: 'اتسلّم',
  OrderStatus.cancelled: 'ملغي',
};
const Map<OrderKind, String> kindAr = <OrderKind, String>{OrderKind.dineIn: 'صالة', OrderKind.delivery: 'توصيل', OrderKind.pickup: 'استلام'};

Color statusColor(OrderStatus s) => switch (s) {
      OrderStatus.newOrder => Colors.orange,
      OrderStatus.preparing => Colors.blue,
      OrderStatus.ready => Colors.green,
      OrderStatus.out => Colors.deepPurple,
      OrderStatus.delivered => Colors.grey,
      OrderStatus.cancelled => Colors.red,
    };

/// بيجيب الطلبات كل 4 ثواني.
class OrdersPoller {
  OrdersPoller(this.repo, this.onData, this.onError, {this.sound = true});
  final ActivityRepository repo;
  final void Function(List<Map<String, dynamic>>) onData;
  final void Function(String) onError;
  final bool sound;
  Set<String>? _seen;
  Timer? _t;

  void start() {
    unawaited(reload());
    _t = Timer.periodic(const Duration(seconds: 4), (_) => reload());
  }

  void stop() => _t?.cancel();

  Future<void> reload() async {
    try {
      final List<Map<String, dynamic>> list = await repo.restOrders();
      final Set<String> ids = <String>{for (final Map<String, dynamic> o in list) '${o['id']}'};
      if (_seen != null && sound && list.any((Map<String, dynamic> o) => o['status'] == 'new' && !_seen!.contains('${o['id']}'))) {
        unawaited(SystemSound.play(SystemSoundType.alert));
        unawaited(HapticFeedback.heavyImpact());
      }
      _seen = ids;
      onData(list);
    } catch (e) {
      onError(actErr(e));
    }
  }
}

class RestaurantOrdersScreen extends ConsumerStatefulWidget {
  const RestaurantOrdersScreen({super.key});
  @override
  ConsumerState<RestaurantOrdersScreen> createState() => _S();
}

class _S extends ConsumerState<RestaurantOrdersScreen> with ActState<RestaurantOrdersScreen> {
  late final ActivityRepository _repo;
  late final SessionContext _ctx;
  late final OrdersPoller _poll;
  List<Map<String, dynamic>> _orders = <Map<String, dynamic>>[], _drivers = <Map<String, dynamic>>[];
  Map<String, String> _tables = <String, String>{};
  bool _live = true;
  Timer? _dt;

  @override
  void initState() {
    super.initState();
    _repo = ref.read(activityRepositoryProvider);
    _ctx = ref.read(sessionContextProvider)!;
    _poll = OrdersPoller(_repo, (List<Map<String, dynamic>> l) {
      if (mounted) setState(() => _orders = l);
    }, (String e) => say(e, error: true))
      ..start();
    unawaited(guard(() async {
      final Map<String, String> t = await _repo.tableLabels();
      if (mounted) setState(() => _tables = t);
    }));
    unawaited(_loadDrivers());
    _dt = Timer.periodic(const Duration(seconds: 8), (_) => _loadDrivers());
  }

  @override
  void dispose() {
    _poll.stop();
    _dt?.cancel();
    super.dispose();
  }

  Future<void> _loadDrivers() async {
    try {
      final List<Map<String, dynamic>> d = await _repo.drivers();
      if (mounted) setState(() => _drivers = d);
    } catch (_) {}
  }

  Future<void> _act(String id, OrderStatus s) async {
    await guard(() => _repo.setStatus(id, s.wire));
    await _poll.reload();
  }

  @override
  Widget build(BuildContext context) {
    final List<Map<String, dynamic>> live = _orders.where((Map<String, dynamic> o) => o['status'] != 'delivered' && o['status'] != 'cancelled').toList();
    final List<Map<String, dynamic>> done = _orders.where((Map<String, dynamic> o) => o['status'] == 'delivered' || o['status'] == 'cancelled').toList();
    const List<OrderStatus> cols = <OrderStatus>[OrderStatus.newOrder, OrderStatus.preparing, OrderStatus.ready, OrderStatus.out];
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('الطلبات والمطبخ'))),
      body: ListView(padding: const EdgeInsets.all(12), children: <Widget>[
        SegmentedButton<bool>(
          segments: <ButtonSegment<bool>>[ButtonSegment<bool>(value: true, label: Text('${context.tr('الجارية')} (${live.length})')), ButtonSegment<bool>(value: false, label: Text('${context.tr('المنتهية')} (${done.length})'))],
          selected: <bool>{_live},
          onSelectionChanged: (Set<bool> s) => setState(() => _live = s.first),
        ),
        const SizedBox(height: 8),
        if (_live && live.isEmpty) Card(child: Padding(padding: const EdgeInsets.all(16), child: Text(context.tr('مفيش طلبات دلوقتي. الشاشة بتتحدّث لوحدها وهترنّ لما يوصل طلب.')))),
        if (_live)
          for (final OrderStatus c in cols)
            ...<Widget>[
              if (live.any((Map<String, dynamic> o) => OrderStatusWire.parse('${o['status']}') == c)) ...<Widget>[
                Padding(padding: const EdgeInsets.only(top: 8, bottom: 4), child: Text('${context.tr(stAr[c]!)}  ${live.where((Map<String, dynamic> o) => OrderStatusWire.parse('${o['status']}') == c).length}', style: TextStyle(fontWeight: FontWeight.w800, color: statusColor(c)))),
                for (final Map<String, dynamic> o in live.where((Map<String, dynamic> o) => OrderStatusWire.parse('${o['status']}') == c)) _tile(context, o),
              ],
            ]
        else
          for (final Map<String, dynamic> o in done) _tile(context, o),
      ]),
    );
  }

  Widget _tile(BuildContext context, Map<String, dynamic> o) {
    final OrderKind kind = OrderKindWire.parse('${o['kind']}');
    final OrderStatus st = OrderStatusWire.parse('${o['status']}');
    final OrderStatus? nx = nextStatus(kind, st);
    final int mins = DateTime.now().difference(DateTime.tryParse('${o['created_at']}') ?? DateTime.now()).inMinutes;
    final List<dynamic> items = (o['rest_order_items'] as List<dynamic>?) ?? <dynamic>[];
    final String pay = '${o['payment_status'] ?? ''}';
    final String inv = '${o['inventory_posting_status'] ?? ''}';
    const Map<String, String> label = <String, String>{'preparing': 'ابدأ التحضير', 'ready': 'جاهز', 'out': 'خرج للتوصيل'};
    final String deliverLabel = kind == OrderKind.delivery ? 'اتسلّم' : 'اتقدّم';
    final int total = ((o['total'] as num?) ?? 0).toInt(), fee = ((o['delivery_fee'] as num?) ?? 0).toInt();
    return Card(
      elevation: 0,
      color: st == OrderStatus.newOrder ? Colors.orange.withValues(alpha: .12) : null,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
          Wrap(spacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: <Widget>[
            Text('#${o['order_no']}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
            Chip(label: Text('${context.tr(kindAr[kind]!)}${o['table_id'] != null && _tables[o['table_id']] != null ? ' · ${_tables[o['table_id']]}' : ''}')),
            if (o['branch_id'] != null) Chip(label: Text(_ctx.branches.where((Branch b) => b.id == o['branch_id']).map((Branch b) => b.name).firstOrNull ?? context.tr('فرع'))),
            Chip(label: Text(context.tr(stAr[st]!)), backgroundColor: statusColor(st).withValues(alpha: .2)),
            if (o['payment_method'] != null) Chip(label: Text(pay == 'paid' ? context.tr('مدفوع') : pay == 'pending_verification' ? context.tr('إيصال للمراجعة') : pay == 'failed' ? context.tr('دفع مرفوض') : context.tr('في انتظار الدفع'))),
            Text('$mins ${context.tr('د')}'),
          ]),
          if (pay == 'pending_verification')
            Wrap(children: <Widget>[
              if (o['receipt_image_url'] != null) TextButton(onPressed: () => launchUrl(Uri.parse('${o['receipt_image_url']}')), child: Text(context.tr('شوف الإيصال'))),
              TextButton(onPressed: () async { await guard(() => _repo.verifyPayment('${o['id']}', true)); await _poll.reload(); }, child: Text(context.tr('تأكيد الدفع'))),
              TextButton(onPressed: () async { await guard(() => _repo.verifyPayment('${o['id']}', false)); await _poll.reload(); }, child: Text(context.tr('رفض'))),
            ]),
          if (o['customer_name'] != null) Text('${o['customer_name']}  ${o['phone'] ?? ''}'),
          if (o['address'] != null) Text('${o['address']}'),
          for (final dynamic i in items) Text('${(i as Map)['qty']} × ${i['name']}${i['note'] != null ? ' (${i['note']})' : ''}'),
          if (o['notes'] != null) Container(margin: const EdgeInsets.only(top: 4), padding: const EdgeInsets.all(6), color: Colors.amber.withValues(alpha: .2), child: Text('${o['notes']}')),
          if (o['invoice_id'] != null) Text('${context.tr('فاتورة')} ${(o['invoices'] as Map?)?['invoice_no'] ?? '${o['invoice_id']}'.substring(0, 8)} · ${context.tr('تم ترحيلها محاسبياً.')}', style: Theme.of(context).textTheme.bodySmall),
          if (o['invoice_posting_status'] == 'pending_branch') Text(context.tr('الفاتورة معلقة: لازم تعيين فرع للطلب.'), style: const TextStyle(color: Colors.red)),
          if (inv == 'pending_recipe') Text(context.tr('وصفة ناقصة: لم يتم خصم المواد الخام لهذا الطلب.')),
          if (inv == 'no_warehouse') Text(context.tr('لا يوجد مستودع مرتبط بالفرع؛ لم يتم خصم المواد الخام.')),
          if (inv == 'insufficient_stock') Text(context.tr('المخزون غير كافٍ لصرف مكونات هذا الطلب.')),
          if (inv == 'posted') Text(context.tr('تم خصم مكونات الوصفة من المخزون.'), style: Theme.of(context).textTheme.bodySmall),
          Text('${fmt(total, _ctx.currency)}${fee > 0 ? '  (${context.tr('توصيل')} ${fmt(fee, _ctx.currency)})' : ''}', style: const TextStyle(fontWeight: FontWeight.w700)),
          if (kind == OrderKind.delivery && st != OrderStatus.delivered && st != OrderStatus.cancelled)
            dropdown<String>(
              context,
              label: context.tr('الطيار'),
              value: '${o['driver_id'] ?? ''}',
              items: <DropdownMenuItem<String>>[DropdownMenuItem<String>(value: '', child: const Text('—')), for (final Map<String, dynamic> d in _drivers) DropdownMenuItem<String>(value: '${d['user_id']}', child: Text('${d['full_name'] ?? ''}'))],
              onChanged: (String? v) async {
                await guard(() => _repo.assignDriver('${o['id']}', (v == null || v.isEmpty) ? null : v));
                await _poll.reload();
              },
            ),
          Wrap(spacing: 8, children: <Widget>[
            if (nx != null && nx != OrderStatus.out && !(kind == OrderKind.delivery && nx == OrderStatus.delivered)) FilledButton(onPressed: () => _act('${o['id']}', nx), child: Text(context.tr(nx == OrderStatus.delivered ? deliverLabel : label[nx.wire] ?? stAr[nx]!))),
            if (kind == OrderKind.delivery && st == OrderStatus.out) Text(context.tr('بانتظار مسح العميل للفاتورة وتأكيد الاستلام من حسابه.')),
            if (nx == OrderStatus.out) FilledButton(onPressed: () => _act('${o['id']}', nx!), child: Text(context.tr(label['out']!))),
            if (canCancel(st)) TextButton(style: TextButton.styleFrom(foregroundColor: Colors.red), onPressed: () => _act('${o['id']}', OrderStatus.cancelled), child: Text(context.tr('إلغاء'))),
          ]),
        ]),
      ),
    );
  }
}
