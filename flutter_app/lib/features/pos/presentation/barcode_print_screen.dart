// طباعة الباركود (مطابق لـ src/ui/BarcodePrint.tsx): صنف موجود أو كود داخلي جديد، معاينة، عدد الملصقات، طباعة.
import 'dart:async';

import 'package:barcode_widget/barcode_widget.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:sahla/core/localization/app_localizations.dart';
import 'package:sahla/core/logic/barcode.dart';
import 'package:sahla/core/logic/labels.dart';
import 'package:sahla/core/logic/money.dart';
import 'package:sahla/core/network/supabase_service.dart';
import 'package:sahla/core/widgets/common.dart';
import 'package:sahla/features/auth/presentation/auth_controller.dart';
import 'package:sahla/features/pos/data/hw_settings.dart';
import 'package:sahla/features/pos/data/receipt_printer.dart';

class _Item {
  const _Item({this.id, required this.sku, required this.name, required this.price, required this.barcode});
  final String? id;
  final String sku, name, barcode;
  final int price;
}

class BarcodePrintScreen extends ConsumerStatefulWidget {
  const BarcodePrintScreen({super.key});
  @override
  ConsumerState<BarcodePrintScreen> createState() => _BarcodePrintScreenState();
}

class _BarcodePrintScreenState extends ConsumerState<BarcodePrintScreen> {
  final TextEditingController _q = TextEditingController(), _copies = TextEditingController(text: '1'), _nn = TextEditingController(), _np = TextEditingController();
  bool _newMode = false, _save = true, _busy = false;
  List<_Item> _found = <_Item>[];
  _Item? _sel;
  String _msg = '';
  Timer? _deb;

  @override
  void dispose() {
    _deb?.cancel();
    for (final TextEditingController c in <TextEditingController>[_q, _copies, _nn, _np]) {
      c.dispose();
    }
    super.dispose();
  }

  void _search(String v) {
    _deb?.cancel();
    _deb = Timer(const Duration(milliseconds: 250), () async {
      final String s = v.trim().replaceAll(RegExp(r'[%,()]'), '');
      if (s.isEmpty) return setState(() => _found = <_Item>[]);
      try {
        final List<dynamic> d = await SupabaseService.client.from('products').select('id,sku,name,price,product_barcodes(barcode)').or('sku.ilike.%$s%,name.ilike.%$s%').limit(20);
        if (!mounted) return;
        setState(() => _found = d.map((dynamic e) {
              final Map<String, dynamic> p = Map<String, dynamic>.from(e as Map);
              final List<dynamic> bc = (p['product_barcodes'] as List<dynamic>?) ?? <dynamic>[];
              return _Item(id: '${p['id']}', sku: '${p['sku']}', name: '${p['name']}', price: (p['price'] as num).toInt(), barcode: bc.isNotEmpty ? '${(bc.first as Map)['barcode']}' : '${p['sku']}');
            }).toList());
      } catch (e) {
        if (mounted) setState(() => _msg = 'تعذر البحث: $e');
      }
    });
  }

