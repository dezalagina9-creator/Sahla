// الأجهزة والطابعات (مطابق لـ src/ui/Hardware.tsx): اتصال الطابعة (النظام/بلوتوث/شبكة)، الورق، الملصقات، اختبار القارئ.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:sahla/core/localization/app_localizations.dart';
import 'package:sahla/core/logic/labels.dart';
import 'package:sahla/core/logic/pos_models.dart';
import 'package:sahla/core/logic/payments.dart';
import 'package:sahla/core/widgets/common.dart';
import 'package:sahla/features/pos/data/hw_settings.dart';
import 'package:sahla/features/pos/data/receipt_printer.dart';
import 'package:sahla/features/pos/domain/receipt_data.dart';
import 'package:sahla/features/pos/presentation/widgets/camera_scanner.dart';
import 'package:sahla/features/pos/presentation/widgets/wedge_listener.dart';

class HardwareScreen extends ConsumerStatefulWidget {
  const HardwareScreen({super.key});
  @override
  ConsumerState<HardwareScreen> createState() => _HardwareScreenState();
}

class _HardwareScreenState extends ConsumerState<HardwareScreen> {
  String _last = '';
  List<({String name, String mac})> _bt = <({String name, String mac})>[];
  late final TextEditingController _store, _footer, _host, _port, _w, _h;

  @override
  void initState() {
    super.initState();
    final HwSettings s = ref.read(hwProvider);
    _store = TextEditingController(text: s.storeName);
    _footer = TextEditingController(text: s.footer);
    _host = TextEditingController(text: s.netHost);
    _port = TextEditingController(text: '${s.netPort}');
    _w = TextEditingController(text: '${s.labelW}');
    _h = TextEditingController(text: '${s.labelH}');
  }

  @override
  void dispose() {
    for (final TextEditingController c in <TextEditingController>[_store, _footer, _host, _port, _w, _h]) {
      c.dispose();
    }
    super.dispose();
  }

  void _upd(HwSettings s) => ref.read(hwProvider.notifier).save(s);

  ReceiptData get _sample => ReceiptData(
        store: 'اختبار الطباعة',
        branch: 'الفرع',
        invoiceNo: 'TEST-0001',
        at: DateTime.now().toString().substring(0, 16),
        cashier: 'اختبار',
        lines: const <CartLine>[CartLine(productId: 'x', name: 'صنف تجريبي', qty: 2, unitPrice: 1250, taxRate: 14)],
        totals: const Totals(subtotal: 2500, discount: 0, tax: 307, total: 2500),
        payments: const <Payment>[Payment(PayMethod.cash, 3000)],
        change: 500,
        isReturn: false,
        footer: 'شكراً لزيارتكم',
        currency: 'ج.م',
      );

