# سهلة — ويندوز (.NET 8 + WPF)

Clean Architecture + MVVM، بنفس Supabase بتاع الموبايل (جداول/RPC/Edge Functions بدون تغيير).

- `Sahla.Domain`: منطق الأعمال الصافي (الفلوس، الصلاحيات، صيغة الدخول، الاشتراك). مطابق لـ `flutter_app/lib/core/logic`.
- `Sahla.Application`: حالات الاستخدام والواجهات (`AuthService`, `IAuthGateway`).
- `Sahla.Infrastructure`: Supabase عبر HTTPS (GoTrue + REST + RPC)، وتخزين refresh token مشفّر بـ DPAPI.
- `Sahla.Desktop`: WPF (عربي RTL) + CommunityToolkit.Mvvm.
- `tests/Sahla.Tests`: xUnit.

البناء: `dotnet build Sahla.sln` ثم `dotnet test`. المفتاح العام فقط (anon) في التطبيق، وممنوع service_role.
