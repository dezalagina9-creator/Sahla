// شاشة الطيار (مطابق لـ Driver في Restaurant.tsx): مشاركة الموقع كل 8 ثواني، الطلبات المتعيّنة، وQR تأكيد الاستلام.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:sahla/core/localization/app_localizations.dart';
import 'package:sahla/core/logic/money.dart';
import 'package:sahla/core/logic/restaurant.dart';
import 'package:sahla/features/activities/data/activity_repository.dart';
import 'package:sahla/features/activities/presentation/act_common.dart';
import 'package:sahla/features/activities/presentation/restaurant_orders_screen.dart';
import 'package:sahla/features/auth/domain/session_context.dart';
import 'package:sahla/features/auth/presentation/auth_controller.dart';

class DriverScreen extends ConsumerStatefulWidget {
  const DriverScreen({super.key});
  @override
  ConsumerState<DriverScreen> createState() => _S();
}

class _S extends ConsumerState<DriverScreen> with ActState<DriverScreen> {
  late final ActivityRepository _repo;
  late final SessionContext _ctx;
  late final OrdersPoller _poll;
  List<Map<String, dynamic>> _orders = <Map<String, dynamic>>[];
  StreamSubscription<Position>? _sub;
  Position? _pos;
  bool _on = false;
  int _last = 0;
  final Map<String, String> _qr = <String, String>{};

  @override
  void initState() {
    super.initState();
    _repo = ref.read(activityRepositoryProvider);
    _ctx = ref.read(sessionContextProvider)!;
    _poll = OrdersPoller(_repo, (List<Map<String, dynamic>> l) {
      if (mounted) setState(() => _orders = l);
    }, (String e) => say(e, error: true))
      ..start();
  }

  @override
  void dispose() {
    _poll.stop();
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _toggle() async {
    if (_on) {
      await _sub?.cancel();
      _sub = null;
      setState(() => _on = false);
      return;
    }
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return say(context.tr('فعّل الموقع (GPS) في الجهاز'), error: true);
      LocationPermission p = await Geolocator.checkPermission();
      if (p == LocationPermission.denied) p = await Geolocator.requestPermission();
      if (p == LocationPermission.denied || p == LocationPermission.deniedForever) return say(context.tr('اسمح للتطبيق بالوصول للموقع'), error: true);
      _sub = Geolocator.getPositionStream(locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, distanceFilter: 10)).listen((Position q) {
        if (mounted) setState(() => _pos = q);
        final int now = DateTime.now().millisecondsSinceEpoch;
        if (now - _last > 8000) {
          _last = now;
          _repo.driverPing(q.latitude, q.longitude).catchError((Object e) => say(actErr(e), error: true));
        }
      }, onError: (Object e) => say('${context.tr('مش قادر أحدد الموقع')}: $e', error: true));
      setState(() => _on = true);
    } catch (e) {
      say('${context.tr('مش قادر أحدد الموقع')}: $e', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final List<Map<String, dynamic>> mine = _orders.where((Map<String, dynamic> o) => o['kind'] == 'delivery' && o['status'] != 'delivered' && o['status'] != 'cancelled').toList();
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('الطيار'))),
      body: ListView(padding: const EdgeInsets.all(14), children: <Widget>[
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
              Text('${context.tr('أهلاً')} ${_ctx.profile.fullName ?? ''}', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              FilledButton.icon(onPressed: _toggle, icon: Icon(_on ? Icons.stop_circle_outlined : Icons.play_circle_outline), label: Text(_on ? context.tr('إيقاف مشاركة موقعي') : context.tr('ابدأ الشغل (مشاركة الموقع)'))),
              if (_pos != null) Text('${_pos!.latitude.toStringAsFixed(5)}, ${_pos!.longitude.toStringAsFixed(5)}', textDirection: TextDirection.ltr),
            ]),
          ),
        ),
        for (final Map<String, dynamic> o in mine) _order(context, o),
        if (mine.isEmpty) Card(child: Padding(padding: const EdgeInsets.all(16), child: Text(context.tr('مفيش طلبات متعيّنة ليك دلوقتي.')))),
      ]),
    );
  }

  Widget _order(BuildContext context, Map<String, dynamic> o) {
    final OrderStatus st = OrderStatusWire.parse('${o['status']}');
    final double? la = (o['lat'] as num?)?.toDouble(), lo = (o['lng'] as num?)?.toDouble();
    final String id = '${o['id']}';
    return Card(
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
          Row(children: <Widget>[Text('#${o['order_no']}', style: const TextStyle(fontWeight: FontWeight.w800)), const SizedBox(width: 8), Chip(label: Text(context.tr(stAr[st]!)))]),
          Row(children: <Widget>[Text('${o['customer_name'] ?? ''}  '), if (o['phone'] != null) TextButton(onPressed: () => launchUrl(Uri.parse('tel:${o['phone']}')), child: Text('${o['phone']}', textDirection: TextDirection.ltr))]),
          if (o['address'] != null) Text('${o['address']}'),
          if (_pos != null && validLatLng(la, lo)) Text('${context.tr('المسافة')}: ${(distanceM(LatLng(_pos!.latitude, _pos!.longitude), LatLng(la!, lo!)) / 1000).toStringAsFixed(1)} ${context.tr('كم')}'),
          if (validLatLng(la, lo)) TextButton.icon(icon: const Icon(Icons.navigation_outlined), label: Text(context.tr('افتح في الخرائط')), onPressed: () => launchUrl(Uri.parse('https://www.google.com/maps/dir/?api=1&destination=$la,$lo'), mode: LaunchMode.externalApplication)),
          Text('${fmt(((o['total'] as num?) ?? 0).toInt(), _ctx.currency)} (${context.tr('المبلغ حسب وسيلة الدفع')})', style: const TextStyle(fontWeight: FontWeight.w700)),
          if (st == OrderStatus.ready) FilledButton(onPressed: () async {
            await guard(() => _repo.setStatus(id, 'out'));
            await _poll.reload();
          }, child: Text(context.tr('استلمت الطلب وخرجت'))),
          if (st == OrderStatus.out) ...<Widget>[
            FilledButton(onPressed: () => guard(() async {
                  final String t = await _repo.issueDeliveryQr(id);
                  if (mounted) setState(() => _qr[id] = t);
                }), child: Text(context.tr('إصدار QR لتأكيد استلام العميل'))),
            if (_qr[id] != null) Center(child: Column(children: <Widget>[QrBox(_qr[id]!, size: 210), Text(context.tr('اعرض الرمز للعميل ليمسحه من حسابه'), style: const TextStyle(fontWeight: FontWeight.w700)), Text(context.tr('الرمز صالح لمدة 15 دقيقة، ويمكن إصدار رمز جديد عند انتهاء الصلاحية.'))])),
          ],
          if (st == OrderStatus.newOrder || st == OrderStatus.preparing) Text(context.tr('لسه بيتحضّر…')),
        ]),
      ),
    );
  }
}
