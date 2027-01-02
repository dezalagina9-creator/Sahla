using System.Text.Json.Nodes;
using Sahla.Application;
using Sahla.Domain;

namespace Sahla.Infrastructure.Supabase;

/// تنفيذ IAuthGateway فوق Supabase (نفس الجداول والـ RPC بتاعة الموبايل بدون أي تغيير).
public sealed class SupabaseAuthGateway : IAuthGateway
{
    private readonly SupabaseHttp _db;
    private readonly ISessionVault _vault;

    public SupabaseAuthGateway(SupabaseHttp db, ISessionVault vault) { _db = db; _vault = vault; }

    public bool HasSession => _db.Tokens != null;

    public async Task SignInWithPasswordAsync(string email, string password, CancellationToken ct = default)
    {
        try
        {
            var t = await _db.SignInPasswordAsync(email, password, ct);
            _vault.SaveRefreshToken(t.RefreshToken);
        }
        catch (SupabaseException)
        {
            throw new AuthFailureException("بيانات الدخول غلط. لو أول مرة، ادخل بجوجل وحدد كلمة سر من «حسابي».");
        }
    }

    public async Task<string?> SignInViaUsernameAsync(string username, string password, CancellationToken ct = default)
    {
        try
        {
            var d = await _db.InvokeFunctionAsync("login-username", new JsonObject { ["username"] = username, ["password"] = password }, ct);
            var rt = d?["refresh_token"]?.GetValue<string>();
            var email = d?["email"]?.GetValue<string>();
            if (rt == null || email == null) return null;
            var t = await _db.RefreshAsync(rt, ct);
            _vault.SaveRefreshToken(t.RefreshToken);
            return email.ToLowerInvariant();
        }
        catch { return null; /* نكمّل بالطريقة التانية */ }
    }

    public async Task<bool> RestoreSessionAsync(CancellationToken ct = default)
    {
        var rt = _vault.LoadRefreshToken();
        if (string.IsNullOrEmpty(rt)) return false;
        try
        {
            var t = await _db.RefreshAsync(rt, ct);
            _vault.SaveRefreshToken(t.RefreshToken);
            return true;
        }
        catch (SupabaseException) { _vault.Clear(); return false; }
    }

    public async Task<SessionContext> LoadContextAsync(string email, CancellationToken ct = default)
    {
        var tokens = _db.Tokens ?? throw new AuthFailureException("مفيش جلسة");
        if (string.IsNullOrEmpty(email)) email = tokens.Email ?? "";

        try
        {
            var c = await _db.RpcAsync("nv_claim_profile", null, ct);
            if (c is JsonObject co && co["status"]?.GetValue<string>() == "no_invite") throw new AuthFailureException("NO_INVITE", noInvite: true);
        }
        catch (AuthFailureException) { throw; }
        catch { /* الدالة اختيارية */ }

        var rows = await _db.SelectAsync("profiles", $"select=user_id,tenant_id,full_name,role,branch_ids,screens&user_id=eq.{Uri.EscapeDataString(tokens.UserId)}&limit=1", ct);
        if (rows.Count == 0) throw new AuthFailureException("الحساب ده مش متسجّل في أي شركة. كلّم مدير النظام.");
        var p = rows[0]!.AsObject();
        var profile = new Profile(
            p["user_id"]!.GetValue<string>(),
            p["tenant_id"]?.GetValue<string>(),
            p["full_name"]?.GetValue<string>(),
            RoleExtensions.ParseRole(p["role"]?.GetValue<string>()),
            Strings(p["branch_ids"]) ?? new List<string>(),
            Strings(p["screens"]));

        SubscriptionInfo? sub = null;
        try
        {
            if (await _db.RpcAsync("nv_my_subscription", null, ct) is JsonObject s)
            {
                var st = SubscriptionLogic.Parse(s["state"]?.GetValue<string>());
                var baseSt = SubscriptionLogic.Parse((s["base_state"] ?? s["state"])?.GetValue<string>());
                sub = new SubscriptionInfo(st, baseSt, s["days_left"]?.GetValue<int?>(), s["trial_ends_at"]?.GetValue<string>(), s["subscription_until"]?.GetValue<string>(), s["clock"]?.GetValue<bool?>() ?? false);
            }
        }
        catch { /* أوفلاين */ }

        if (sub is { State: SubState.Expired or SubState.Suspended } && profile.Role != Role.SuperAdmin)
            return new SessionContext(profile, email, Sub: sub);

        var hasBranches = false; var currency = "EGP"; var biz = "retail"; string? code = null;
        IReadOnlyList<string> engines = new List<string>(), activities = new List<string>(); IReadOnlyList<string>? modules = null;
        var branches = new List<Branch>(); string? warehouseId = null;

        if (profile.TenantId != null)
        {
            var ts = await _db.SelectAsync("tenants", $"select=has_branches,currency,is_active,business_type,code,engines,activities,modules&id=eq.{profile.TenantId}&limit=1", ct);
            if (ts.Count > 0)
            {
                var t = ts[0]!.AsObject();
                if (t["is_active"]?.GetValue<bool>() == false) throw new AuthFailureException("الشركة موقوفة");
                hasBranches = t["has_branches"]?.GetValue<bool>() ?? false;
                currency = t["currency"]?.GetValue<string>() ?? "EGP";
                biz = t["business_type"]?.GetValue<string>() ?? "retail";
                code = t["code"]?.GetValue<string>();
                engines = Strings(t["engines"]) ?? engines;
                activities = Strings(t["activities"]) ?? activities;
                modules = Strings(t["modules"]);
            }
            var bs = await _db.SelectAsync("branches", $"select=id,name&tenant_id=eq.{profile.TenantId}&is_active=eq.true&order=name", ct);
            foreach (var b in bs)
            {
                var id = b!["id"]!.GetValue<string>();
                if (!hasBranches || profile.Role == Role.Cfo || profile.BranchIds.Contains(id)) branches.Add(new Branch(id, b["name"]?.GetValue<string>() ?? ""));
            }
            if (profile.Role is Role.Cashier or Role.BranchManager)
            {
                var mine = profile.BranchIds.Count > 0 ? profile.BranchIds[0] : branches.FirstOrDefault()?.Id;
                if (mine != null)
                {
                    var ws = await _db.SelectAsync("warehouses", $"select=id&branch_id=eq.{mine}&kind=in.(sales,branch)&order=kind.desc&limit=1", ct);
                    warehouseId = ws.Count == 0 ? null : ws[0]!["id"]?.GetValue<string>();
                }
            }
        }
        return new SessionContext(profile, email, hasBranches, biz, currency, code, branches, warehouseId, sub, engines, activities, modules);
    }

    public async Task SignOutAsync(CancellationToken ct = default)
    {
        await _db.SignOutAsync(ct);
        _vault.Clear();
    }

    private static List<string>? Strings(JsonNode? n) => n is JsonArray a ? a.Select(x => x?.GetValue<string>() ?? "").ToList() : null;
}
