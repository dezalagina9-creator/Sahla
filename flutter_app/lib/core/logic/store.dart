// منطق المتجر: السلة، شروط الطلب، حالات الطلب، تسوية الضمان (مطابق لـ src/core/settlement.ts وStoreFront.tsx).
import 'package:sahla/core/logic/money.dart';

const Map<String, String> storeStatusAr = <String, String>{
  'new': 'طلب جديد',
  'preparing': 'قيد التجهيز',
  'ready': 'جاهز',
  'out': 'مع المندوب',
  'delivered': 'تم التسليم',
  'cancelled': 'ملغي',
};

const Map<String, String> returnStatusAr = <String, String>{
  'requested': 'بانتظار المراجعة',
  'approved_pending_refund': 'بانتظار رد المبلغ',
  'completed': 'مكتمل',
  'rejected': 'مرفوض',
};

String transferMethodAr(String m) => m == 'instapay' ? 'InstaPay' : (m == 'wallet' ? 'محفظة إلكترونية' : 'تحويل بنكي');

/// فرع في المتجر العام.
class StoreBranchInfo {
  const StoreBranchInfo({required this.id, required this.name, required this.deliveryEnabled, required this.pickupEnabled, required this.deliveryFee, required this.minimumOrder, this.address, this.phone});
  final String id;
  final String name;
  final bool deliveryEnabled;
  final bool pickupEnabled;
  final Minor deliveryFee;
  final Minor minimumOrder;
  final String? address;
  final String? phone;

  factory StoreBranchInfo.fromJson(Map<String, dynamic> j) => StoreBranchInfo(
        id: '${j['id']}',
        name: '${j['store_name'] ?? j['name'] ?? ''}',
        deliveryEnabled: j['delivery_enabled'] == true,
        pickupEnabled: j['pickup_enabled'] == true,
        deliveryFee: _int(j['delivery_fee']),
        minimumOrder: _int(j['minimum_order']),
        address: j['address'] as String?,
        phone: j['phone'] as String?,
      );
}

/// منتج في كتالوج المتجر.
class StoreProduct {
  const StoreProduct({required this.id, required this.name, required this.price, this.category, this.unit = '', this.imageUrl, this.availableQty, this.isAvailable = true, this.wholesalePrice, this.wholesaleMinQty = 0});
  final String id;
  final String name;
  final Minor price;
  final String? category;
  final String unit;
  final String? imageUrl;
  final double? availableQty;
  final bool isAvailable;
  final Minor? wholesalePrice;
  final double wholesaleMinQty;

  factory StoreProduct.fromJson(Map<String, dynamic> j) => StoreProduct(
        id: '${j['id']}',
        name: '${j['name'] ?? ''}',
        price: _int(j['price']),
        category: j['category'] as String?,
        unit: '${j['unit'] ?? ''}',
        imageUrl: j['image_url'] as String?,
        availableQty: j['available_qty'] == null ? null : (j['available_qty'] as num).toDouble(),
        isAvailable: j['is_available'] != false,
        wholesalePrice: j['wholesale_price'] == null ? null : _int(j['wholesale_price']),
        wholesaleMinQty: j['wholesale_min_qty'] == null ? 0 : (j['wholesale_min_qty'] as num).toDouble(),
      );
}

int _int(Object? v) => v is num ? v.round() : int.tryParse('$v') ?? 0;

/// سعر الوحدة حسب الكمية وحساب الجملة.
Minor unitPriceFor(StoreProduct p, double qty, {bool wholesale = false}) {
  final Minor? w = p.wholesalePrice;
  if (wholesale && w != null && w > 0 && qty >= p.wholesaleMinQty) return w;
  return p.price;
}

class CartLine {
  const CartLine(this.product, this.qty, this.unitPrice);
  final StoreProduct product;
  final double qty;
  final Minor unitPrice;
  Minor get total => jsRound(unitPrice * qty);
}

