using System.Globalization;
using System.Text;

namespace Sahla.Domain;

/// كل الفلوس أعداد صحيحة بالقروش (minor units). مطابق لـ money.dart / money.ts.
public static class Money
{
    /// تقريب زي JavaScript Math.round (نص لفوق) عشان النتايج تطابق الموبايل والويب القديم.
    public static long JsRound(double x) => (long)Math.Floor(x + 0.5);

    public static long ToMinor(object? v)
    {
        double n;
        switch (v)
        {
            case null: return 0;
            case double d: n = d; break;
            case decimal m: n = (double)m; break;
            case int i: n = i; break;
            case long l: n = l; break;
            default:
                if (!double.TryParse(Latin(v.ToString() ?? "").Trim(), NumberStyles.Float, CultureInfo.InvariantCulture, out n)) return 0;
                break;
        }
        if (double.IsNaN(n) || double.IsInfinity(n)) return 0;
        return JsRound(n * 100);
    }

    public static double FromMinor(long m) => m / 100.0;

    public static string Fmt(long m, string cur = "ج.م") => (m / 100.0).ToString("0.00", CultureInfo.InvariantCulture) + " " + cur;

    /// نسبة % على مبلغ بتقريب لأقرب قرش.
    public static long Pct(long amount, double rate) => JsRound(amount * rate / 100);

    /// قسمة مبلغ على أجزاء من غير ما يضيع قرش (الباقي بيتوزع على الأولانيين).
    public static long[] Split(long amount, int parts)
    {
        var bs = (long)Math.Floor(amount / (double)parts);
        var rem = amount - bs * parts;
        var r = new long[parts];
        for (var i = 0; i < parts; i++) r[i] = bs + (i < rem ? 1 : 0);
        return r;
    }

    public static string Latin(string s)
    {
        var b = new StringBuilder();
        foreach (var ch in s)
        {
            if (ch >= '\u0660' && ch <= '\u0669') b.Append((char)('0' + (ch - '\u0660')));
            else if (ch >= '\u06F0' && ch <= '\u06F9') b.Append((char)('0' + (ch - '\u06F0')));
            else if (ch == '\u066B') b.Append('.');
            else if (ch == '\u066C' || ch == ',') continue;
            else b.Append(ch);
        }
        return b.ToString();
    }
}