  Future<void> _run(Future<String?> Function() f) async {
    try {
      final String? m = await f();
      if (m != null && mounted) toast(context, context.tr(m));
    } catch (e) {
      if (mounted) toast(context, '$e'.replaceFirst('Exception: ', ''), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final HwSettings s = ref.watch(hwProvider);
    return WedgeListener(
      onCode: (String c) => setState(() => _last = c),
      child: Scaffold(
        appBar: AppBar(title: Text(context.tr('الأجهزة والطابعات'))),
        body: ListView(padding: const EdgeInsets.all(14), children: <Widget>[
          SectionCard(
            title: context.tr('قارئ الباركود'),
            subtitle: context.tr('قارئات USB وبلوتوث (اللي بتشتغل كلوحة مفاتيح) بتتعرّف تلقائي: امسح في شاشة الكاشير من غير ما تضغط على أي خانة.'),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
              Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: <Widget>[
                if (cameraScanSupported) OutlinedButton.icon(icon: const Icon(Icons.camera_alt), label: Text(context.tr('اختبار الكاميرا')), onPressed: () => showCameraScanner(context, (String c) => setState(() => _last = c))),
                if (_last.isNotEmpty) Chip(label: Text('${context.tr('آخر قراءة')}: $_last', textDirection: TextDirection.ltr)),
              ]),
              SwitchListTile(contentPadding: EdgeInsets.zero, title: Text(context.tr('وضع المنتجات المتتالية (سير متحرك)')), value: s.multiItemRapid, onChanged: (bool v) => _upd(s.copyWith(multiItemRapid: v))),
              Row(children: <Widget>[
                Expanded(child: Text('${context.tr('منع تكرار المسح')}: ${s.debounceMs} ms')),
                Expanded(child: Slider(min: 200, max: 3000, divisions: 28, value: s.debounceMs.toDouble().clamp(200, 3000), onChanged: (double v) => _upd(s.copyWith(debounceMs: v.round())))),
              ]),
            ]),
          ),
          SectionCard(
            title: context.tr('الطابعة'),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
              SegmentedButton<PrinterLink>(
                segments: <ButtonSegment<PrinterLink>>[
                  ButtonSegment<PrinterLink>(value: PrinterLink.system, label: Text(context.tr('طابعة النظام')), icon: const Icon(Icons.print)),
                  ButtonSegment<PrinterLink>(value: PrinterLink.bluetooth, label: Text(context.tr('بلوتوث')), icon: const Icon(Icons.bluetooth)),
                  ButtonSegment<PrinterLink>(value: PrinterLink.network, label: Text(context.tr('شبكة')), icon: const Icon(Icons.lan)),
                ],
                selected: <PrinterLink>{s.link},
                onSelectionChanged: (Set<PrinterLink> v) => _upd(s.copyWith(link: v.first)),
              ),
              const SizedBox(height: 10),
              if (s.link == PrinterLink.bluetooth) ...<Widget>[
                Row(children: <Widget>[
                  Expanded(child: Text(s.btName.isEmpty ? context.tr('لسه ما اخترتش طابعة') : '${context.tr('المختارة')}: ${s.btName}')),
                  OutlinedButton(
                    onPressed: () => _run(() async {
                      final l = await pairedBluetooth();
                      if (mounted) setState(() => _bt = l);
                      return l.isEmpty ? 'مفيش طابعات مقترنة. اقرنها من إعدادات البلوتوث الأول.' : null;
                    }),
                    child: Text(context.tr('بحث في المقترنة')),
                  ),
                ]),
                for (final ({String name, String mac}) d in _bt) ListTile(dense: true, title: Text(d.name), subtitle: Text(d.mac), trailing: s.btAddress == d.mac ? const Icon(Icons.check_circle) : null, onTap: () => _upd(s.copyWith(btAddress: d.mac, btName: d.name))),
              ],
              if (s.link == PrinterLink.network)
                Row(children: <Widget>[
                  Expanded(flex: 3, child: TextField(controller: _host, textDirection: TextDirection.ltr, decoration: InputDecoration(labelText: context.tr('عنوان IP للطابعة')), onChanged: (String v) => _upd(s.copyWith(netHost: v.trim())))),
                  const SizedBox(width: 8),
                  Expanded(child: TextField(controller: _port, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Port'), onChanged: (String v) => _upd(s.copyWith(netPort: int.tryParse(v) ?? 9100)))),
                ]),
              if (s.link == PrinterLink.system) Text(context.tr('هتفتح نافذة الطباعة بمقاس الورق (مناسب لويندوز والطابعات الموصّلة بالنظام).'), style: Theme.of(context).textTheme.bodySmall),
            ]),
          ),
          SectionCard(
            title: context.tr('طابعة الفواتير'),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
              DropdownButtonFormField<int>(
                value: s.receiptWidth,
                decoration: InputDecoration(labelText: context.tr('عرض الورق')),
                items: const <DropdownMenuItem<int>>[DropdownMenuItem<int>(value: 80, child: Text('80 مم')), DropdownMenuItem<int>(value: 58, child: Text('58 مم'))],
                onChanged: (int? v) => v == null ? null : _upd(s.copyWith(receiptWidth: v)),
              ),
              SwitchListTile(contentPadding: EdgeInsets.zero, title: Text(context.tr('طباعة الفاتورة تلقائي بعد كل بيع')), value: s.autoPrint, onChanged: (bool v) => _upd(s.copyWith(autoPrint: v))),
              SwitchListTile(contentPadding: EdgeInsets.zero, title: Text(context.tr('فتح درج النقدية مع الطباعة')), value: s.drawer, onChanged: (bool v) => _upd(s.copyWith(drawer: v))),
              TextField(controller: _store, decoration: InputDecoration(labelText: context.tr('اسم المتجر على الفاتورة')), onChanged: (String v) => _upd(s.copyWith(storeName: v))),
              const SizedBox(height: 8),
              TextField(controller: _footer, decoration: InputDecoration(labelText: context.tr('سطر ختام الفاتورة')), onChanged: (String v) => _upd(s.copyWith(footer: v))),
              const SizedBox(height: 10),
              Wrap(spacing: 8, children: <Widget>[
                FilledButton.tonal(onPressed: () => _run(() => printReceipt(ref.read(hwProvider), _sample, openDrawer: false)), child: Text(context.tr('طباعة تجريبية'))),
                OutlinedButton(onPressed: () => _run(() async {
                      await kickDrawer(ref.read(hwProvider));
                      return null;
                    }), child: Text(context.tr('فتح الدرج'))),
              ]),
            ]),
          ),
          SectionCard(
            title: context.tr('طابعة الملصقات (الباركود)'),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
              DropdownButtonFormField<String>(
                value: s.labelLang,
                decoration: InputDecoration(labelText: context.tr('اللغة')),
                items: const <DropdownMenuItem<String>>[
                  DropdownMenuItem<String>(value: 'TSPL', child: Text('TSPL (Xprinter / TSC / Gprinter)')),
                  DropdownMenuItem<String>(value: 'ZPL', child: Text('ZPL (Zebra / Godex)')),
                ],
                onChanged: (String? v) => v == null ? null : _upd(s.copyWith(labelLang: v)),
              ),
              const SizedBox(height: 8),
              Row(children: <Widget>[
                Expanded(child: TextField(controller: _w, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: context.tr('عرض الملصق مم')), onChanged: (String v) => _upd(s.copyWith(labelW: double.tryParse(v) ?? 40)))),
                const SizedBox(width: 8),
                Expanded(child: TextField(controller: _h, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: context.tr('ارتفاعه')), onChanged: (String v) => _upd(s.copyWith(labelH: double.tryParse(v) ?? 30)))),
              ]),
              const SizedBox(height: 10),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: FilledButton.tonal(
                  onPressed: () => _run(() => printLabels(ref.read(hwProvider), LabelSpec(s.labelW, s.labelH), const <LabelJob>[LabelJob(LabelData(name: 'صنف تجريبي', price: 2500, barcode: '6221031000014'), 1)])),
                  child: Text(context.tr('طباعة ملصق تجريبي')),
                ),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}
