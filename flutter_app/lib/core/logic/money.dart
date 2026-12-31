// كل الفلوس أعداد صحيحة بالقروش (minor units). مفيش كسور عشرية في الحسابات. (مطابق لـ src/core/money.ts)

typedef Minor = int;

/// تقريب زي JavaScript Math.round (نص لفوق) عشان النتايج تطابق الويب حتى مع السالب.
int jsRound(double x) => (x + 0.5).floor();

Minor toMinor(Object? v) {
  final n = v is num ? v.toDouble() : double.tryParse(_latin('$v').trim());
  if (n == null || n.isNaN || n.isInfinite) return 0;
  return jsRound(n * 100);
}

double fromMinor(Minor m) => m / 100;

String fmt(Minor m, [String cur = 'ج.م']) => '${(m / 100).toStringAsFixed(2)} $cur';

/// نسبة % على مبلغ، بتقريب لأقرب قرش.
Minor pct(Minor amount, double rate) => jsRound(amount * rate / 100);

/// قسمة مبلغ على أجزاء من غير ما يضيع قرش (الباقي بيتوزع على الأولانيين).
List<Minor> split(Minor amount, int parts) {
  final base = (amount / parts).floor();
  final rem = amount - base * parts;
  return List<Minor>.generate(parts, (int i) => base + (i < rem ? 1 : 0));
}

String _latin(String s) {
  final b = StringBuffer();
  for (final r in s.runes) {
    if (r >= 0x0660 && r <= 0x0669) {
      b.write(r - 0x0660);
    } else if (r >= 0x06F0 && r <= 0x06F9) {
      b.write(r - 0x06F0);
    } else if (r == 0x066B) {
      b.write('.');
    } else if (r == 0x066C || r == 0x002C) {
      continue;
    } else {
      b.writeCharCode(r);
    }
  }
  return b.toString();
}

/// إدخال مبلغ من حقل نص (أرقام عربي، فواصل) ← قروش. الصفر/السالب/غير الصالح ← 0 (زي minor() في شاشة المحاسبة).
Minor parseMoneyInput(String value) {
  final n = double.tryParse(_latin(value).trim());
  return n != null && n.isFinite && n > 0 ? jsRound(n * 100) : 0;
}
