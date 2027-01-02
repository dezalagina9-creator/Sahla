using System.Net.Http;
using CommunityToolkit.Mvvm.ComponentModel;
using CommunityToolkit.Mvvm.Input;
using Sahla.Application;

namespace Sahla.Desktop.ViewModels;

public sealed partial class LoginViewModel : ObservableObject
{
    private readonly AuthService _auth;
    private readonly Action<SessionContext> _onSignedIn;

    [ObservableProperty, NotifyCanExecuteChangedFor(nameof(SignInCommand))] private string _login = "";
    [ObservableProperty, NotifyCanExecuteChangedFor(nameof(SignInCommand))] private string _password = "";
    [ObservableProperty, NotifyCanExecuteChangedFor(nameof(SignInCommand))] private bool _busy;
    [ObservableProperty] private string _error = "";

    public LoginViewModel(AuthService auth, Action<SessionContext> onSignedIn) { _auth = auth; _onSignedIn = onSignedIn; }

    private bool CanSignIn() => !Busy && Login.Trim().Length > 0 && Password.Length > 0;

    [RelayCommand(CanExecute = nameof(CanSignIn))]
    private async Task SignInAsync()
    {
        Busy = true; Error = "";
        try
        {
            var ctx = await _auth.SignInAsync(Login, Password);
            _onSignedIn(ctx);
        }
        catch (AuthFailureException e) { Error = e.NoInvite ? "الإيميل ده ملوش دعوة. كلّم صاحب الحساب الرئيسي." : e.Message; }
        catch (HttpRequestException) { Error = "مفيش اتصال بالإنترنت."; }
        catch (Exception e) { Error = e.Message; }
        finally { Busy = false; }
    }
}
