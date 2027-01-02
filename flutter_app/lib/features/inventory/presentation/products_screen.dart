// الأصناف (مطابق لـ Products.tsx): قائمة، إضافة بباركود ورصيد افتتاحي، وتعديل.
// كتالوج الفرع للمتجر وأسعار الجملة والصور في مرحلة المتجر (6).
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:sahla/core/localization/app_localizations.dart';
import 'package:sahla/core/logic/barcode.dart';
import 'package:sahla/core/logic/money.dart';
import 'package:sahla/core/widgets/common.dart';
import 'package:sahla/features/auth/domain/session_context.dart';
import 'package:sahla/features/auth/presentation/auth_controller.dart';
import 'package:sahla/features/inventory/data/inventory_repository.dart';
import 'package:sahla/features/inventory/data/product_index.dart';
import 'package:sahla/core/storage/local_store.dart';
import 'package:sahla/features/pos/data/pos_repository.dart';

class ProductsScreen extends ConsumerStatefulWidget {
  const ProductsScreen({super.key});
  @override
  ConsumerState<ProductsScreen> createState() => _ProductsScreenState();
}

class _ProductsScreenState extends ConsumerState<ProductsScreen> {
  late final InventoryRepository _repo;
  late final SessionContext _ctx;
  List<Map<String, dynamic>> _rows = <Map<String, dynamic>>[];
  String _branch = '';
  String? _wh;
  bool _pub = true, _busy = false, _loading = true;
  final Map<String, TextEditingController> _c = <String, TextEditingController>{
    for (final String k in <String>['name', 'barcode', 'sku', 'price', 'cost', 'tax', 'qty', 'rl', 'cat', 'unit', 'q']) k: TextEditingController(),
  };

  @override
  void initState() {
    super.initState();
    _repo = ref.read(inventoryRepositoryProvider);
    _ctx = ref.read(sessionContextProvider)!;
    _c['tax']!.text = '14';
    _branch = _ctx.profile.branchIds.firstOrNull ?? _ctx.branches.firstOrNull?.id ?? '';
    unawaited(_load());
    unawaited(_resolveWh());
  }

