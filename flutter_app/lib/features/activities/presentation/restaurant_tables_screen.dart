// الطاولات و QR (مطابق لـ Tables في Restaurant.tsx). QR دعوة الزائر: NVO1|كود الشركة|توكن الطاولة.
import 'dart:async';

import 'package:barcode/barcode.dart' as bc;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import 'package:sahla/core/localization/app_localizations.dart';
import 'package:sahla/core/logic/restaurant.dart';
import 'package:sahla/core/widgets/common.dart';
import 'package:sahla/features/activities/data/activity_repository.dart';
import 'package:sahla/features/activities/presentation/act_common.dart';
import 'package:sahla/features/auth/domain/session_context.dart';
import 'package:sahla/features/auth/presentation/auth_controller.dart';

class RestaurantTablesScreen extends ConsumerStatefulWidget {
  const RestaurantTablesScreen({super.key});
  @override
  ConsumerState<RestaurantTablesScreen> createState() => _S();
}

class _S extends ConsumerState<RestaurantTablesScreen> with ActState<RestaurantTablesScreen> {
  late final ActivityRepository _repo;
  late final SessionContext _ctx;
  List<Map<String, dynamic>> _tb = <Map<String, dynamic>>[];
  final TextEditingController _label = TextEditingController(), _count = TextEditingController(text: '1');
  String _branch = '';

  @override
  void initState() {
    super.initState();
    _repo = ref.read(activityRepositoryProvider);
    _ctx = ref.read(sessionContextProvider)!;
    _branch = _ctx.branches.firstOrNull?.id ?? '';
    unawaited(_load());
  }

  @override
  void dispose() {
    _label.dispose();
    _count.dispose();
    super.dispose();
  }

  Future<void> _load() => guard(() async {
        final List<Map<String, dynamic>> t = await _repo.tables();
        if (mounted) setState(() => _tb = t);
      });

  Future<void> _add() async {
    final int n = (int.tryParse(_count.text) ?? 1).clamp(1, 60);
    final String? br = _branch.isNotEmpty ? _branch : _ctx.branches.firstOrNull?.id;
    if (_ctx.branches.length > 1 && br == null) return say(context.tr('اختار الفرع الذي تتبعه الطاولات الجديدة.'), error: true);
    final String l = _label.text.trim();
    final List<Map<String, dynamic>> rows = <Map<String, dynamic>>[
      for (int i = 0; i < n; i++) <String, dynamic>{'tenant_id': _ctx.profile.tenantId, 'branch_id': br, 'label': n == 1 ? l : '${l.isEmpty ? 'T' : l}${i + 1}'}
    ];
    _label.clear();
    if (await guard(() => _repo.addTables(rows))) await _load();
  }

  Future<void> _printAll() async {
    final String code = _ctx.tenantCode ?? '';
    final pw.Font reg = pw.Font.ttf(await rootBundle.load('assets/fonts/IBMPlexSansArabic-Regular.ttf'));
    final pw.Font bold = pw.Font.ttf(await rootBundle.load('assets/fonts/IBMPlexSansArabic-Bold.ttf'));
    final pw.Document doc = pw.Document();
    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      textDirection: pw.TextDirection.rtl,
      theme: pw.ThemeData.withFont(base: reg, bold: bold),
      build: (pw.Context c) => <pw.Widget>[
        pw.Wrap(spacing: 14, runSpacing: 14, children: <pw.Widget>[
          for (final Map<String, dynamic> x in _tb)
            pw.Container(
              width: 160,
              padding: const pw.EdgeInsets.all(8),
              decoration: pw.BoxDecoration(border: pw.Border.all(color: PdfColors.grey600)),
              child: pw.Column(children: <pw.Widget>[
                pw.BarcodeWidget(barcode: bc.Barcode.qrCode(), data: guestCode(code, '${x['token']}'), width: 120, height: 120),
                pw.SizedBox(height: 4),
                pw.Text('${context.tr('طاولة')} ${x['label']}', style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold)),
                pw.Text(context.tr('افتح تطبيق سهلة ← دخول كزائر ← امسح الكود'), style: const pw.TextStyle(fontSize: 8), textAlign: pw.TextAlign.center),
              ]),
            ),
        ]),
      ],
    ));
    await guard(() => Printing.layoutPdf(onLayout: (PdfPageFormat f) async => doc.save(), name: 'tables-qr'));
  }

  @override
  Widget build(BuildContext context) {
    final String code = _ctx.tenantCode ?? '';
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('الطاولات و QR')), actions: <Widget>[if (_tb.isNotEmpty) IconButton(tooltip: context.tr('طباعة كل الـ QR'), icon: const Icon(Icons.print_outlined), onPressed: _printAll)]),
      body: ListView(padding: const EdgeInsets.all(14), children: <Widget>[
        SectionCard(
          title: context.tr('إضافة طاولات'),
          subtitle: context.tr('كل طاولة ليها QR دعوة زائر. العميل يضغط "دخول كزائر" في شاشة الدخول ويمسح QR طاولته، فتفتح له قايمة المطعم ويطلب وهو قاعد، وبعد 30 دقيقة يخرج لوحده.'),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
            labeledField(_label, context.tr('اسم/رقم الطاولة أو البادئة (مثال: T)')),
            labeledField(_count, context.tr('العدد'), num: true),
            if (_ctx.branches.length > 1) dropdown<String>(context, label: context.tr('الفرع'), value: _branch, items: <DropdownMenuItem<String>>[for (final Branch b in _ctx.branches) DropdownMenuItem<String>(value: b.id, child: Text(b.name))], onChanged: (String? v) => setState(() => _branch = v ?? '')),
            FilledButton(onPressed: _add, child: Text(context.tr('إضافة'))),
          ]),
        ),
        Wrap(spacing: 12, runSpacing: 12, children: <Widget>[
          for (final Map<String, dynamic> x in _tb)
            SizedBox(
              width: 180,
              child: Card(
                elevation: 0,
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Column(children: <Widget>[
                    QrBox(guestCode(code, '${x['token']}'), size: 140),
                    Text('${context.tr('طاولة')} ${x['label']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                    Text(_ctx.branches.where((Branch b) => b.id == x['branch_id']).map((Branch b) => b.name).firstOrNull ?? context.tr('بدون فرع'), style: Theme.of(context).textTheme.bodySmall),
                    TextButton(style: TextButton.styleFrom(foregroundColor: Colors.red), onPressed: () async {
                      if (await confirm('حذف ${x['label']}؟') && await guard(() => _repo.deleteTable('${x['id']}'))) await _load();
                    }, child: Text(context.tr('حذف'))),
                  ]),
                ),
              ),
            ),
        ]),
      ]),
    );
  }
}
