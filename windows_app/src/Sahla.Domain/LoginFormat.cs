using System.Text.RegularExpressions;

namespace Sahla.Domain;

public sealed class LoginFormatException : Exception
{
    public LoginFormatException(string message) : base(message) { }
}

/// تسجيل الدخول باسم مستخدم + كلمة سر (مطابق لـ login.dart). Supabase بيحتاج إيميل، فبنولّد إيميل داخلي ثابت.
public static partial class LoginFormat
{
    [GeneratedRegex("^[a-z0-9._-]{2,30}$")] private static partial Regex UserRe();
    [GeneratedRegex("^[a-z0-9-]{2,20}$")] private static partial Regex CodeRe();
    [GeneratedRegex(@"^\+?[\d\u0660-\u0669\u06F0-\u06F9][\d\u0660-\u0669\u06F0-\u06F9\s\-().]{6,18}$")] private static partial Regex PhoneRe();
    [GeneratedRegex(@"^[^@\s]+@[^@\s]+\.[^@\s]+$")] private static partial Regex EmailRe();
    [GeneratedRegex("^[a-zA-Z0-9._-]{3,30}$")] private static partial Regex UsernameLoginRe();
    [GeneratedRegex(@"^(.+)\.nodeva\.app$")] private static partial Regex DomainRe();

    public static bool LooksLikePhone(string input) => PhoneRe().IsMatch(input.Trim());

    public static string CanonPhone(string input)
    {
        var d = Regex.Replace(Money.Latin(input), @"\D", "");
        if (d.StartsWith("00")) d = d[2..];
        else if (d.StartsWith('0') && d.Length == 11) d = "2" + d;
        if (d.Length < 8 || d.Length > 15) throw new LoginFormatException("رقم التليفون غلط");
        return d;
    }

    public static string PhoneToEmail(string input) => CanonPhone(input) + "@phone.nodeva.app";

    public static string LoginToEmail(string input)
    {
        var s = input.Trim().ToLowerInvariant();
        if (s.Length == 0) throw new LoginFormatException("اكتب اسم المستخدم");
        if (LooksLikePhone(s)) return PhoneToEmail(s);
        if (EmailRe().IsMatch(s)) return s;
        var parts = s.Split('@');
        if (parts.Length > 2) throw new LoginFormatException("صيغة غلط. مثال: ahmed@mall1");
        var u = parts[0];
        if (!UserRe().IsMatch(u)) throw new LoginFormatException("اسم المستخدم حروف إنجليزي وأرقام فقط");
        if (parts.Length == 1) return u + "@platform.nodeva.app";
        var code = parts[1];
        if (!CodeRe().IsMatch(code)) throw new LoginFormatException("كود الشركة غلط");
        return u + "@" + code + ".nodeva.app";
    }

    public static string UsernameFromEmail(string email)
    {
        var i = email.IndexOf('@');
        var u = i < 0 ? email : email[..i];
        var d = i < 0 ? "" : email[(i + 1)..];
        if (d == "phone.nodeva.app") return "+" + u;
        var m = DomainRe().Match(d);
        return m.Success && m.Groups[1].Value != "platform" ? u + "@" + m.Groups[1].Value : u;
    }

    /// اسم مستخدم مش رقم تليفون (3-30 حرف).
    public static bool IsUsernameLogin(string login)
    {
        var x = login.Trim();
        return UsernameLoginRe().IsMatch(x) && !LooksLikePhone(x);
    }
}
