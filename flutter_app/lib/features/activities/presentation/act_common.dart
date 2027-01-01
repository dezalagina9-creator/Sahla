// أدوات مشتركة لشاشات الأنشطة.
import 'package:flutter/material.dart';
import 'package:barcode_widget/barcode_widget.dart';

import 'package:sahla/core/localization/app_localizations.dart';
import 'package:sahla/core/widgets/common.dart';
import 'package:sahla/features/activities/data/activity_repository.dart';

mixin ActState<T extends StatefulWidget> on State<T> {
  bool busy = false;
  void say(String m, {bool error = false}) {
    if (mounted) toast(context, m, error: error);
  }

  /// بينفّذ عملية ويعرض الخطأ لو حصل. بيرجّع true لو نجحت.
  Future<bool> guard(Future<void> Function() f, {bool lock = false}) async {
    if (lock) setState(() => busy = true);
    try {
      await f();
      return true;
    } catch (e) {
      say(actErr(e), error: true);
      return false;
    } finally {
      if (lock && mounted) setState(() => busy = false);
    }
  }

  Future<bool> confirm(String title, [String? body]) async =>
      await showDialog<bool>(
        context: context,
        builder: (BuildContext c) => AlertDialog(
          title: Text(c.tr(title)),
          content: body == null ? null : Text(c.tr(body)),
          actions: <Widget>[TextButton(onPressed: () => Navigator.pop(c, false), child: Text(c.tr('إلغاء'))), FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(c.tr('تأكيد')))],
        ),
      ) ??
      false;
}

/// QR بسيط من barcode_widget.
class QrBox extends StatelessWidget {
  const QrBox(this.data, {super.key, this.size = 160});
  final String data;
  final double size;
  @override
  Widget build(BuildContext context) => Container(
        color: Colors.white,
        padding: const EdgeInsets.all(6),
        child: BarcodeWidget(barcode: Barcode.qrCode(), data: data, width: size, height: size, drawText: false),
      );
}

Widget labeledField(TextEditingController c, String label, {bool num = false, bool ltr = false, int lines = 1, ValueChanged<String>? onChanged}) => Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: TextField(
        controller: c,
        maxLines: lines,
        onChanged: onChanged,
        textDirection: ltr ? TextDirection.ltr : null,
        keyboardType: num ? const TextInputType.numberWithOptions(decimal: true) : null,
        decoration: InputDecoration(labelText: label, isDense: true),
      ),
    );

Widget dropdown<V>(BuildContext context, {required String label, required V? value, required List<DropdownMenuItem<V>> items, required ValueChanged<V?> onChanged}) => Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: DropdownButtonFormField<V>(isExpanded: true, value: items.any((DropdownMenuItem<V> i) => i.value == value) ? value : null, decoration: InputDecoration(labelText: label, isDense: true), items: items, onChanged: onChanged),
    );

String dateStr(Object? iso) {
  final DateTime? d = DateTime.tryParse('$iso')?.toLocal();
  return d == null ? '—' : '${d.year}/${d.month.toString().padLeft(2, '0')}/${d.day.toString().padLeft(2, '0')}';
}

num numOf(Object? v) => v is num ? v : num.tryParse('$v') ?? 0;
