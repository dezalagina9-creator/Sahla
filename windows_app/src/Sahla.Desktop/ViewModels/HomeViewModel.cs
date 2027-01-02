using CommunityToolkit.Mvvm.Input;
using Sahla.Application;
using Sahla.Domain;

namespace Sahla.Desktop.ViewModels;

public sealed partial class HomeViewModel
{
    private readonly AuthService _auth;
    private readonly Action _onSignedOut;

    public HomeViewModel(SessionContext ctx, AuthService auth, Action onSignedOut) { Context = ctx; _auth = auth; _onSignedOut = onSignedOut; }

    public SessionContext Context { get; }
    public string Title => Context.Profile.FullName is { Length: > 0 } n ? n : Context.Email;
    public string RoleText => Context.Role switch
    {
        Role.SuperAdmin => "مدير المنصة",
        Role.Cfo => "صاحب الحساب / مدير مالي",
        Role.Accountant => "محاسب",
        Role.BranchManager => "مدير فرع",
        Role.Cashier => "كاشير",
        Role.Storekeeper => "أمين مخزن",
        Role.Driver => "سائق",
        _ => "",
    };
    public string BannerText => Context.Sub == null ? "" : SubscriptionLogic.Banner(Context.Sub.State, Context.Sub.DaysLeft) switch
    {
        SubBanner.Trial => $"تجربة مجانية — باقي {Context.Sub.DaysLeft} يوم",
        SubBanner.TrialWarn => $"التجربة قربت تخلص — باقي {Context.Sub.DaysLeft} يوم",
        SubBanner.RenewWarn => $"الاشتراك قرّب يخلص — باقي {Context.Sub.DaysLeft} يوم",
        SubBanner.Expired => "الاشتراك انتهى. حوّل المبلغ وابعت رقم العملية.",
        SubBanner.Suspended => "الحساب موقوف.",
        _ => "",
    };
    public bool HasBanner => BannerText.Length > 0;

    [RelayCommand]
    private async Task SignOutAsync()
    {
        await _auth.SignOutAsync();
        _onSignedOut();
    }
}
