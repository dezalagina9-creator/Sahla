// حالة الاشتراك محليًا (مطابق لـ src/core/subscription.ts، الجزء الخاص بالدخول).
// + التسعير (planTotal, subscriptionAmount, extendUntil) وتعديل الأسعار بنسبة.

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


// ===== تسعير المديولات (بالدولار، سنت): كل مديول 5$ شهريًا والمتجر 5$ سنويًا، والفرع الإضافي بخصم من السوبر أدمن =====
const int kModulePriceCents = 500;
const int kStoreYearCents = 500;

/// مبلغ الاشتراك بالقروش = سعر الفرع الشهري × عدد الفروع × الشهور.
int subscriptionAmount(int perBranchMonthly, int branches, int months) {
  final int b = branches < 1 ? 1 : branches;
  final int m = months < 1 ? 1 : (months > 24 ? 24 : months);
  return perBranchMonthly * b * m;
}

/// تاريخ انتهاء الاشتراك بعد التمديد: بنكمل من آخر تاريخ لو لسه ساري، وإلا من النهارده (الشهر = 30 يوم).
int extendUntil(int? currentMs, int nowMs, int months) {
  final int base = (currentMs ?? nowMs) > nowMs ? (currentMs ?? nowMs) : nowMs;
  return base + months * 30 * 86400000;
}

class PlanOut {
  const PlanOut(this.perMonth, this.modulesTotal, this.storeTotal, this.total, this.branchFactor);
  final int perMonth, modulesTotal, storeTotal, total;
  final double branchFactor;
}

PlanOut planTotal({required int modules, required int months, required int extraBranches, required double branchDiscountPct, required bool store, int modulePriceCents = kModulePriceCents, int storeYearCents = kStoreYearCents}) {
  final int n = modules < 0 ? 0 : modules;
  final int m = months < 1 ? 1 : (months > 24 ? 24 : months);
  final int eb = extraBranches < 0 ? 0 : extraBranches;
  final double d = branchDiscountPct.clamp(0, 100).toDouble();
  final double factor = 1 + eb * (1 - d / 100);
  final int perMonth = _r(n * modulePriceCents * factor);
  final int modulesTotal = perMonth * m;
  final int years = (m / 12).ceil() < 1 ? 1 : (m / 12).ceil();
  final int storeTotal = store ? _r(storeYearCents * years * factor) : 0;
  return PlanOut(perMonth, modulesTotal, storeTotal, modulesTotal + storeTotal, factor);
}

int _r(double x) => (x + 0.5).floor();

/// السعر الجديد بعد نسبة مئوية وتقريب (step بالقروش: 1 / 50 / 100)، بحد أدنى 1 قرش.
int adjustedPrice(int price, double pct, int step) {
  final int s = step < 1 ? 1 : step;
  final double v = price * (1 + pct / 100) / s;
  final int r = (v + 0.5).floor() * s;
  return r < 1 ? 1 : r;
}

/// نسبة التعديل مقبولة؟ (أسعار: -90..500، رواتب: -90..300).
bool validAdjustPct(double? p, {required double max}) => p != null && p.isFinite && p != 0 && p >= -90 && p <= max;
