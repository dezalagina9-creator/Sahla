// أوامر ESC/POS الأساسية (مطابق لـ src/core/escpos.ts). العربي بيتحول لصورة raster قبل الإرسال.
import 'dart:convert';
import 'dart:typed_data';

const int _esc = 0x1b, _gs = 0x1d;

class EscPos {
  final List<int> _b = <int>[];

  EscPos init() {
    _b.addAll(<int>[_esc, 0x40]);
    return this;
  }

  EscPos align(String a) {
    _b.addAll(<int>[_esc, 0x61, a == 'l' ? 0 : (a == 'c' ? 1 : 2)]);
    return this;
  }

  EscPos bold(bool on) {
    _b.addAll(<int>[_esc, 0x45, on ? 1 : 0]);
    return this;
  }

  EscPos size(int w, int h) {
    _b.addAll(<int>[_gs, 0x21, ((w - 1) << 4) | (h - 1)]);
    return this;
  }

  EscPos text(String s) {
    for (final int c in s.runes) {
      _b.add(c < 128 ? c : 0x3f);
    }
    return this;
  }

  EscPos line([String s = '']) => text(s).feed(1);

  EscPos feed(int n) {
    for (int i = 0; i < n; i++) {
      _b.add(0x0a);
    }
    return this;
  }

  EscPos cut() {
    _b.addAll(<int>[_gs, 0x56, 0x42, 0x00]);
    return this;
  }

  /// فتح درج النقدية (دبوس 2)
  EscPos drawer() {
    _b.addAll(<int>[_esc, 0x70, 0x00, 0x19, 0xfa]);
    return this;
  }

  EscPos qr(String data, [int moduleSize = 6]) {
    final List<int> d = utf8.encode(data);
    final int n = d.length + 3;
    _b.addAll(<int>[_gs, 0x28, 0x6b, 4, 0, 0x31, 0x41, 0x32, 0]);
    _b.addAll(<int>[_gs, 0x28, 0x6b, 3, 0, 0x31, 0x43, moduleSize]);
    _b.addAll(<int>[_gs, 0x28, 0x6b, 3, 0, 0x31, 0x45, 0x31]);
    _b.addAll(<int>[_gs, 0x28, 0x6b, n & 255, n >> 8, 0x31, 0x50, 0x30, ...d]);
    _b.addAll(<int>[_gs, 0x28, 0x6b, 3, 0, 0x31, 0x51, 0x30]);
    return this;
  }

  /// صورة أحادية 1 بت/بكسل (عرض مضاعف 8)
  EscPos raster(Uint8List bits, int widthPx, int heightPx) {
    final int bw = (widthPx + 7) ~/ 8;
    _b.addAll(<int>[_gs, 0x76, 0x30, 0, bw & 255, bw >> 8, heightPx & 255, heightPx >> 8]);
    _b.addAll(bits);
    return this;
  }

  Uint8List bytes() => Uint8List.fromList(_b);
}

/// RGBA → bits (أسود لو السطوع < 128 والشفافية > 40)
Uint8List rgbaToBits(List<int> rgba, int w, int h) {
  final int bw = (w + 7) ~/ 8;
  final Uint8List out = Uint8List(bw * h);
  for (int y = 0; y < h; y++) {
    for (int x = 0; x < w; x++) {
      final int i = (y * w + x) * 4;
      final double lum = 0.3 * rgba[i] + 0.59 * rgba[i + 1] + 0.11 * rgba[i + 2];
      if (lum < 128 && rgba[i + 3] > 40) out[y * bw + (x >> 3)] |= 0x80 >> (x & 7);
    }
  }
  return out;
}
