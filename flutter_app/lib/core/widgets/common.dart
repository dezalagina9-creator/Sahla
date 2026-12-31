import 'package:flutter/material.dart';

import 'package:sahla/core/localization/app_localizations.dart';
import 'package:sahla/core/theme/app_theme.dart';

String ymd(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

String todayYmd() => ymd(DateTime.now());

/// زر اختيار تاريخ بصيغة yyyy-MM-dd.
class DateField extends StatelessWidget {
  const DateField({super.key, required this.label, required this.value, required this.onChanged, this.allowEmpty = false});
  final String label;
  final String value;
  final ValueChanged<String> onChanged;
  final bool allowEmpty;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () async {
        final init = DateTime.tryParse(value) ?? DateTime.now();
        final d = await showDatePicker(
          context: context,
          initialDate: init,
          firstDate: DateTime(2000),
          lastDate: DateTime(2100),
        );
        if (d != null) onChanged(ymd(d));
      },
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: label,
          prefixIcon: const Icon(Icons.event),
          suffixIcon: allowEmpty && value.isNotEmpty
              ? IconButton(icon: const Icon(Icons.clear), onPressed: () => onChanged(''))
              : null,
        ),
        child: Text(value.isEmpty ? '—' : value, textDirection: TextDirection.ltr),
      ),
    );
  }
}

/// شريط رسالة سريع (نجاح/خطأ).
void toast(BuildContext context, String msg, {bool error = false}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Text(msg),
      backgroundColor: error ? SahlaColors.danger : null,
    ));
}

/// بطاقة قسم بعنوان.
class SectionCard extends StatelessWidget {
  const SectionCard({super.key, required this.title, required this.child, this.subtitle});
  final String title;
  final String? subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 14),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: Theme.of(context).dividerTheme.color ?? SahlaColors.line),
      ),
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
          Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          if (subtitle != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(subtitle!, style: TextStyle(color: Theme.of(context).colorScheme.onSurface.withValues(alpha: .6))),
            ),
          const SizedBox(height: 12),
          child,
        ]),
      ),
    );
  }
}

/// جدول بيانات بيتمرّر أفقيًا على الشاشات الصغيرة.
class DataGrid extends StatelessWidget {
  const DataGrid({super.key, required this.columns, required this.rows, this.footer, this.empty});
  final List<String> columns;
  final List<List<Widget>> rows;
  final List<Widget>? footer;
  final String? empty;

  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) return Padding(padding: const EdgeInsets.all(8), child: Text(empty ?? context.tr('مفيش بيانات')));
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: DataTable(
        headingRowHeight: 44,
        dataRowMinHeight: 40,
        dataRowMaxHeight: 56,
        columnSpacing: 22,
        columns: <DataColumn>[for (final c in columns) DataColumn(label: Text(c, style: const TextStyle(fontWeight: FontWeight.w700)))],
        rows: <DataRow>[
          for (final r in rows) DataRow(cells: <DataCell>[for (final c in r) DataCell(c)]),
          if (footer != null)
            DataRow(color: WidgetStatePropertyAll<Color>(Theme.of(context).colorScheme.primary.withValues(alpha: .08)),
                cells: <DataCell>[for (final c in footer!) DataCell(c)]),
        ],
      ),
    );
  }
}

Widget num2(String s) => Text(s, textDirection: TextDirection.ltr);
