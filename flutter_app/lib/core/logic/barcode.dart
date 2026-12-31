// الباركود: رقم التدقيق + الكود الداخلي + فلتر التكرار + قارئ لوحة المفاتيح (مطابق لـ barcode/scan/wedge.ts).

int checkDigit(String body) {
  if (!RegExp(r'^\d+$').hasMatch(body)) throw ArgumentError('الباركود لازم يكون أرقام بس');
  final List<int> d = body.split('').map(int.parse).toList().reversed.toList();
  int sum = 0;
  for (int i = 0; i < d.length; i++) {
    sum += i % 2 == 0 ? d[i] * 3 : d[i];
  }
  return (10 - (sum % 10)) % 10;
}

enum BarcodeKind { ean13, ean8, upca, internal }

BarcodeKind? kindOf(String code) {
  if (!RegExp(r'^\d+$').hasMatch(code)) {
    return RegExp(r'^[A-Za-z0-9\-]{3,40}$').hasMatch(code) ? BarcodeKind.internal : null;
  }
  switch (code.length) {
    case 13:
      return BarcodeKind.ean13;
    case 8:
      return BarcodeKind.ean8;
    case 12:
      return BarcodeKind.upca;
  }
  return null;
}

bool isValidBarcode(String code) {
  final BarcodeKind? k = kindOf(code);
  if (k == null) return false;
  if (k == BarcodeKind.internal) return true;
  return checkDigit(code.substring(0, code.length - 1)) == int.parse(code[code.length - 1]);
}

String makeInternalEan13(int storeNo, int seq) {
  final String body = '2${storeNo.toString().padLeft(4, '0')}${seq.toString().padLeft(7, '0')}';
  return '$body${checkDigit(body)}';
}

// ---- scan debounce ----
class ScanState {
  const ScanState([this.lastCode = '', this.lastAt = 0]);
  final String lastCode;
  final int lastAt;
}

class ScanDecision {
  const ScanDecision(this.ok, this.next, [this.reason]);
  final bool ok;
  final String? reason;
  final ScanState next;
}

ScanDecision acceptScan(ScanState st, String code, int nowMs, {int debounceMs = 1200, bool multiItemRapid = false}) {
  final String c = code.trim();
  if (c.isEmpty) return ScanDecision(false, st, 'empty');
  final int window = multiItemRapid ? debounceMs ~/ 2 : debounceMs;
  if (c == st.lastCode && nowMs - st.lastAt < window) return ScanDecision(false, st, 'duplicate');
  return ScanDecision(true, ScanState(c, nowMs));
}

// ---- keyboard wedge ----
class WedgeState {
  const WedgeState([this.buf = '', this.last = 0, this.fast = 0]);
  final String buf;
  final int last;
  final int fast;
}

class WedgeStep {
  const WedgeStep(this.next, [this.code]);
  final WedgeState next;
  final String? code;
}

WedgeStep wedgeKey(WedgeState s, String key, int tMs, {int maxGapMs = 50, int minLen = 4}) {
  if (key == 'Enter') {
    final bool ok = s.buf.length >= minLen && s.fast >= s.buf.length - 1;
    return WedgeStep(const WedgeState(), ok ? s.buf : null);
  }
  if (key.runes.length != 1) return WedgeStep(s);
  final int gap = s.buf.isNotEmpty ? tMs - s.last : 0;
  if (s.buf.isNotEmpty && gap > maxGapMs) return WedgeStep(WedgeState(key, tMs, 0));
  return WedgeStep(WedgeState(s.buf + key, tMs, s.buf.isNotEmpty ? s.fast + 1 : 0));
}
