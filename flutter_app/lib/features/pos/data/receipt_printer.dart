// طباعة الفواتير والملصقات: PDF (طابعة النظام/ويندوز) + ESC/POS خام (بلوتوث/شبكة) + ملصقات TSPL/ZPL.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:barcode/barcode.dart' as bc;
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:print_bluetooth_thermal/print_bluetooth_thermal.dart';
import 'package:printing/printing.dart';

import 'package:sahla/core/logic/barcode.dart';
import 'package:sahla/core/logic/escpos.dart';
import 'package:sahla/core/logic/labels.dart';
import 'package:sahla/features/pos/data/hw_settings.dart';
import 'package:sahla/features/pos/domain/receipt_data.dart';

bool get _mobile => Platform.isAndroid || Platform.isIOS;

class PrintException implements Exception {
  PrintException(this.message);
  final String message;
  @override
  String toString() => message;
}

// ====================================================================== PDF
Future<pw.Font> _font(String weight) async => pw.Font.ttf(await rootBundle.load('assets/fonts/IBMPlexSansArabic-$weight.ttf'));

/// فاتورة PDF بعرض الرول (58/80 مم) والارتفاع حسب المحتوى، مع QR لإعادة الطباعة.
Future<Uint8List> receiptPdf(ReceiptData r, int widthMm) async {
  final pw.Font reg = await _font('Regular'), bold = await _font('Bold');
  final PdfPageFormat fmt = PdfPageFormat(widthMm * PdfPageFormat.mm, double.infinity, marginAll: 2 * PdfPageFormat.mm);
  final pw.Document doc = pw.Document(theme: pw.ThemeData.withFont(base: reg, bold: bold));
  final List<ReceiptRow> rows = receiptLines(r);
  doc.addPage(pw.Page(
    pageFormat: fmt,
    textDirection: pw.TextDirection.rtl,
    build: (pw.Context c) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: <pw.Widget>[
      for (final ReceiptRow x in rows)
        pw.Text(
          x.t,
          textAlign: x.c ? pw.TextAlign.center : pw.TextAlign.right,
          style: pw.TextStyle(fontSize: x.big ? 13 : 9.5, fontWeight: x.b ? pw.FontWeight.bold : pw.FontWeight.normal),
        ),
      pw.SizedBox(height: 6),
      pw.Center(child: pw.BarcodeWidget(barcode: bc.Barcode.qrCode(), data: invoiceBarcodeValue(r.invoiceNo), width: 70, height: 70)),
      pw.SizedBox(height: 2),
      pw.Text('باركود الفاتورة — لإعادة الطباعة فقط', textAlign: pw.TextAlign.center, style: const pw.TextStyle(fontSize: 7)),
    ]),
  ));
  return doc.save();
}

// ================================================================= ESC/POS
/// يرسم الفاتورة (عربي RTL) بصورة بمحرك فلاتر ثم يحوّلها لـ raster ESC/POS + QR + قص + فتح الدرج.
Future<Uint8List> receiptEscPos(ReceiptData r, int widthMm, bool drawer) async {
  final int w = widthMm == 80 ? 576 : 384;
  final List<ReceiptRow> rows = receiptLines(r);
  final ui.PictureRecorder rec = ui.PictureRecorder();
  final ui.Canvas cv = ui.Canvas(rec);
  double y = 8;
  final List<TextPainter> painters = <TextPainter>[];
  for (final ReceiptRow x in rows) {
    final TextPainter tp = TextPainter(
      text: TextSpan(
        text: x.t,
        style: TextStyle(color: const Color(0xFF000000), fontFamily: 'IBMPlexSansArabic', fontSize: x.big ? 28 : 22, fontWeight: x.b ? FontWeight.w700 : FontWeight.w400),
      ),
      textDirection: TextDirection.rtl,
      textAlign: x.c ? TextAlign.center : TextAlign.right,
    )..layout(minWidth: w - 12.0, maxWidth: w - 12.0);
    painters.add(tp);
  }
  final double h = painters.fold<double>(16, (double s, TextPainter p) => s + p.height + 4);
  cv.drawRect(ui.Rect.fromLTWH(0, 0, w.toDouble(), h), ui.Paint()..color = const Color(0xFFFFFFFF));
  for (final TextPainter p in painters) {
    p.paint(cv, ui.Offset(6, y));
    y += p.height + 4;
  }
  final ui.Image img = await rec.endRecording().toImage(w, h.ceil());
  final ByteData? bd = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
  if (bd == null) throw PrintException('تعذر تجهيز صورة الفاتورة');
  final Uint8List bits = rgbaToBits(bd.buffer.asUint8List(), w, h.ceil());
  final EscPos e = EscPos().init().align('c').raster(bits, w, h.ceil()).feed(1).qr(invoiceBarcodeValue(r.invoiceNo), 6).feed(3);
  if (drawer) e.drawer();
  return e.cut().bytes();
}

