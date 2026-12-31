// ملصقات الباركود ZPL / TSPL (مطابق لـ src/core/labels.ts).
import 'money.dart';

class LabelSpec {
  const LabelSpec(this.widthMm, this.heightMm, [this.dpi = 203]);
  final double widthMm, heightMm;
  final int dpi;
}

class LabelData {
  const LabelData({required this.name, required this.price, required this.barcode, this.sku, this.currency = 'EGP'});
  final String name, barcode, currency;
  final Minor price;
  final String? sku;
}

int _dots(double mm, int dpi) => jsRound(mm / 25.4 * dpi);
String _price(Minor m, String c) => '${(m / 100).toStringAsFixed(2)} $c';
String _clean(String s) => s.replaceAll(RegExp(r'[\^~\\]'), ' ');
bool _ean13(String b) => b.length == 13 && RegExp(r'^\d+$').hasMatch(b);
String _n(num v) => v is int ? '$v' : (v == v.roundToDouble() ? '${v.round()}' : '$v');

String zpl(LabelSpec s, LabelData d, [int copies = 1]) {
  final int w = _dots(s.widthMm, s.dpi), h = _dots(s.heightMm, s.dpi);
  final int bh = jsRound(h * 0.35);
  final String bc = _ean13(d.barcode)
      ? '^BEN,$bh,Y,N^FD${d.barcode.substring(0, 12)}^FS'
      : '^BCN,$bh,Y,N,N^FD${_clean(d.barcode)}^FS';
  final int f16 = jsRound(h * 0.16), f20 = jsRound(h * 0.2);
  return '^XA^PW$w^LL$h^CI28^FO10,8^A0N,$f16,$f16^FB${w - 20},2,0,L^FD${_clean(d.name)}^FS'
      '^FO10,${jsRound(h * 0.3)}^A0N,$f20,$f20^FD${_price(d.price, d.currency)}^FS'
      '^FO10,${jsRound(h * 0.52)}$bc^PQ$copies^XZ';
}

String tspl(LabelSpec s, LabelData d, [int copies = 1]) {
  final String type = _ean13(d.barcode) ? 'EAN13' : '128';
  return <String>[
    'SIZE ${_n(s.widthMm)} mm,${_n(s.heightMm)} mm',
    'GAP 2 mm,0',
    'DIRECTION 1',
    'CLS',
    'TEXT 10,8,"3",0,1,1,"${_clean(d.name).replaceAll('"', "'")}"',
    'TEXT 10,40,"4",0,1,1,"${_price(d.price, d.currency)}"',
    'BARCODE 10,80,"$type",${jsRound(s.heightMm * 3.5)},1,0,2,2,"${d.barcode}"',
    'PRINT $copies',
  ].join('\r\n') + '\r\n';
}

const List<LabelSpec> kLabelSizes = <LabelSpec>[
  LabelSpec(38, 25),
  LabelSpec(40, 30),
  LabelSpec(50, 30),
  LabelSpec(50, 40),
  LabelSpec(40, 20),
];
