// حالة الاشتراك محليًا (مطابق لـ src/core/subscription.ts، الجزء الخاص بالدخول).
// باقي التسعير (planTotal) هيتنقل في مرحلة لوحة المنصة والاشتراكات.

enum SubState {
  trial,
  active,
  expired,
  suspended;

  static SubState parse(String? v) =>
      SubState.values.firstWhere((s) => s.name == v, orElse: () => SubState.expired);
}

const int kTrialDays = 15;

/// بنعرض تنبيه الدفع قبل الانتهاء بيومين.
const int kWarnDays = 2;

/// لو ساعة الجهاز رجعت لورا أكتر من 10 دقايق نعتبرها تلاعب ونوقف.
const int kClockToleranceMs = 10 * 60000;

enum SubBanner { none, trial, trialWarn, renewWarn, expired, suspended }

SubBanner subBanner(SubState state, int? daysLeft) {
  if (state == SubState.suspended) return SubBanner.suspended;
  if (state == SubState.expired) return SubBanner.expired;
  final d = daysLeft ?? 999;
  if (state == SubState.trial) return d <= kWarnDays ? SubBanner.trialWarn : SubBanner.trial;
  return d <= kWarnDays ? SubBanner.renewWarn : SubBanner.none;
}

class LocalSubResult {
  const LocalSubResult(this.state, this.daysLeft, this.clock);
  final SubState state;
  final int? daysLeft;
  final bool clock;
}

LocalSubResult localSubState({
  required SubState state,
  required String? trialEndsAt,
  required String? subscriptionUntil,
  required int nowMs,
  required int? lastSeenMs,
}) {
  if (state == SubState.suspended) return const LocalSubResult(SubState.suspended, null, false);
  final endStr = state == SubState.trial ? trialEndsAt : subscriptionUntil;
  final end = endStr == null ? null : DateTime.tryParse(endStr)?.millisecondsSinceEpoch;
  final hasEnd = end != null;
  if (hasEnd && lastSeenMs != null && nowMs < lastSeenMs - kClockToleranceMs) {
    return const LocalSubResult(SubState.suspended, null, true);
  }
  if (state == SubState.expired) return const LocalSubResult(SubState.expired, null, false);
  if (!hasEnd) return LocalSubResult(state, null, false);
  if (nowMs >= end) return const LocalSubResult(SubState.expired, 0, false);
  return LocalSubResult(state, ((end - nowMs) / 86400000).ceil(), false);
}