// ================================================================ transports
/// إرسال بايتات خام للطابعة حسب الاتصال المختار (بلوتوث / شبكة TCP 9100).
Future<void> sendRaw(HwSettings hw, List<int> bytes) async {
  switch (hw.link) {
    case PrinterLink.network:
      if (hw.netHost.trim().isEmpty) throw PrintException('اكتب عنوان IP للطابعة في إعدادات الأجهزة');
      final Socket s = await Socket.connect(hw.netHost.trim(), hw.netPort, timeout: const Duration(seconds: 6));
      try {
        s.add(bytes);
        await s.flush();
      } finally {
        await s.close();
      }
    case PrinterLink.bluetooth:
      if (!_mobile) throw PrintException('البلوتوث للطابعات متاح على الموبايل. على ويندوز استخدم طابعة النظام أو الشبكة.');
      if (hw.btAddress.isEmpty) throw PrintException('اختار طابعة البلوتوث من إعدادات الأجهزة');
      if (!await PrintBluetoothThermal.connectionStatus) {
        final bool ok = await PrintBluetoothThermal.connect(macPrinterAddress: hw.btAddress);
        if (!ok) throw PrintException('تعذر الاتصال بالطابعة ${hw.btName}');
      }
      // الإرسال على دفعات صغيرة عشان بلوتوث الطابعات ما يفقدش بيانات.
      for (int i = 0; i < bytes.length; i += 512) {
        final bool ok = await PrintBluetoothThermal.writeBytes(bytes.sublist(i, i + 512 > bytes.length ? bytes.length : i + 512));
        if (!ok) throw PrintException('فشل الإرسال للطابعة');
        await Future<void>.delayed(const Duration(milliseconds: 15));
      }
    case PrinterLink.system:
      throw PrintException('الاتصال بطابعة النظام بيستخدم PDF مش بايتات خام');
  }
}

Future<List<({String name, String mac})>> pairedBluetooth() async {
  if (!_mobile) return <({String name, String mac})>[];
  final List<BluetoothInfo> l = await PrintBluetoothThermal.pairedBluetooths;
  return l.map((BluetoothInfo b) => (name: b.name, mac: b.macAdress)).toList();
}

// ================================================================ high level
/// طباعة فاتورة: خام (بلوتوث/شبكة) مع فتح الدرج، أو PDF لطابعة النظام. بيرجّع رسالة للمستخدم.
Future<String> printReceipt(HwSettings hw, ReceiptData r, {bool openDrawer = true}) async {
  if (hw.link == PrinterLink.system) {
    final Uint8List pdf = await receiptPdf(r, hw.receiptWidth);
    await Printing.layoutPdf(
      name: r.invoiceNo,
      format: PdfPageFormat(hw.receiptWidth * PdfPageFormat.mm, double.infinity, marginAll: 2 * PdfPageFormat.mm),
      onLayout: (PdfPageFormat _) async => pdf,
    );
    return 'فُتحت نافذة الطباعة';
  }
  final Uint8List bytes = await receiptEscPos(r, hw.receiptWidth, hw.drawer && openDrawer && !r.isReturn);
  await sendRaw(hw, bytes);
  return 'اتطبعت على الطابعة';
}

