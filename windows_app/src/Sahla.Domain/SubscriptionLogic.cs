using System.Globalization;

namespace Sahla.Domain;

public enum SubState { Trial, Active, Expired, Suspended }
public enum SubBanner { None, Trial, TrialWarn, RenewWarn, Expired, Suspended }

public readonly record struct LocalSubResult(SubState State, int? DaysLeft, bool Clock);

/// حالة الاشتراك محليًا والتسعير (مطابق لـ subscription.dart).
public static class SubscriptionLogic
{
    public const int TrialDays = 15;
    /// بنعرض تنبيه الدفع قبل الانتهاء بيومين.
    public const int WarnDays = 2;
    /// لو ساعة الجهاز رجعت لورا أكتر من 10 دقايق نعتبرها تلاعب ونوقف.
    public const long ClockToleranceMs = 10 * 60000;
    public const int ModulePriceCents = 500;
    public const int StoreYearCents = 500;

    public static SubState Parse(string? v) => v switch
    {
        "trial" => SubState.Trial,
        "active" => SubState.Active,
        "suspended" => SubState.Suspended,
        _ => SubState.Expired,
    };

    public static SubBanner Banner(SubState state, int? daysLeft)
    {
        if (state == SubState.Suspended) return SubBanner.Suspended;
        if (state == SubState.Expired) return SubBanner.Expired;
        var d = daysLeft ?? 999;
        if (state == SubState.Trial) return d <= WarnDays ? SubBanner.TrialWarn : SubBanner.Trial;
        return d <= WarnDays ? SubBanner.RenewWarn : SubBanner.None;
    }

    public static LocalSubResult LocalState(SubState state, string? trialEndsAt, string? subscriptionUntil, long nowMs, long? lastSeenMs)
    {
        if (state == SubState.Suspended) return new(SubState.Suspended, null, false);
        var endStr = state == SubState.Trial ? trialEndsAt : subscriptionUntil;
        long? end = null;
        if (endStr != null && DateTimeOffset.TryParse(endStr, CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal, out var dt)) end = dt.ToUnixTimeMilliseconds();
        var hasEnd = end.HasValue;
        if (hasEnd && lastSeenMs.HasValue && nowMs < lastSeenMs.Value - ClockToleranceMs) return new(SubState.Suspended, null, true);
        if (state == SubState.Expired) return new(SubState.Expired, null, false);
        if (!hasEnd) return new(state, null, false);
        if (nowMs >= end!.Value) return new(SubState.Expired, 0, false);
        return new(state, (int)Math.Ceiling((end.Value - nowMs) / 86400000.0), false);
    }

    /// مبلغ الاشتراك بالقروش = سعر الفرع الشهري × عدد الفروع × الشهور.
    public static long SubscriptionAmount(long perBranchMonthly, int branches, int months)
    {
        var b = branches < 1 ? 1 : branches;
        var m = months < 1 ? 1 : (months > 24 ? 24 : months);
        return perBranchMonthly * b * m;
    }

    /// تاريخ انتهاء الاشتراك بعد التمديد (الشهر = 30 يوم).
    public static long ExtendUntil(long? currentMs, long nowMs, int months)
    {
        var cur = currentMs ?? nowMs;
        var baseMs = cur > nowMs ? cur : nowMs;
        return baseMs + months * 30L * 86400000L;
    }

    public readonly record struct PlanOut(long PerMonth, long ModulesTotal, long StoreTotal, long Total, double BranchFactor);

    public static PlanOut PlanTotal(int modules, int months, int extraBranches, double branchDiscountPct, bool store, int modulePriceCents = ModulePriceCents, int storeYearCents = StoreYearCents)
    {
        var n = Math.Max(0, modules);
        var m = Math.Clamp(months, 1, 24);
        var eb = Math.Max(0, extraBranches);
        var d = Math.Clamp(branchDiscountPct, 0, 100);
        var factor = 1 + eb * (1 - d / 100);
        var perMonth = Money.JsRound(n * (double)modulePriceCents * factor);
        var modulesTotal = perMonth * m;
        var years = Math.Max(1, (int)Math.Ceiling(m / 12.0));
        var storeTotal = store ? Money.JsRound(storeYearCents * (double)years * factor) : 0;
        return new(perMonth, modulesTotal, storeTotal, modulesTotal + storeTotal, factor);
    }
}
