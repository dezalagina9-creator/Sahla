// شاشة استيراد إكسل/CSV العامة: اختيار ملف ← مطابقة الأعمدة بالاسم ← معاينة الأخطاء ← حفظ (مطابق لـ ExcelImportModal).
import 'dart:convert';

import 'package:excel/excel.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:sahla/core/localization/app_localizations.dart';
import 'package:sahla/core/logic/import_engine.dart';
import 'package:sahla/core/widgets/common.dart';
import 'package:sahla/features/activities/presentation/act_common.dart';
import 'package:sahla/features/hr/data/hr_repository.dart';

ImportSchema? schemaById(String id) => <ImportSchema>[productsSchema, employeesSchema, customersSchema, suppliersSchema, openingBalancesSchema].where((ImportSchema s) => s.id == id).firstOrNull;

Object? _cellValue(CellValue? v) {
  if (v == null) return null;
  if (v is IntCellValue) return v.value;
  if (v is DoubleCellValue) return v.value;
  if (v is BoolCellValue) return v.value;
  if (v is DateCellValue) return '${v.year}-${v.month.toString().padLeft(2, '0')}-${v.day.toString().padLeft(2, '0')}';
  if (v is DateTimeCellValue) return '${v.year}-${v.month.toString().padLeft(2, '0')}-${v.day.toString().padLeft(2, '0')}';
  return v.toString();
}

class ExcelImportScreen extends ConsumerStatefulWidget {
  const ExcelImportScreen({super.key, required this.schemaId});
  final String schemaId;
  @override
  ConsumerState<ExcelImportScreen> createState() => _S();
}

class _S extends ConsumerState<ExcelImportScreen> with ActState<ExcelImportScreen> {
  late final HrRepository _repo;
  late final ImportSchema _schema;
  ImportResult? _res;
  String? _file, _done;

  @override
  void initState() {
    super.initState();
    _repo = ref.read(hrRepositoryProvider)!;
    _schema = schemaById(widget.schemaId)!;
  }

  Future<void> _pick() async {
    final FilePickerResult? r = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: <String>['xlsx', 'csv', 'txt'], withData: true);
    final PlatformFile? f = r?.files.firstOrNull;
    if (f == null || f.bytes == null) return;
    await guard(() async {
      final List<List<Object?>> data;
      if (f.name.toLowerCase().endsWith('.xlsx')) {
        final Excel x = Excel.decodeBytes(f.bytes!);
        final Sheet sh = x.tables.values.first;
        data = <List<Object?>>[for (final List<Data?> row in sh.rows) <Object?>[for (final Data? c in row) _cellValue(c?.value)]];
      } else {
        data = parseCsv(utf8.decode(f.bytes!, allowMalformed: true));
      }
      final Map<String, Set<String>> ex = await _repo.existingFor(_schema.id);
      final ImportResult res = validateImport(data, _schema, ex);
      if (mounted) setState(() {
        _res = res;
        _file = f.name;
        _done = null;
      });
    }, lock: true);
  }

  Future<void> _save() async {
    final ImportResult? r = _res;
    if (r == null || r.valid == 0) return;
    setState(() => busy = true);
    final ImportOutcome o = await _repo.save(_schema.id, r.validRows);
    if (!mounted) return;
    setState(() {
      busy = false;
      _done = o.error ?? 'اتحفظ ${o.inserted} صف.${o.note == null ? '' : '\n${o.note}'}';
      if (o.error == null) _res = null;
    });
    if (o.error != null) say(o.error!, error: true);
  }

  @override
  Widget build(BuildContext context) {
    final ImportResult? r = _res;
    return Scaffold(
      appBar: AppBar(title: Text('${context.tr('استيراد')} ${context.tr(_schema.title)}')),
      body: ListView(padding: const EdgeInsets.all(12), children: <Widget>[
        SectionCard(
          title: context.tr('الخطوات'),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
            Text(context.tr('الأعمدة بتتطابق بالاسم مش بالترتيب. الأعمدة المطلوبة:')),
            Text(_schema.fields.where((ImportField f) => f.required).map((ImportField f) => f.header).join('، '), style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Wrap(spacing: 8, children: <Widget>[
              OutlinedButton.icon(
                  icon: const Icon(Icons.copy),
                  label: Text(context.tr('انسخ نموذج CSV')),
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: templateCsv(_schema)));
                    say('اتنسخ النموذج. الصقه في ملف واحفظه CSV.');
                  }),
              FilledButton.icon(icon: const Icon(Icons.upload_file), label: Text(context.tr('اختار ملف إكسل/CSV')), onPressed: busy ? null : _pick),
            ]),
          ]),
        ),
        if (busy) const LinearProgressIndicator(),
        if (_done != null) Card(color: Colors.green.shade50, child: Padding(padding: const EdgeInsets.all(12), child: Text(_done!))),
        if (r != null) ...<Widget>[
          if (r.missingColumns.isNotEmpty) Card(color: Colors.red.shade50, child: Padding(padding: const EdgeInsets.all(12), child: Text('${context.tr('أعمدة مطلوبة ناقصة')}: ${r.missingColumns.join('، ')}'))),
          if (r.ignoredColumns.isNotEmpty) Padding(padding: const EdgeInsets.all(4), child: Text('${context.tr('أعمدة هتتجاهل')}: ${r.ignoredColumns.join('، ')}', style: const TextStyle(fontSize: 12))),
          if (r.missingColumns.isEmpty) ...<Widget>[
            Text('$_file — ${context.tr('الإجمالي')} ${r.total} · ${context.tr('سليم')} ${r.valid} · ${context.tr('فيه أخطاء')} ${r.invalid}', style: const TextStyle(fontWeight: FontWeight.w700)),
            FilledButton(onPressed: busy || r.valid == 0 ? null : _save, child: Text('${context.tr('حفظ الصفوف السليمة')} (${r.valid})')),
            for (final ParsedRow row in r.rows.where((ParsedRow x) => x.errors.isNotEmpty).take(60))
              Card(child: ListTile(dense: true, title: Text('${context.tr('سطر')} ${row.line}'), subtitle: Text(row.errors.join('\n')))),
          ],
        ],
      ]),
    );
  }
}