List<CartLine> cartLines(List<StoreProduct> catalog, Map<String, double> cart, {bool wholesale = false}) {
  final List<CartLine> out = <CartLine>[];
  for (final StoreProduct p in catalog) {
    final double q = cart[p.id] ?? 0;
    if (q > 0) out.add(CartLine(p, q, unitPriceFor(p, q, wholesale: wholesale)));
  }
  return out;
}

Minor cartTotal(List<CartLine> lines) => lines.fold<Minor>(0, (Minor a, CartLine l) => a + l.total);

/// رسالة المنع قبل إرسال الطلب، أو null لو كله تمام (نفس ترتيب فحوص الويب).
String? checkoutError({
  required StoreBranchInfo? branch,
  required List<CartLine> lines,
  required bool signedIn,
  required String phone,
  required bool delivery,
  required String address,
}) {
  if (branch == null || lines.isEmpty) return 'اختار الفرع اللي عايز تشتري منه أولاً.';
  if (!signedIn) return 'سجّل دخولك أولاً لإتمام الشراء.';
  final int digits = phone.replaceAll(RegExp(r'\D'), '').length;
  if (digits < 8 || digits > 16) return 'اكتب رقم موبايل صحيح.';
  if (delivery && (!branch.deliveryEnabled || address.trim().length < 6)) return 'التوصيل مش متاح من الفرع ده أو العنوان ناقص.';
  if (!delivery && !branch.pickupEnabled) return 'الاستلام من الفرع ده مش متاح دلوقتي.';
  final Minor total = cartTotal(lines);
  if (total < branch.minimumOrder) return 'الحد الأدنى للطلب من الفرع ده ${fmt(branch.minimumOrder)}.';
  for (final CartLine l in lines) {
    final double? av = l.product.availableQty;
    if (!l.product.isAvailable || (av != null && l.qty > av)) return 'راجع الكميات؛ في أصناف مش متاحة أو الكمية أكبر من رصيد الفرع.';
  }
  return null;
}

/// طرق الدفع المتاحة من إعدادات النشاط وحساب تحويل الفرع.
List<String> availablePayments(Map<String, dynamic>? methods, Map<String, dynamic>? branchTransfer, String branchId) {
  final List<String> out = <String>['cod'];
  if (methods == null) return out;
  final bool hasAcct = branchTransfer != null &&
      branchTransfer['is_enabled'] == true &&
      '${branchTransfer['branch_id']}' == branchId &&
      ('${branchTransfer['instapay_address'] ?? ''}'.isNotEmpty || '${branchTransfer['mobile_wallet_number'] ?? ''}'.isNotEmpty || '${branchTransfer['bank_account_number'] ?? ''}'.isNotEmpty);
  if (methods['manual_transfer'] == true && hasAcct) out.add('manual_transfer');
  if (methods['is_prepaid_enabled'] == true) {
    if (methods['kashier'] == true) out.add('kashier');
    if (methods['paymob'] == true) out.add('paymob');
  }
  return out;
}

String paymentAr(String p) => const <String, String>{'cod': 'الدفع عند الاستلام', 'manual_transfer': 'تحويل مباشر', 'kashier': 'بطاقة (Kashier)', 'paymob': 'بطاقة (Paymob)'}[p] ?? p;

/// رمز QR بتاع المندوب: 32 حرف hex.
bool validDeliveryToken(String s) => RegExp(r'^[a-fA-F0-9]{32}$').hasMatch(s.trim());

// ---------------------------------------------------------------- الضمان (escrow)
class SettlementBreakdown {
  const SettlementBreakdown(this.gross, this.feeBps, this.fee, this.net);
  final int gross;
  final int feeBps;
  final int fee;
  final int net;
}

enum SettlementState { held, releaseRequested, released, refundPending, refunded, disputed, failed }

