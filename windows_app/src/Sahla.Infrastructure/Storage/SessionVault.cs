using System.Security.Cryptography;
using System.Text;
using Sahla.Application;

namespace Sahla.Infrastructure;

/// تخزين آمن للـ refresh token (مش كلمة السر): بيتشفّر بـ DPAPI على مستوى مستخدم ويندوز.
public interface ISessionVault
{
    void SaveRefreshToken(string token);
    string? LoadRefreshToken();
    void Clear();
}

public sealed class DpapiSessionVault : ISessionVault, ILastSeenStore
{
    private readonly string _dir;
    private static readonly byte[] Entropy = Encoding.UTF8.GetBytes("sahla.desktop.v1");

    public DpapiSessionVault(string? dir = null)
    {
        _dir = dir ?? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Sahla");
        Directory.CreateDirectory(_dir);
    }

    private string TokenPath => Path.Combine(_dir, "session.bin");
    private string SeenPath => Path.Combine(_dir, "seen.bin");

    public void SaveRefreshToken(string token)
    {
        var enc = ProtectedData.Protect(Encoding.UTF8.GetBytes(token), Entropy, DataProtectionScope.CurrentUser);
        File.WriteAllBytes(TokenPath, enc);
    }

    public string? LoadRefreshToken()
    {
        try
        {
            if (!File.Exists(TokenPath)) return null;
            return Encoding.UTF8.GetString(ProtectedData.Unprotect(File.ReadAllBytes(TokenPath), Entropy, DataProtectionScope.CurrentUser));
        }
        catch (CryptographicException) { return null; }
    }

    public void Clear() { try { if (File.Exists(TokenPath)) File.Delete(TokenPath); } catch { /* تجاهل */ } }

    public long? Get()
    {
        try { return File.Exists(SeenPath) && long.TryParse(File.ReadAllText(SeenPath), out var v) ? v : null; } catch { return null; }
    }

    public void Set(long ms) { try { File.WriteAllText(SeenPath, ms.ToString()); } catch { /* تجاهل */ } }
}

public sealed class SystemClock : IClock { public long NowMs => DateTimeOffset.UtcNow.ToUnixTimeMilliseconds(); }
