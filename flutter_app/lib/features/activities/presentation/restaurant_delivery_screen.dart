// خريطة التوصيل (مطابق لـ Delivery في Restaurant.tsx): طلبات التوصيل الجارية + مواقع الطيارين + المطعم، مع الوصول المتوقع.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart' as ll;

import 'package:sahla/core/localization/app_localizations.dart';
import 'package:sahla/core/logic/restaurant.dart';
import 'package:sahla/features/activities/data/activity_repository.dart';
import 'package:sahla/features/activities/presentation/act_common.dart';
import 'package:sahla/features/activities/presentation/restaurant_orders_screen.dart';
import 'package:sahla/features/auth/domain/session_context.dart';
import 'package:sahla/features/auth/presentation/auth_controller.dart';

class RestaurantDeliveryScreen extends ConsumerStatefulWidget {
  const RestaurantDeliveryScreen({super.key});
  @override
  ConsumerState<RestaurantDeliveryScreen> createState() => _S();
}

class _S extends ConsumerState<RestaurantDeliveryScreen> with ActState<RestaurantDeliveryScreen> {
  late final ActivityRepository _repo;
  late final SessionContext _ctx;
  late final OrdersPoller _poll;
  List<Map<String, dynamic>> _orders = <Map<String, dynamic>>[], _drivers = <Map<String, dynamic>>[];
  Timer? _dt;

  @override
  void initState() {
    super.initState();
    _repo = ref.read(activityRepositoryProvider);
    _ctx = ref.read(sessionContextProvider)!;
    _poll = OrdersPoller(_repo, (List<Map<String, dynamic>> l) {
      if (mounted) setState(() => _orders = l);
    }, (String e) => say(e, error: true), sound: false)
      ..start();
    unawaited(_drivers_());
    _dt = Timer.periodic(const Duration(seconds: 8), (_) => _drivers_());
  }

  @override
  void dispose() {
    _poll.stop();
    _dt?.cancel();
    super.dispose();
  }

  Future<void> _drivers_() async {
    try {
      final List<Map<String, dynamic>> d = await _repo.drivers();
      if (mounted) setState(() => _drivers = d);
    } catch (_) {}
  }

  double? _d(Object? v) => v is num ? v.toDouble() : double.tryParse('$v');

  @override
  Widget build(BuildContext context) {
    final List<Map<String, dynamic>> live = _orders.where((Map<String, dynamic> o) => o['kind'] == 'delivery' && o['status'] != 'delivered' && o['status'] != 'cancelled').toList();
    final double? rl = _d(_ctx.settings['lat']), rg = _d(_ctx.settings['lng']);
    final List<Marker> markers = <Marker>[];
    Marker pin(double lat, double lng, Color c, String label, IconData icon) => Marker(point: ll.LatLng(lat, lng), width: 90, height: 56, child: Column(children: <Widget>[Icon(icon, color: c, size: 28), Text(label, style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700), overflow: TextOverflow.ellipsis)]));
    for (final Map<String, dynamic> o in live) {
      final double? la = _d(o['lat']), lo = _d(o['lng']);
      if (validLatLng(la, lo)) markers.add(pin(la!, lo!, o['status'] == 'out' ? Colors.deepPurple : Colors.orange, '#${o['order_no']}', Icons.location_on));
    }
    for (final Map<String, dynamic> d in _drivers) {
      final double? la = _d(d['lat']), lo = _d(d['lng']);
      if (la != null && lo != null) markers.add(pin(la, lo, Colors.green, '${d['full_name'] ?? ''}', Icons.two_wheeler));
    }
    if (validLatLng(rl, rg)) markers.add(pin(rl!, rg!, Colors.teal.shade800, context.tr('المطعم'), Icons.storefront));
    final ll.LatLng center = markers.isNotEmpty ? markers.first.point : const ll.LatLng(30.0444, 31.2357);
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('التوصيل'))),
      body: ListView(padding: const EdgeInsets.all(12), children: <Widget>[
        SizedBox(
          height: 340,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: FlutterMap(
              options: MapOptions(initialCenter: center, initialZoom: 12),
              children: <Widget>[TileLayer(urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png', userAgentPackageName: 'com.sahla.app'), MarkerLayer(markers: markers)],
            ),
          ),
        ),
        Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Text('● ${context.tr('برتقالي: طلب ينتظر')}   ● ${context.tr('بنفسجي: في الطريق')}   ● ${context.tr('أخضر: الطيار')}   ● ${context.tr('بترولي: المطعم')}', style: Theme.of(context).textTheme.bodySmall)),
        if (live.isEmpty) Card(child: Padding(padding: const EdgeInsets.all(16), child: Text('${context.tr('توصيل')}: ${context.tr('مفيش طلبات جارية.')}'))),
        for (final Map<String, dynamic> o in live)
          Builder(builder: (BuildContext _) {
            final Map<String, dynamic>? d = _drivers.where((Map<String, dynamic> x) => x['user_id'] == o['driver_id']).firstOrNull;
            final double? dl = _d(d?['lat']), dg = _d(d?['lng']), ol = _d(o['lat']), og = _d(o['lng']);
            final int? eta = d != null && dl != null && dg != null && validLatLng(ol, og) ? etaMinutes(distanceM(LatLng(dl, dg), LatLng(ol!, og!))) : null;
            final OrderStatus st = OrderStatusWire.parse('${o['status']}');
            return Card(
              elevation: 0,
              child: ListTile(
                title: Text('#${o['order_no']}  ${o['customer_name'] ?? ''}'),
                subtitle: Text('${o['phone'] ?? ''}\n${o['address'] ?? ''}\n${context.tr('الطيار')}: ${d?['full_name'] ?? '—'}'),
                isThreeLine: true,
                trailing: Column(mainAxisAlignment: MainAxisAlignment.center, children: <Widget>[Chip(label: Text(context.tr(stAr[st]!)), backgroundColor: statusColor(st).withValues(alpha: .2)), if (st == OrderStatus.out && eta != null) Text('~$eta ${context.tr('د')}')]),
              ),
            );
          }),
      ]),
    );
  }
}
