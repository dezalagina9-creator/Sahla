using CommunityToolkit.Mvvm.ComponentModel;
using Sahla.Application;

namespace Sahla.Desktop.ViewModels;

public sealed class BootViewModel { }

/// الشاشة الرئيسية للتطبيق: بتبدّل بين الإقلاع ← الدخول ← الرئيسية (مطابق لمسار الموبايل).
public sealed partial class ShellViewModel : ObservableObject
{
    private readonly AuthService _auth;

    [ObservableProperty] private object _current = new BootViewModel();

    public ShellViewModel(AuthService auth) => _auth = auth;

    public async Task BootAsync()
    {
        try
        {
            var ctx = await _auth.RestoreAsync();
            Current = ctx == null ? NewLogin() : NewHome(ctx);
        }
        catch
        {
            Current = NewLogin();
        }
    }

    private LoginViewModel NewLogin() => new(_auth, ctx => Current = NewHome(ctx));

    private HomeViewModel NewHome(SessionContext ctx) => new(ctx, _auth, () => Current = NewLogin());
}
