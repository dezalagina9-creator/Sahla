using Sahla.Domain;

namespace Sahla.Application;

public sealed record Branch(string Id, string Name);

public sealed record Profile(string UserId, string? TenantId, string? FullName, Role Role, IReadOnlyList<string> BranchIds, IReadOnlyList<string>? Screens);

public sealed record SubscriptionInfo(SubState State, SubState BaseState, int? DaysLeft, string? TrialEndsAt, string? SubscriptionUntil, bool Clock)
{
    public SubscriptionInfo Refreshed(long nowMs, long? lastSeenMs)
    {
        var r = SubscriptionLogic.LocalState(BaseState, TrialEndsAt, SubscriptionUntil, nowMs, lastSeenMs);
        return this with { State = r.State, DaysLeft = r.DaysLeft, Clock = r.Clock };
    }
}

/// سياق الجلسة بعد الدخول (مطابق لـ SessionContext في تطبيق الموبايل).
public sealed record SessionContext(
    Profile Profile,
    string Email,
    bool HasBranches = false,
    string BusinessType = "retail",
    string Currency = "EGP",
    string? TenantCode = null,
    IReadOnlyList<Branch>? Branches = null,
    string? WarehouseId = null,
    SubscriptionInfo? Sub = null,
    IReadOnlyList<string>? Engines = null,
    IReadOnlyList<string>? Activities = null,
    IReadOnlyList<string>? Modules = null,
    bool Offline = false)
{
    public Role Role => Profile.Role;
    public IReadOnlyList<Branch> BranchList => Branches ?? Array.Empty<Branch>();
    public bool SubscriptionBlocked => Sub is { State: SubState.Expired or SubState.Suspended } && Role != Role.SuperAdmin;
}

public sealed class AuthFailureException : Exception
{
    public AuthFailureException(string message, bool noInvite = false) : base(message) => NoInvite = noInvite;
    public bool NoInvite { get; }
}
