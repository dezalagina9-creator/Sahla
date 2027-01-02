using System.Net.Http.Headers;
using System.Text;
using System.Text.Json.Nodes;

namespace Sahla.Infrastructure.Supabase;

public sealed class SupabaseException : Exception
{
    public SupabaseException(int status, string body) : base($"HTTP {status}: {body}") { Status = status; Body = body; }
    public int Status { get; }
    public string Body { get; }
}

public sealed record AuthTokens(string AccessToken, string RefreshToken, string UserId, string? Email);

/// عميل HTTP خفيف لـ Supabase (GoTrue + PostgREST + RPC + Edge Functions) — كله على HTTPS، بدون أي مفاتيح سرية.
public sealed class SupabaseHttp
{
    private readonly HttpClient _http;
    private readonly SupabaseOptions _o;
    private AuthTokens? _tokens;
    private readonly SemaphoreSlim _refreshLock = new(1, 1);

    public SupabaseHttp(HttpClient http, SupabaseOptions o)
    {
        _http = http;
        _o = o;
        if (_o.Url.StartsWith("http://", StringComparison.OrdinalIgnoreCase)) throw new InvalidOperationException("الاتصال لازم يكون HTTPS.");
    }

    public AuthTokens? Tokens => _tokens;

    // ---------------------------------------------------------------- GoTrue
    public async Task<AuthTokens> SignInPasswordAsync(string email, string password, CancellationToken ct)
    {
        var res = await SendAsync(HttpMethod.Post, "/auth/v1/token?grant_type=password", new JsonObject { ["email"] = email, ["password"] = password }, false, ct);
        return _tokens = ParseTokens(res);
    }

    public async Task<AuthTokens> RefreshAsync(string refreshToken, CancellationToken ct)
    {
        var res = await SendAsync(HttpMethod.Post, "/auth/v1/token?grant_type=refresh_token", new JsonObject { ["refresh_token"] = refreshToken }, false, ct);
        return _tokens = ParseTokens(res);
    }

    public async Task SignOutAsync(CancellationToken ct)
    {
        try { if (_tokens != null) await SendAsync(HttpMethod.Post, "/auth/v1/logout", null, true, ct); } catch { /* نمسح المحلي في كل الأحوال */ }
        _tokens = null;
    }

    private static AuthTokens ParseTokens(JsonNode? n)
    {
        var o = n?.AsObject() ?? throw new InvalidOperationException("رد غير متوقع من السيرفر");
        var user = o["user"]?.AsObject();
        return new AuthTokens(o["access_token"]!.GetValue<string>(), o["refresh_token"]!.GetValue<string>(), user?["id"]?.GetValue<string>() ?? "", user?["email"]?.GetValue<string>());
    }

    // ---------------------------------------------------------------- PostgREST
    public async Task<JsonArray> SelectAsync(string table, string query, CancellationToken ct)
    {
        var n = await SendAsync(HttpMethod.Get, $"/rest/v1/{table}?{query}", null, true, ct);
        return n as JsonArray ?? new JsonArray();
    }

    public async Task<JsonNode?> RpcAsync(string fn, JsonObject? args, CancellationToken ct) =>
        await SendAsync(HttpMethod.Post, $"/rest/v1/rpc/{fn}", args ?? new JsonObject(), true, ct);

    public async Task<JsonNode?> InvokeFunctionAsync(string fn, JsonObject body, CancellationToken ct) =>
        await SendAsync(HttpMethod.Post, $"/functions/v1/{fn}", body, false, ct);

    // ---------------------------------------------------------------- أساسيات
    private async Task<JsonNode?> SendAsync(HttpMethod method, string path, JsonNode? body, bool authed, CancellationToken ct, bool retried = false)
    {
        using var req = new HttpRequestMessage(method, _o.Url + path);
        req.Headers.Add("apikey", _o.AnonKey);
        var bearer = authed && _tokens != null ? _tokens.AccessToken : _o.AnonKey;
        req.Headers.Authorization = new AuthenticationHeaderValue("Bearer", bearer);
        if (body != null) req.Content = new StringContent(body.ToJsonString(), Encoding.UTF8, "application/json");
        using var res = await _http.SendAsync(req, ct);
        var text = await res.Content.ReadAsStringAsync(ct);
        if (res.StatusCode == System.Net.HttpStatusCode.Unauthorized && authed && !retried && _tokens != null)
        {
            await _refreshLock.WaitAsync(ct);
            try { await RefreshAsync(_tokens.RefreshToken, ct); } finally { _refreshLock.Release(); }
            return await SendAsync(method, path, body, authed, ct, true);
        }
        if (!res.IsSuccessStatusCode) throw new SupabaseException((int)res.StatusCode, text);
        return string.IsNullOrWhiteSpace(text) ? null : JsonNode.Parse(text);
    }
}
