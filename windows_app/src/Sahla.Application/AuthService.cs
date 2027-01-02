using Sahla.Domain;

namespace Sahla.Application;

/// حالات استخدام الدخول واسترجاع الجلسة (مطابق لـ AuthRepository في الموبايل).
public sealed class AuthService
{
    private readonly IAuthGateway _gw;
    private readonly IClock _clock;
    private readonly ILastSeenStore _seen;

    public AuthService(IAuthGateway gw, IClock clock, ILastSeenStore seen) { _gw = gw; _clock = clock; _seen = seen; }

    public async Task<SessionContext> SignInAsync(string login, string password, CancellationToken ct = default)
    {
        string email;
        try
        {
            if (LoginFormat.IsUsernameLogin(login))
            {
                var viaFn = await _gw.SignInViaUsernameAsync(login.Trim().ToLowerInvariant(), password, ct);
                if (viaFn != null) return await FinishAsync(viaFn, ct);
            }
            email = LoginFormat.LoginToEmail(login);
        }
        catch (LoginFormatException e) { throw new AuthFailureException(e.Message); }

        await _gw.SignInWithPasswordAsync(email, password, ct);
        return await FinishAsync(email, ct);
    }

    public async Task<SessionContext?> RestoreAsync(CancellationToken ct = default)
    {
        if (!await _gw.RestoreSessionAsync(ct)) return null;
        return await FinishAsync(string.Empty, ct);
    }

    public Task SignOutAsync(CancellationToken ct = default) => _gw.SignOutAsync(ct);

    private async Task<SessionContext> FinishAsync(string email, CancellationToken ct)
    {
        var ctx = await _gw.LoadContextAsync(email, ct);
        return RefreshSub(ctx);
    }

    public SessionContext RefreshSub(SessionContext c)
    {
        if (c.Sub == null || c.Role == Role.SuperAdmin) return c;
        var last = _seen.Get();
        var r = c.Sub.Refreshed(_clock.NowMs, last);
        if (!r.Clock && _clock.NowMs > (last ?? 0)) _seen.Set(_clock.NowMs);
        return c with { Sub = r };
    }
}
