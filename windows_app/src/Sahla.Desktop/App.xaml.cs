using System.Net.Http;
using System.Windows;
using Microsoft.Extensions.DependencyInjection;
using Sahla.Application;
using Sahla.Desktop.ViewModels;
using Sahla.Infrastructure;
using Sahla.Infrastructure.Supabase;

namespace Sahla.Desktop;

public partial class App : System.Windows.Application
{
    public static IServiceProvider Services { get; private set; } = null!;

    protected override async void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);
        var sc = new ServiceCollection();
        sc.AddSingleton(SupabaseOptions.FromEnvironment());
        sc.AddSingleton(new HttpClient { Timeout = TimeSpan.FromSeconds(30) });
        sc.AddSingleton<SupabaseHttp>();
        sc.AddSingleton<DpapiSessionVault>();
        sc.AddSingleton<ISessionVault>(p => p.GetRequiredService<DpapiSessionVault>());
        sc.AddSingleton<ILastSeenStore>(p => p.GetRequiredService<DpapiSessionVault>());
        sc.AddSingleton<IClock, SystemClock>();
        sc.AddSingleton<IAuthGateway, SupabaseAuthGateway>();
        sc.AddSingleton<AuthService>();
        sc.AddSingleton<ShellViewModel>();
        Services = sc.BuildServiceProvider();

        var shell = Services.GetRequiredService<ShellViewModel>();
        var win = new MainWindow { DataContext = shell };
        win.Show();
        await shell.BootAsync();
    }
}