  Future<void> _newCode() async {
    final String name = _nn.text.trim();
    if (name.isEmpty) return setState(() => _msg = 'اكتب اسم الصنف');
    setState(() => _busy = true);
    try {
      final String code = '${await SupabaseService.client.rpc('cx_next_barcode')}';
      final int price = toMinor(_np.text.isEmpty ? 0 : _np.text);
      _Item item = _Item(sku: code, name: name, price: price, barcode: code);
      if (_save) {
        final String? tenant = ref.read(sessionContextProvider)?.profile.tenantId;
        final Map<String, dynamic> p = await SupabaseService.client.from('products').insert(<String, dynamic>{'tenant_id': tenant, 'sku': code, 'name': name, 'price': price}).select().single();
        await SupabaseService.client.from('product_barcodes').insert(<String, dynamic>{'tenant_id': tenant, 'product_id': p['id'], 'barcode': code});
        item = _Item(id: '${p['id']}', sku: code, name: name, price: price, barcode: code);
      }
      setState(() {
        _sel = item;
        _msg = _save ? 'اتسجّل الصنف بكود جديد' : 'كود جديد (مش متسجّل كصنف)';
      });
    } catch (e) {
      setState(() => _msg = '$e'.replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  int get _n => (int.tryParse(_copies.text) ?? 1).clamp(1, 500);

  Future<void> _print() async {
    final _Item? it = _sel;
    if (it == null) return;
    final HwSettings hw = ref.read(hwProvider);
    final String cur = ref.read(sessionContextProvider)?.currency ?? 'EGP';
    setState(() => _busy = true);
    try {
      final String m = await printLabels(hw, LabelSpec(hw.labelW, hw.labelH), <LabelJob>[LabelJob(LabelData(name: it.name, price: it.price, barcode: it.barcode, currency: cur), _n)]);
      if (mounted) setState(() => _msg = m);
    } catch (e) {
      if (mounted) setState(() => _msg = '$e'.replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Barcode _type(String code) => switch (kindOf(code)) {
        BarcodeKind.ean13 => Barcode.ean13(),
        BarcodeKind.ean8 => Barcode.ean8(),
        BarcodeKind.upca => Barcode.upcA(),
        _ => Barcode.code128(),
      };

  @override
  Widget build(BuildContext context) {
    final HwSettings hw = ref.watch(hwProvider);
    final String cur = ref.watch(sessionContextProvider)?.currency ?? 'EGP';
    final _Item? sel = _sel;
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('طباعة الباركود'))),
      body: ListView(padding: const EdgeInsets.all(14), children: <Widget>[
        if (_msg.isNotEmpty) Card(child: ListTile(title: Text(context.tr(_msg)), trailing: IconButton(icon: const Icon(Icons.close), onPressed: () => setState(() => _msg = '')))),
        SegmentedButton<bool>(
          segments: <ButtonSegment<bool>>[ButtonSegment<bool>(value: false, label: Text(context.tr('صنف موجود'))), ButtonSegment<bool>(value: true, label: Text(context.tr('منتج جديد')))],
          selected: <bool>{_newMode},
          onSelectionChanged: (Set<bool> v) => setState(() => _newMode = v.first),
        ),
        const SizedBox(height: 12),
        if (!_newMode)
          SectionCard(
            title: context.tr('بحث عن صنف'),
            child: Column(children: <Widget>[
              TextField(controller: _q, decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: context.tr('اكتب كود الصنف أو الاسم')), onChanged: _search),
              for (final _Item f in _found) ListTile(dense: true, title: Text(f.name), subtitle: Text(f.sku), trailing: Text(fmt(f.price, cur)), onTap: () => setState(() {
                    _sel = f;
                    _found = <_Item>[];
                  })),
            ]),
          )
        else
          SectionCard(
            title: context.tr('منتج جديد بكود داخلي'),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
              TextField(controller: _nn, decoration: InputDecoration(labelText: context.tr('اسم الصنف'))),
              const SizedBox(height: 8),
              TextField(controller: _np, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: context.tr('السعر'))),
              CheckboxListTile(contentPadding: EdgeInsets.zero, value: _save, onChanged: (bool? v) => setState(() => _save = v ?? true), title: Text(context.tr('سجّله كصنف في النظام'))),
              FilledButton(onPressed: _busy ? null : _newCode, child: Text(context.tr('توليد كود جديد'))),
            ]),
          ),
        if (sel != null)
          SectionCard(
            title: sel.name,
            subtitle: fmt(sel.price, cur),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
              Container(
                color: Colors.white,
                padding: const EdgeInsets.all(8),
                child: BarcodeWidget(barcode: _type(sel.barcode), data: sel.barcode, height: (hw.labelH * 1.6).clamp(40, 120).toDouble(), style: const TextStyle(color: Colors.black, fontSize: 12), color: Colors.black, errorBuilder: (BuildContext c, String e) => Text(e)),
              ),
              if (!isValidBarcode(sel.barcode)) Padding(padding: const EdgeInsets.only(top: 8), child: Text(context.tr('الباركود ده رقم التدقيق فيه غلط، هيتطبع بس القارئ ممكن يرفضه.'), style: const TextStyle(color: Colors.orange))),
              const SizedBox(height: 10),
              TextField(controller: _copies, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: context.tr('عدد الملصقات')), onChanged: (_) => setState(() {})),
              const SizedBox(height: 10),
              FilledButton.icon(onPressed: _busy ? null : _print, icon: const Icon(Icons.print), label: Text('${context.tr('طباعة')} $_n ${context.tr('ملصق')}')),
              const SizedBox(height: 6),
              Text('${context.tr('المقاس')} ${hw.labelW.round()}×${hw.labelH.round()} ${context.tr('مم ولغة')} ${hw.labelLang} (${context.tr('من شاشة الأجهزة')}).', style: Theme.of(context).textTheme.bodySmall),
            ]),
          ),
      ]),
    );
  }
}
