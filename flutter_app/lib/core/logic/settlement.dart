// الضمان (Escrow) وتسوية مستحقات المتاجر وترتيبها (مطابق لـ src/core/settlement.ts).
import 'dart:math' as math;

enum SettlementState {
  held('held'),
  releaseRequested('release_requested'),
  released('released'),
  refundPending('refund_pending'),
  refunded('refunded'),
  disputed('disputed'),
  failed('failed');

  const SettlementState(this.wire);
  final String wire;
  static SettlementState parse(String v) => SettlementState.values.firstWhere((s) => s.wire == v);
}

class SettlementBreakdown {
  const SettlementBreakdown(this.gross, this.feeBps, this.fee, this.net);
  final int gross;
  final int feeBps;
  final int fee;
  final int net;
}

const Map<SettlementState, List<SettlementState>> _transitions = <SettlementState, List<SettlementState>>{
  SettlementState.held: <SettlementState>[SettlementState.releaseRequested, SettlementState.refundPending, SettlementState.disputed],
  SettlementState.releaseRequested: <SettlementState>[SettlementState.released, SettlementState.refundPending, SettlementState.disputed, SettlementState.failed],
  SettlementState.released: <SettlementState>[SettlementState.refundPending, SettlementState.disputed],
  SettlementState.refundPending: <SettlementState>[SettlementState.refunded, SettlementState.failed, SettlementState.disputed],
  SettlementState.refunded: <SettlementState>[],
  SettlementState.disputed: <SettlementState>[SettlementState.held, SettlementState.releaseRequested, SettlementState.refundPending, SettlementState.refunded],
  SettlementState.failed: <SettlementState>[SettlementState.releaseRequested, SettlementState.refundPending, SettlementState.disputed],
};

/// العمولة بالنقاط الأساسية (bps): fee = floor(gross * bps / 10000)، والصافي = الباقي (مفيش قرش بيضيع).
SettlementBreakdown settlementBreakdown(int gross, int feeBps) {
  if (gross <= 0 || gross > 9007199254740991) throw ArgumentError('bad_gross');
  if (feeBps < 0 || feeBps > 3000) throw ArgumentError('bad_fee');
  final fee = (gross * feeBps) ~/ 10000;
  return SettlementBreakdown(gross, feeBps, fee, gross - fee);
}

bool canTransitionSettlement(SettlementState from, SettlementState to) =>
    _transitions[from]?.contains(to) ?? false;

/// تأكيد الاستلام مش جاهز قبل 5 ثواني من مسح الباركود (بالمللي ثانية).
int deliveryReviewReadyAt(int scannedAtMs) => scannedAtMs + 5000;
bool isDeliveryReviewReady(int scannedAtMs, int nowMs) => nowMs >= deliveryReviewReadyAt(scannedAtMs);

/// ترتيب المتاجر بتقلّص بايزي: تقييم واحد 5 نجوم ما يتغلبش على متجر راسخ.
double rankStore(double average, int reviewCount, int verifiedCount, {int minReviews = 3}) {
  if (average.isNaN || average < 0 || average > 5 || reviewCount < 0 || verifiedCount < 0 || minReviews < 1) {
    throw ArgumentError('bad_rating');
  }
  const priorMean = 3.5;
  final priorWeight = minReviews;
  return (average * reviewCount + priorMean * priorWeight) / (reviewCount + priorWeight) +
      math.min(verifiedCount, reviewCount) / math.max(reviewCount, 1) * 0.05;
}
