using Sahla.Domain;
using Xunit;

namespace Sahla.Tests;

public class MoneyTests
{
    [Fact] public void ToMinor_parses_arabic_digits() => Assert.Equal(1250, Money.ToMinor("١٢٫٥"));
    [Fact] public void JsRound_rounds_half_up() { Assert.Equal(3, Money.JsRound(2.5)); Assert.Equal(0, Money.JsRound(-0.5)); Assert.Equal(-1, Money.JsRound(-1.5)); }
    [Fact] public void Split_keeps_every_piaster() { var p = Money.Split(100, 3); Assert.Equal(new long[] { 34, 33, 33 }, p); Assert.Equal(100, p.Sum()); }
    [Fact] public void Pct_rounds_to_nearest_piaster() => Assert.Equal(1050, Money.Pct(10500, 10));
    [Fact] public void Fmt_two_decimals() => Assert.Equal("12.50 ج.م", Money.Fmt(1250));
}

public class LoginFormatTests
{
    [Fact] public void Username_with_company_code() => Assert.Equal("ahmed@mall1.nodeva.app", LoginFormat.LoginToEmail("Ahmed@Mall1"));
    [Fact] public void Username_only_is_platform() => Assert.Equal("admin@platform.nodeva.app", LoginFormat.LoginToEmail("admin"));
    [Fact] public void Email_passes_through() => Assert.Equal("a@b.com", LoginFormat.LoginToEmail("A@B.com"));
    [Fact] public void Local_phone_becomes_international() => Assert.Equal("201012345678@phone.nodeva.app", LoginFormat.LoginToEmail("01012345678"));
    [Fact] public void Bad_username_throws() => Assert.Throws<LoginFormatException>(() => LoginFormat.LoginToEmail("أحمد"));
    [Fact] public void UsernameFromEmail_roundtrip() { Assert.Equal("ahmed@mall1", LoginFormat.UsernameFromEmail("ahmed@mall1.nodeva.app")); Assert.Equal("+201012345678", LoginFormat.UsernameFromEmail("201012345678@phone.nodeva.app")); }
    [Fact] public void IsUsernameLogin_excludes_phones() { Assert.True(LoginFormat.IsUsernameLogin("ahmed")); Assert.False(LoginFormat.IsUsernameLogin("01012345678")); }
}

public class PermissionTests
{
    [Fact] public void Cashier_can_sell_not_discount() { Assert.True(Permissions.Can(Role.Cashier, Perm.Sell)); Assert.False(Permissions.Can(Role.Cashier, Perm.Discount)); }
    [Fact] public void SuperAdmin_has_no_operational_perms() => Assert.False(Permissions.Can(Role.SuperAdmin, Perm.Sell));
    [Fact] public void Discount_over_limit_needs_supervisor_for_cashier() { Assert.True(Permissions.NeedsSupervisor(Role.Cashier, 15)); Assert.False(Permissions.NeedsSupervisor(Role.BranchManager, 15)); }
    [Fact] public void Role_wire_roundtrip() { foreach (var r in Enum.GetValues<Role>()) Assert.Equal(r, RoleExtensions.ParseRole(r.Wire())); }
}

public class SubscriptionTests
{
    private static long Ms(string iso) => DateTimeOffset.Parse(iso, null, System.Globalization.DateTimeStyles.AssumeUniversal).ToUnixTimeMilliseconds();

    [Fact] public void Trial_with_days_left()
    {
        var r = SubscriptionLogic.LocalState(SubState.Trial, "2026-03-10T00:00:00Z", null, Ms("2026-03-08T12:00:00Z"), null);
        Assert.Equal(SubState.Trial, r.State); Assert.Equal(2, r.DaysLeft);
    }
    [Fact] public void Past_end_is_expired() => Assert.Equal(SubState.Expired, SubscriptionLogic.LocalState(SubState.Active, null, "2026-03-01T00:00:00Z", Ms("2026-03-02T00:00:00Z"), null).State);
    [Fact] public void Clock_rollback_suspends()
    {
        var r = SubscriptionLogic.LocalState(SubState.Active, null, "2026-06-01T00:00:00Z", Ms("2026-03-01T00:00:00Z"), Ms("2026-03-05T00:00:00Z"));
        Assert.Equal(SubState.Suspended, r.State); Assert.True(r.Clock);
    }
    [Fact] public void Banner_warns_at_two_days() { Assert.Equal(SubBanner.TrialWarn, SubscriptionLogic.Banner(SubState.Trial, 2)); Assert.Equal(SubBanner.None, SubscriptionLogic.Banner(SubState.Active, 10)); }
    [Fact] public void Plan_total_matches_mobile_vector()
    {
        var p = SubscriptionLogic.PlanTotal(4, 3, 2, 50, true);
        Assert.Equal(4000, p.PerMonth); Assert.Equal(13000, p.Total);
    }
    [Fact] public void Extend_continues_from_future_end() => Assert.Equal(1000 + 30L * 86400000, SubscriptionLogic.ExtendUntil(1000, 500, 1));
    [Fact] public void Amount_clamps_months() => Assert.Equal(500L * 1 * 24, SubscriptionLogic.SubscriptionAmount(500, 0, 99));
}
