using System.Windows;
using System.Windows.Controls;
using Sahla.Desktop.ViewModels;

namespace Sahla.Desktop.Views;

public partial class LoginView : UserControl
{
    public LoginView() => InitializeComponent();

    // PasswordBox مش بيدعم الربط المباشر (أمان)؛ بننقل القيمة للـ ViewModel عند التغيير.
    private void OnPasswordChanged(object sender, RoutedEventArgs e)
    {
        if (DataContext is LoginViewModel vm) vm.Password = ((PasswordBox)sender).Password;
    }
}
