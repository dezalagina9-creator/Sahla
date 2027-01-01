// منطق المطاعم والتوصيل (مطابق لـ src/core/restaurant.ts).
import 'dart:math' as math;

import 'package:sahla/core/logic/money.dart';

enum OrderKind { dineIn, delivery, pickup }

extension OrderKindWire on OrderKind {
  String get wire => this == OrderKind.dineIn ? 'dine_in' : name;
  static OrderKind parse(String s) => s == 'dine_in' ? OrderKind.dineIn : (s == 'delivery' ? OrderKind.delivery : OrderKind.pickup);
}

enum OrderStatus { newOrder, preparing, ready, out, delivered, cancelled }

extension OrderStatusWire on OrderStatus {
  String get wire => this == OrderStatus.newOrder ? 'new' : name;
  static OrderStatus parse(String s) => OrderStatus.values.firstWhere((OrderStatus x) => x.wire == s, orElse: () => OrderStatus.newOrder);
}

class MenuLine {
  const MenuLine({required this.itemId, required this.name, required this.price, required this.qty, this.note});
  final String itemId, name;
  final Minor price;
  final double qty;
  final String? note;
}

class Money3 {
  const Money3(this.subtotal, this.deliveryFee, this.total);
  final Minor subtotal, deliveryFee, total;
}

/// الإجمالي: مجموع الأصناف + رسوم التوصيل (للتوصيل فقط). بالقروش (أعداد صحيحة).
Money3 orderTotals(List<MenuLine> lines, OrderKind kind, Minor deliveryFee) {
  final int sub = lines.fold<int>(0, (int s, MenuLine l) => s + jsRound(l.price.toDouble()) * math.max(0, l.qty.floor()));
  final int fee = kind == OrderKind.delivery ? math.max(0, jsRound(deliveryFee.toDouble())) : 0;
  return Money3(sub, fee, sub + fee);
}

const Map<OrderKind, List<OrderStatus>> _flow = <OrderKind, List<OrderStatus>>{
  OrderKind.dineIn: <OrderStatus>[OrderStatus.newOrder, OrderStatus.preparing, OrderStatus.ready, OrderStatus.delivered],
  OrderKind.pickup: <OrderStatus>[OrderStatus.newOrder, OrderStatus.preparing, OrderStatus.ready, OrderStatus.delivered],
  OrderKind.delivery: <OrderStatus>[OrderStatus.newOrder, OrderStatus.preparing, OrderStatus.ready, OrderStatus.out, OrderStatus.delivered],
};

List<OrderStatus> statusFlow(OrderKind k) => List<OrderStatus>.of(_flow[k]!);

OrderStatus? nextStatus(OrderKind k, OrderStatus s) {
  final List<OrderStatus> f = _flow[k]!;
  final int i = f.indexOf(s);
  return i < 0 || i == f.length - 1 ? null : f[i + 1];
}

bool canCancel(OrderStatus s) => s == OrderStatus.newOrder || s == OrderStatus.preparing;

int progressPct(OrderKind k, OrderStatus s) {
  if (s == OrderStatus.cancelled) return 0;
  final List<OrderStatus> f = _flow[k]!;
  final int i = f.indexOf(s);
  return i < 0 ? 0 : jsRound(i / (f.length - 1) * 100);
}

class LatLng {
  const LatLng(this.lat, this.lng);
  final double lat, lng;
}

/// المسافة بالمتر بين نقطتين (haversine).
int distanceM(LatLng a, LatLng b) {
  const double r0 = 6371000;
  double r(double x) => x * math.pi / 180;
  final double dLat = r(b.lat - a.lat), dLng = r(b.lng - a.lng);
  final double h = math.pow(math.sin(dLat / 2), 2) + math.cos(r(a.lat)) * math.cos(r(b.lat)) * math.pow(math.sin(dLng / 2), 2);
  return jsRound(2 * r0 * math.asin(math.sqrt(h)));
}

/// زمن الوصول التقريبي بالدقايق لموتوسيكل بمتوسط 25 كم/س (أقل حاجة دقيقة).
int etaMinutes(int distM, [double kmh = 25]) => math.max(1, jsRound(distM / 1000 / kmh * 60));

bool validLatLng(double? lat, double? lng) => lat != null && lng != null && lat.abs() <= 90 && lng.abs() <= 180 && !(lat == 0 && lng == 0);

/// رقم الموبايل: نشيل المسافات والرموز ونقبل 8–15 رقم (مع + اختيارية).
String? normPhone(String s) {
  String d = s.replaceAll(RegExp(r'[^\d+]'), '');
  // نشيل أي + مش في أول النص
  d = d.isEmpty ? d : d[0] + d.substring(1).replaceAll('+', '');
  final String n = d.replaceAll(RegExp(r'\D'), '');
  if (n.length < 8 || n.length > 15) return null;
  return d.startsWith('+') ? '+$n' : n;
}

/// رابط منيو الطاولة اللي بيتحط في QR.
String menuUrl(String base, String tenantCode, [String? tableToken]) {
  final String b = base.replaceFirst(RegExp(r'[#?].*$'), '');
  final Map<String, String> q = <String, String>{'c': tenantCode, if (tableToken != null && tableToken.isNotEmpty) 't': tableToken};
  return '$b?${Uri(queryParameters: q).query}';
}

({String? code, String? table}) parseMenuUrl(String search) {
  final Map<String, String> q = Uri.splitQueryString(search.startsWith('?') ? search.substring(1) : search);
  return (code: q['c'], table: q['t']);
}

const int guestTtlMin = 30;

/// نص الـ QR المطبوع على الطاولة.
String guestCode(String tenantCode, String tableToken) => 'NVO1|$tenantCode|$tableToken';

({String code, String table})? parseGuestCode(String s) {
  final RegExpMatch? m = RegExp(r'^NVO1\|([a-z0-9-]{2,20})\|([a-f0-9]{16,64})$').firstMatch(s.trim());
  return m == null ? null : (code: m.group(1)!, table: m.group(2)!);
}

int guestMinutesLeft(int startedMs, int nowMs, [int ttl = guestTtlMin]) => math.max(0, ((startedMs + ttl * 60000 - nowMs) / 60000).ceil());
