using Sahla.Application;
using Sahla.Domain;
using Xunit;

namespace Sahla.Tests;

public class AuthServiceTests
{
    private sealed class FakeClock : IClock { public long NowMs { get; set; } = 1_000_000; }
    private sealed class FakeSeen : ILastSeenStore { public long? V; public long? Get() => V; public void Set(long ms) => V = ms; }
    private sealed class FakeGw : IAuthGateway
    {
        public string? ViaUsername; public string? PasswordEmail; public SessionContext Ctx = default!;
        public bool HasSession => true;
        public Task SignInWithPasswordAsync(string email, string password, CancellationToken ct = default) { PasswordEmail = email; return Task.CompletedTask; }
        public Task<string?> SignInViaUsernameAsync(string username, string password, CancellationToken ct = default) => Task.FromResult(ViaUsername);
        public Task<bool> RestoreSessionAsync(CancellationToken ct = default) => Task.FromResult(true);
        public Task<SessionContext> LoadContextAsync(string email, CancellationToken ct = default) => Task.FromResult(Ctx with { Email = email });
        public Task SignOutAsync(CancellationToken ct = default) => Task.CompletedTask;
    }

    private static SessionContext Ctx(Role r, SubscriptionInfo? sub = null) => new(new Profile("u1", "t1", "Ali", r, new List<string>(), null), "x", Sub: sub);

    [Fact] public async Task Phone_login_uses_generated_email()
    {
        var gw = new FakeGw { Ctx = Ctx(Role.Cashier) };
        var s = new AuthService(gw, new FakeClock(), new FakeSeen());
        var c = await s.SignInAsync("01012345678", "pw");
        Assert.Equal("201012345678@phone.nodeva.app", gw.PasswordEmail);
        Assert.Equal("201012345678@phone.nodeva.app", c.Email);
    }

    [Fact] public async Task Username_login_prefers_edge_function_email()
    {
        var gw = new FakeGw { Ctx = Ctx(Role.Cashier), ViaUsername = "ali@shop.nodeva.app" };
        var c = await new AuthService(gw, new FakeClock(), new FakeSeen()).SignInAsync("ali", "pw");
        Assert.Null(gw.PasswordEmail);
        Assert.Equal("ali@shop.nodeva.app", c.Email);
    }

    [Fact] public async Task Bad_format_becomes_auth_failure()
    {
        var gw = new FakeGw { Ctx = Ctx(Role.Cashier) };
        await Assert.ThrowsAsync<AuthFailureException>(() => new AuthService(gw, new FakeClock(), new FakeSeen()).SignInAsync("أحمد", "pw"));
    }

    [Fact] public async Task Expired_trial_is_refreshed_locally()
    {
        var sub = new SubscriptionInfo(SubState.Trial, SubState.Trial, 5, "1970-01-01T00:00:00Z", null, false);
        var gw = new FakeGw { Ctx = Ctx(Role.Cfo, sub) };
        var c = await new AuthService(gw, new FakeClock { NowMs = 10_000_000 }, new FakeSeen()).SignInAsync("a@b.com", "pw");
        Assert.Equal(SubState.Expired, c.Sub!.State);
        Assert.True(c.SubscriptionBlocked);
    }

    [Fact] public async Task SuperAdmin_is_never_blocked()
    {
        var sub = new SubscriptionInfo(SubState.Expired, SubState.Expired, null, null, null, false);
        var gw = new FakeGw { Ctx = Ctx(Role.SuperAdmin, sub) };
        var c = await new AuthService(gw, new FakeClock(), new FakeSeen()).SignInAsync("a@b.com", "pw");
        Assert.False(c.SubscriptionBlocked);
    }
}