/// فتح درج النقدية لوحده (بدون فاتورة).
Future<void> kickDrawer(HwSettings hw) async {
  if (hw.link == PrinterLink.system) throw PrintException('فتح الدرج محتاج طابعة بلوتوث أو شبكة');
  await sendRaw(hw, EscPos().init().drawer().bytes());
}

// ================================================================= labels
class LabelJob {
  const LabelJob(this.data, this.copies);
  final LabelData data;
  final int copies;
}

/// ملصقات PDF (طابعة النظام): ملصق في كل صفحة بمقاس الملصق، والباركود يتولّد حسب النوع.
Future<Uint8List> labelsPdf(LabelSpec spec, List<LabelJob> jobs) async {
  final pw.Font reg = await _font('Regular'), bold = await _font('Bold');
  final pw.Document doc = pw.Document(theme: pw.ThemeData.withFont(base: reg, bold: bold));
  final PdfPageFormat fmt = PdfPageFormat(spec.widthMm * PdfPageFormat.mm, spec.heightMm * PdfPageFormat.mm, marginAll: 1.5 * PdfPageFormat.mm);
  for (final LabelJob j in jobs) {
    final BarcodeKind? k = kindOf(j.data.barcode);
    final bc.Barcode type = switch (k) {
      BarcodeKind.ean13 => bc.Barcode.ean13(),
      BarcodeKind.ean8 => bc.Barcode.ean8(),
      BarcodeKind.upca => bc.Barcode.upcA(),
      _ => bc.Barcode.code128(),
    };
    for (int i = 0; i < j.copies; i++) {
      doc.addPage(pw.Page(
        pageFormat: fmt,
        textDirection: pw.TextDirection.rtl,
        build: (pw.Context c) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: <pw.Widget>[
          pw.Text(j.data.name, maxLines: 2, textAlign: pw.TextAlign.center, style: const pw.TextStyle(fontSize: 8)),
          pw.Text('${(j.data.price / 100).toStringAsFixed(2)} ${j.data.currency}',
              textAlign: pw.TextAlign.center, style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold)),
          pw.Expanded(child: pw.BarcodeWidget(barcode: type, data: j.data.barcode, drawText: true, textStyle: const pw.TextStyle(fontSize: 6))),
        ]),
      ));
    }
  }
  return doc.save();
}

/// طباعة الملصقات: لغة الطابعة (TSPL/ZPL) خام لو بلوتوث/شبكة، وإلا PDF لطابعة النظام.
Future<String> printLabels(HwSettings hw, LabelSpec spec, List<LabelJob> jobs) async {
  if (jobs.isEmpty) throw PrintException('مفيش ملصقات للطباعة');
  if (hw.link == PrinterLink.system) {
    final Uint8List pdf = await labelsPdf(spec, jobs);
    await Printing.layoutPdf(
      name: 'labels',
      format: PdfPageFormat(spec.widthMm * PdfPageFormat.mm, spec.heightMm * PdfPageFormat.mm),
      onLayout: (PdfPageFormat _) async => pdf,
    );
    return 'فُتحت نافذة طباعة الملصقات';
  }
  final String raw = jobs.map((LabelJob j) => hw.labelLang == 'ZPL' ? zpl(spec, j.data, j.copies) : tspl(spec, j.data, j.copies)).join();
  // ZPL شغّال بـ ^CI28 (UTF-8)؛ TSPL بيقبل Latin بس فالعربي بيتبدل بـ ?.
  await sendRaw(hw, hw.labelLang == 'ZPL' ? utf8.encode(raw) : raw.codeUnits.map((int c) => c > 255 ? 0x3f : c).toList());
  return 'اتبعتت الملصقات للطابعة';
}