  @override
  void dispose() {
    for (final TextEditingController c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _say(String m, {bool error = false}) {
    if (mounted) toast(context, m, error: error);
  }

  Future<void> _guard(Future<void> Function() f) async {
    try {
      await f();
    } catch (e) {
      _say(friendly(e), error: true);
    }
  }

  Future<void> _load() => _guard(() async {
        final List<Map<String, dynamic>> r = await _repo.productRows();
        if (mounted) setState(() {
          _rows = r;
          _loading = false;
        });
      });

  Future<void> _resolveWh() async {
    if (_ctx.warehouseId != null && _ctx.warehouseId!.isNotEmpty) {
      _wh = _ctx.warehouseId;
      return;
    }
    if (_branch.isEmpty) return;
    await _guard(() async => _wh = await _repo.branchWarehouse(_branch));
  }

  String _t(String k) => _c[k]!.text.trim();

  Future<void> _add() async {
    if (_t('name').isEmpty || _t('price').isEmpty) return _say(context.tr('الاسم والسعر مطلوبين'), error: true);
    final String code = _t('barcode').isNotEmpty ? _t('barcode') : _t('sku');
    if (code.isEmpty) return _say(context.tr('اكتب باركود أو كود صنف'), error: true);
    if (RegExp(r'^\d{8}$|^\d{12,13}$').hasMatch(code) && !isValidBarcode(code)) return _say(context.tr('رقم التدقيق في الباركود غلط، راجعه'), error: true);
    final double qty = double.tryParse(_t('qty').replaceAll(',', '.')) ?? 0;
    if (qty > 0 && _wh == null) return _say(context.tr('لا يوجد مخزن فرعي نشط للفرع المختار. أنشئ مخزن الفرع أولاً حتى لا تضيع الكمية الافتتاحية.'), error: true);
    setState(() => _busy = true);
    await _guard(() async {
      await _repo.addProduct(
        name: _t('name'),
        code: code,
        sku: _t('sku'),
        price: toMinor(_t('price')),
        cost: _t('cost').isEmpty ? null : toMinor(_t('cost')),
        tax: double.tryParse(_t('tax')) ?? 0,
        category: _t('cat'),
        unit: _t('unit').isEmpty ? 'قطعة' : _t('unit'),
        isPublic: _pub,
        reorder: double.tryParse(_t('rl')) ?? 0,
        openingQty: qty,
        warehouseId: _wh,
        userId: _ctx.profile.userId,
      );
      for (final String k in <String>['name', 'barcode', 'sku', 'price', 'cost', 'qty', 'rl']) {
        _c[k]!.clear();
      }
      _say(context.tr('اتضاف الصنف'));
      ref.invalidate(productIndexProvider);
      try {
        await PosRepository(_ctx, ref.read(localStoreProvider), ref.read(appDatabaseProvider)).refreshProducts();
      } catch (_) {}
      await _load();
    });
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _edit(Map<String, dynamic> r) async {
    final TextEditingController n = TextEditingController(text: '${r['name'] ?? ''}'),
        cat = TextEditingController(text: '${r['category'] ?? ''}'),
        unit = TextEditingController(text: '${r['unit'] ?? ''}'),
        price = TextEditingController(text: '${((r['price'] as num?) ?? 0) / 100}'),
        rl = TextEditingController(text: '${(r['reorder_level'] as num?) ?? 0}');
    bool pub = r['is_public'] != false;
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext dc) => StatefulBuilder(
        builder: (BuildContext dc, void Function(void Function()) set) => AlertDialog(
          title: Text(dc.tr('تعديل الصنف')),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
              TextField(controller: n, decoration: InputDecoration(labelText: dc.tr('اسم الصنف'))),
              TextField(controller: cat, decoration: InputDecoration(labelText: dc.tr('التصنيف'))),
              TextField(controller: unit, decoration: InputDecoration(labelText: dc.tr('الوحدة'))),
              TextField(controller: price, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: dc.tr('السعر'))),
              TextField(controller: rl, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: dc.tr('حد التنبيه'))),
              SwitchListTile(title: Text(dc.tr('يظهر في المتجر للزوّار')), value: pub, onChanged: (bool v) => set(() => pub = v)),
            ]),
          ),
          actions: <Widget>[TextButton(onPressed: () => Navigator.pop(dc, false), child: Text(dc.tr('إلغاء'))), FilledButton(onPressed: () => Navigator.pop(dc, true), child: Text(dc.tr('حفظ')))],
        ),
      ),
    );
    if (ok == true) {
      if (n.text.trim().isEmpty || price.text.trim().isEmpty) {
        _say(context.tr('الاسم والسعر مطلوبين'), error: true);
      } else {
        await _guard(() async {
          await _repo.updateProduct('${r['id']}', <String, dynamic>{
            'name': n.text.trim(),
            'category': cat.text.trim().isEmpty ? null : cat.text.trim(),
            'unit': unit.text.trim().isEmpty ? 'قطعة' : unit.text.trim(),
            'price': toMinor(price.text),
            'reorder_level': double.tryParse(rl.text) ?? 0,
            'is_public': pub,
          });
          _say(context.tr('اتحفظ التعديل'));
          ref.invalidate(productIndexProvider);
          try {
            await PosRepository(_ctx, ref.read(localStoreProvider), ref.read(appDatabaseProvider)).refreshProducts();
          } catch (_) {}
          await _load();
        });
      }
    }
    for (final TextEditingController x in <TextEditingController>[n, cat, unit, price, rl]) {
      x.dispose();
    }
  }

  Widget _f(String k, String label, {bool num = false, bool ltr = false}) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: TextField(controller: _c[k], textDirection: ltr ? TextDirection.ltr : null, keyboardType: num ? const TextInputType.numberWithOptions(decimal: true) : null, decoration: InputDecoration(labelText: context.tr(label), isDense: true)),
      );

  @override
  Widget build(BuildContext context) {
    final String q = _t('q').toLowerCase();
    final List<Map<String, dynamic>> shown = _rows.where((Map<String, dynamic> r) => q.isEmpty || '${r['name']}'.toLowerCase().contains(q) || '${r['sku']}'.toLowerCase().contains(q)).toList();
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('الأصناف')), actions: <Widget>[IconButton(tooltip: context.tr('استيراد إكسل'), icon: const Icon(Icons.upload_file), onPressed: () => context.push('/import-products'))]),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(padding: const EdgeInsets.all(14), children: <Widget>[
              SectionCard(
                title: context.tr('إضافة صنف'),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
                  if (_ctx.branches.length > 1 && (_ctx.warehouseId == null || _ctx.warehouseId!.isEmpty))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: DropdownButtonFormField<String>(
                        value: _branch.isEmpty ? null : _branch,
                        decoration: InputDecoration(labelText: context.tr('فرع تسجيل الرصيد الافتتاحي')),
                        items: <DropdownMenuItem<String>>[for (final Branch b in _ctx.branches) DropdownMenuItem<String>(value: b.id, child: Text(b.name))],
                        onChanged: (String? v) {
                          setState(() => _branch = v ?? '');
                          _resolveWh();
                        },
                      ),
                    ),
                  _f('name', 'اسم الصنف'),
                  _f('barcode', 'الباركود', ltr: true),
                  _f('sku', 'كود الصنف (اختياري)', ltr: true),
                  _f('price', 'سعر البيع', num: true),
                  _f('cost', 'التكلفة', num: true),
                  _f('tax', 'الضريبة %', num: true),
                  _f('qty', 'رصيد أول المدة', num: true),
                  _f('rl', 'حد التنبيه (نبّهني لما الرصيد يوصل لـ)', num: true),
                  _f('cat', 'التصنيف'),
                  _f('unit', 'الوحدة (قطعة)'),
                  SwitchListTile(dense: true, title: Text(context.tr('يظهر في متجري العام')), value: _pub, onChanged: (bool v) => setState(() => _pub = v)),
                  FilledButton(onPressed: _busy ? null : _add, child: Text(_busy ? '…' : context.tr('إضافة صنف'))),
                ]),
              ),
              TextField(controller: _c['q'], decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: context.tr('بحث بالاسم أو الكود')), onChanged: (_) => setState(() {})),
              for (final Map<String, dynamic> r in shown)
                Card(
                  elevation: 0,
                  child: ListTile(
                    onTap: () => _edit(r),
                    title: Text('${r['name']}'),
                    subtitle: Text('${r['sku'] ?? ''}  •  ${r['category'] ?? '—'}  •  ${context.tr('حد التنبيه')}: ${((r['reorder_level'] as num?) ?? 0) == 0 ? '—' : r['reorder_level']}'),
                    trailing: Text(fmt(((r['price'] as num?) ?? 0).toInt(), _ctx.currency), style: const TextStyle(fontWeight: FontWeight.w700)),
                  ),
                ),
              if (shown.isEmpty) Padding(padding: const EdgeInsets.all(16), child: Text(context.tr('مفيش أصناف.'))),
            ]),
    );
  }
}