const Map<SettlementState, List<SettlementState>> _transitions = <SettlementState, List<SettlementState>>{
  SettlementState.held: <SettlementState>[SettlementState.releaseRequested, SettlementState.refundPending, SettlementState.disputed],
  SettlementState.releaseRequested: <SettlementState>[SettlementState.released, SettlementState.refundPending, SettlementState.disputed, SettlementState.failed],
  SettlementState.released: <SettlementState>[SettlementState.refundPending, SettlementState.disputed],
  SettlementState.refundPending: <SettlementState>[SettlementState.refunded, SettlementState.failed, SettlementState.disputed],
  SettlementState.refunded: <SettlementState>[],
  SettlementState.disputed: <SettlementState>[SettlementState.held, SettlementState.releaseRequested, SettlementState.refundPending, SettlementState.refunded],
  SettlementState.failed: <SettlementState>[SettlementState.releaseRequested, SettlementState.refundPending, SettlementState.disputed],
};

SettlementBreakdown settlementBreakdown(int gross, int feeBps) {
  if (gross <= 0) throw ArgumentError('bad_gross');
  if (feeBps < 0 || feeBps > 3000) throw ArgumentError('bad_fee');
  final int fee = gross * feeBps ~/ 10000;
  return SettlementBreakdown(gross, feeBps, fee, gross - fee);
}

bool canTransitionSettlement(SettlementState from, SettlementState to) => _transitions[from]?.contains(to) ?? false;

/// العميل لازم يستنى 5 ثواني بعد مسح الـ QR قبل تأكيد الاستلام.
int deliveryReviewReadyAt(int scannedAtMs) => scannedAtMs + 5000;
bool isDeliveryReviewReady(int scannedAtMs, int nowMs) => nowMs >= deliveryReviewReadyAt(scannedAtMs);

/// ترتيب المتاجر بتقدير بايزي (يمنع تقييم واحد 5 نجوم من التفوق على متجر راسخ).
double rankStore(double average, int reviewCount, int verifiedCount, {int minReviews = 3}) {
  if (average < 0 || average > 5 || reviewCount < 0 || verifiedCount < 0 || minReviews < 1) throw ArgumentError('bad_rating');
  const double priorMean = 3.5;
  final int w = minReviews;
  final int shown = verifiedCount < reviewCount ? verifiedCount : reviewCount;
  final int denom = reviewCount < 1 ? 1 : reviewCount;
  return (average * reviewCount + priorMean * w) / (reviewCount + w) + shown / denom * 0.05;
}

/// ترجمة أخطاء تسجيل العميل/الطلب (مطابق لـ storeAuthError).
String storeErr(Object e) {
  final String m = '$e';
  const Map<String, String> known = <String, String>{
    'phone_verification_required': 'رقم الموبايل مرتبط بسجل قديم ولازم تتحقق من ملكيته الأول.',
    'phone_already_linked': 'رقم الموبايل مرتبط بحساب تاني. سجّل بالحساب المرتبط أو استخدم رقمك الصح.',
    'email_not_verified': 'أكّد إيميلك الأول وبعدين كمّل الطلب.',
    'unsupported_auth_provider': 'طريقة تسجيل الدخول دي مش مدعومة للشراء.',
    'customer_identity_mismatch': 'حسابك مش مطابق لملف العميل. سجّل بالحساب اللي عملت بيه الطلب.',
    'customer_mismatch': 'حسابك مش مطابق لملف العميل. سجّل بالحساب اللي عملت بيه الطلب.',
    'branch_transfer_account_required': 'الفرع لسه مضافش حساب تحويل. اختار الدفع عند الاستلام.',
    'branch_transfer_disabled': 'التحويل المباشر مش مفعّل للفرع ده.',
    'manual_transfer_not_enabled': 'التحويل المباشر مش مفعّل للفرع ده.',
    'settlement_exists': 'في تسوية مالية مرتبطة بالطلب؛ لازم تتراجع يدوي قبل الإلغاء.',
    'invoice_already_posted': 'فاتورة الطلب اترحّلت؛ استخدم المرتجعات بدل الإلغاء قبل التسليم.',
  };
  for (final MapEntry<String, String> k in known.entries) {
    if (m.contains(k.key)) return k.value;
  }
  final RegExpMatch? r = RegExp(r'message: ([^,)]*)').firstMatch(m);
  return (r?.group(1) ?? m.replaceFirst('Exception: ', '')).trim();
}
