namespace Sahla.Application;

/// بوابة الدخول والبيانات (بتتنفّذ في طبقة Infrastructure فوق Supabase).
public interface IAuthGateway
{
    bool HasSession { get; }
    Task SignInWithPasswordAsync(string email, string password, CancellationToken ct = default);
    /// دخول باسم مستخدم عن طريق الدالة login-username. بترجّع الإيميل لو نجحت، وnull لو مش متاحة.
    Task<string?> SignInViaUsernameAsync(string username, string password, CancellationToken ct = default);
    Task<bool> RestoreSessionAsync(CancellationToken ct = default);
    Task<SessionContext> LoadContextAsync(string email, CancellationToken ct = default);
    Task SignOutAsync(CancellationToken ct = default);
}

/// ساعة النظام (للاختبار).
public interface IClock { long NowMs { get; } }

/// تخزين آخر وقت شوفناه (كشف التلاعب بساعة الجهاز).
public interface ILastSeenStore { long? Get(); void Set(long ms); }
