// المخازن ومواقعها (مطابق لـ Warehouses.tsx): إضافة/تسمية، أرفف وخانات، كشف الأصناف، وتحديد مكان الصنف بالمسح.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:sahla/core/localization/app_localizations.dart';
import 'package:sahla/core/widgets/common.dart';
import 'package:sahla/features/auth/domain/session_context.dart';
import 'package:sahla/features/auth/presentation/auth_controller.dart';
import 'package:sahla/features/inventory/data/inventory_repository.dart';
import 'package:sahla/features/inventory/data/product_index.dart';
import 'package:sahla/features/pos/presentation/widgets/camera_scanner.dart';
import 'package:sahla/features/pos/presentation/widgets/wedge_listener.dart';

class WarehousesScreen extends ConsumerStatefulWidget {
  const WarehousesScreen({super.key});
  @override
  ConsumerState<WarehousesScreen> createState() => _WarehousesScreenState();
}

class _WarehousesScreenState extends ConsumerState<WarehousesScreen> {
  List<Wh> _whs = <Wh>[];
  List<Loc> _locs = <Loc>[];
  String _sel = '';
  bool _loading = true;
  Map<String, double> _stock = <String, double>{};
  Map<String, Prod> _prods = <String, Prod>{};
  Map<String, String> _placed = <String, String>{};
  String _loc = '';
  final List<String> _done = <String>[];
  final TextEditingController _name = TextEditingController(), _prefix = TextEditingController(text: 'A'), _shelves = TextEditingController(text: '4'), _slots = TextEditingController(text: '5'), _one = TextEditingController(), _scan = TextEditingController();
  String _kind = 'main', _branch = '';
  late final InventoryRepository _repo;
  late final SessionContext _ctx;

  bool get _owner => _ctx.profile.role.wire == 'cfo';

  @override
  void initState() {
    super.initState();
    _repo = ref.read(inventoryRepositoryProvider);
    _ctx = ref.read(sessionContextProvider)!;
    unawaited(_load());
  }

  @override
  void dispose() {
    for (final TextEditingController c in <TextEditingController>[_name, _prefix, _shelves, _slots, _one, _scan]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _guard(Future<void> Function() f, {String? ok}) async {
    try {
      await f();
      if (ok != null && mounted) toast(context, context.tr(ok));
    } catch (e) {
      if (mounted) toast(context, friendly(e), error: true);
    }
  }

  Future<void> _load() => _guard(() async {
        final List<Wh> w = await _repo.warehouses();
        final List<Loc> l = await _repo.locations();
        _prods = await _repo.products();
        if (!mounted) return;
        setState(() {
          _whs = w;
          _locs = l;
          _loading = false;
          if (!w.any((Wh x) => x.id == _sel)) _sel = w.isEmpty ? '' : w.first.id;
        });
        await _loadSel();
      });

  Future<void> _loadSel() async {
    if (_sel.isEmpty) return;
    final String id = _sel;
    final Map<String, double> s = await _repo.stockMap(id, positiveOnly: true);
    final Map<String, String> p = await _repo.productLocationIds(id);
    if (mounted && _sel == id) setState(() {
      _stock = s;
      _placed = p;
    });
  }

  Future<void> _addWh() => _guard(() async {
        if (_name.text.trim().isEmpty) throw Exception(context.tr('اكتب اسم المخزن'));
        if (_kind == 'branch' && _ctx.branches.length > 1 && _branch.isEmpty) throw Exception(context.tr('اختار الفرع الذي يتبع له المخزن'));
        await _repo.addWarehouse(name: _name.text, kind: _kind, branchId: _branch.isNotEmpty ? _branch : (_kind == 'main' ? null : _ctx.branches.firstOrNull?.id));
        _name.clear();
        await _load();
      });

  Future<void> _addLocs(List<String> codes) => _guard(() async {
        final Set<String> have = _locs.where((Loc l) => l.warehouseId == _sel).map((Loc l) => l.code).toSet();
        final List<String> fresh = codes.where((String c) => !have.contains(c)).toList();
        if (fresh.isEmpty) throw Exception(context.tr('الأكواد دي موجودة قبل كده'));
        await _repo.addLocations(_sel, fresh);
        _one.clear();
        await _load();
      }, ok: 'اتضاف');

  void _gen() {
    final int s = (int.tryParse(_shelves.text) ?? 1).clamp(1, 50), c = (int.tryParse(_slots.text) ?? 1).clamp(1, 50);
    final String p = _prefix.text.trim().isEmpty ? 'A' : _prefix.text.trim().toUpperCase();
    _addLocs(<String>[for (int i = 1; i <= s; i++) for (int j = 1; j <= c; j++) '$p-$i-$j']);
  }

  Future<void> _place(String raw) => _guard(() async {
        if (_loc.isEmpty) throw Exception(context.tr('اختار الخانة الأول'));
        final ProductIndex idx = await ref.read(productIndexProvider.future);
        final p = idx.byCode[raw.trim()];
        if (p == null) throw Exception('${context.tr('باركود غير معروف')}: $raw');
        await _repo.placeProduct(_sel, p.id, _loc);
        if (!mounted) return;
        setState(() {
          _placed = <String, String>{..._placed, p.id: _loc};
          _done.insert(0, '${p.name}  →  ${_locs.firstWhere((Loc l) => l.id == _loc).code}');
          if (_done.length > 8) _done.removeLast();
        });
      });

  @override
  Widget build(BuildContext context) {
    final Wh? cur = _whs.where((Wh w) => w.id == _sel).firstOrNull;
    final List<Loc> mine = _locs.where((Loc l) => l.warehouseId == _sel).toList();
    final List<MapEntry<String, double>> stockRows = _stock.entries.where((MapEntry<String, double> e) => _prods.containsKey(e.key)).toList()
      ..sort((MapEntry<String, double> a, MapEntry<String, double> b) => _prods[a.key]!.name.compareTo(_prods[b.key]!.name));
    return WedgeListener(
      enabled: _loc.isNotEmpty,
      onCode: _place,
      child: Scaffold(
        appBar: AppBar(title: Text(context.tr('المخازن ومواقعها')), actions: <Widget>[IconButton(icon: const Icon(Icons.refresh), onPressed: _load)]),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : ListView(padding: const EdgeInsets.all(14), children: <Widget>[
                Wrap(spacing: 8, runSpacing: 8, children: <Widget>[
                  for (final Wh w in _whs)
                    ChoiceChip(
                      selected: w.id == _sel,
                      label: Text('${w.name} · ${context.tr(kWhKinds[w.kind] ?? w.kind)}${w.branchId != null ? ' · ${_ctx.branches.where((Branch b) => b.id == w.branchId).map((Branch b) => b.name).firstOrNull ?? ''}' : ''}'),
                      onSelected: (_) {
                        setState(() => _sel = w.id);
                        _loadSel();
                      },
                    ),
                ]),
                const SizedBox(height: 12),
                if (_owner)
                  SectionCard(
                    title: context.tr('إضافة مخزن'),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
                      TextField(controller: _name, decoration: InputDecoration(labelText: context.tr('اسم المخزن (مثال: ثلاجة، مخزن خامات)'))),
                      const SizedBox(height: 8),
                      DropdownButtonFormField<String>(
                        value: _kind,
                        isExpanded: true,
                        decoration: InputDecoration(labelText: context.tr('النوع')),
                        items: <DropdownMenuItem<String>>[for (final MapEntry<String, String> k in kWhKinds.entries) DropdownMenuItem<String>(value: k.key, child: Text(context.tr(k.value), overflow: TextOverflow.ellipsis))],
                        onChanged: (String? v) => setState(() => _kind = v ?? 'main'),
                      ),
                      if (_ctx.branches.length > 1) ...<Widget>[
                        const SizedBox(height: 8),
                        DropdownButtonFormField<String>(
                          value: _branch.isEmpty ? null : _branch,
                          decoration: InputDecoration(labelText: context.tr('الفرع')),
                          items: <DropdownMenuItem<String>>[for (final Branch b in _ctx.branches) DropdownMenuItem<String>(value: b.id, child: Text(b.name))],
                          onChanged: (String? v) => setState(() => _branch = v ?? ''),
                        ),
                      ],
                      const SizedBox(height: 10),
                      FilledButton(onPressed: _addWh, child: Text(context.tr('إضافة'))),
                    ]),
                  ),
                if (cur != null) ...<Widget>[
                  SectionCard(
                    title: '${context.tr('الأرفف والخانات')} (${mine.length})',
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
                      if (_owner) ...<Widget>[
                        TextFormField(initialValue: cur.name, key: ValueKey<String>(cur.id), decoration: InputDecoration(labelText: context.tr('اسم المخزن')), onFieldSubmitted: (String v) => _guard(() async {
                              if (v.trim().isEmpty || v.trim() == cur.name) return;
                              await _repo.renameWarehouse(cur.id, v);
                              await _load();
                            }, ok: 'اتغيّر الاسم')),
                        const SizedBox(height: 10),
                        Row(children: <Widget>[
                          SizedBox(width: 70, child: TextField(controller: _prefix, decoration: InputDecoration(labelText: context.tr('الممر')))),
                          const SizedBox(width: 8),
                          Expanded(child: TextField(controller: _shelves, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: context.tr('أرفف')))),
                          const SizedBox(width: 8),
                          Expanded(child: TextField(controller: _slots, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: context.tr('خانات في كل رف')))),
                          const SizedBox(width: 8),
                          FilledButton.tonal(onPressed: _gen, child: Text(context.tr('توليد'))),
                        ]),
                        Row(children: <Widget>[
                          Expanded(child: TextField(controller: _one, textDirection: TextDirection.ltr, decoration: InputDecoration(labelText: context.tr('كود يدوي (مثال: ثلاجة-علوي)')))),
                          TextButton(onPressed: () => _one.text.trim().isEmpty ? null : _addLocs(<String>[_one.text.trim()]), child: Text(context.tr('إضافة كود'))),
                        ]),
                      ],
                      const SizedBox(height: 8),
                      Wrap(spacing: 6, runSpacing: 6, children: <Widget>[
                        for (final Loc l in mine)
                          InputChip(label: Text(l.code), onDeleted: _owner ? () => _guard(() async {
                                    await _repo.deleteLocation(l.id);
                                    await _load();
                                  }) : null),
                        if (mine.isEmpty) Text(context.tr('لسه مفيش أرفف. ولّدها أو ضيفها يدوي.')),
                      ]),
                    ]),
                  ),
                  SectionCard(
                    title: '${context.tr('أصناف المخزن')}: ${cur.name}',
                    subtitle: '${context.tr('عدد الأصناف ذات الرصيد')}: ${stockRows.length}',
                    child: DataGrid(
                      columns: <String>[context.tr('الصنف'), context.tr('الكود'), context.tr('الرصيد'), context.tr('الوحدة')],
                      rows: <List<Widget>>[for (final MapEntry<String, double> e in stockRows) <Widget>[Text(_prods[e.key]!.name), num2(_prods[e.key]!.sku), Text('${e.value}', style: const TextStyle(fontWeight: FontWeight.w700)), Text(_prods[e.key]!.unit)]],
                      empty: context.tr('المخزن لا يحتوي حالياً على أرصدة أصناف.'),
                    ),
                  ),
                  if (mine.isNotEmpty)
                    SectionCard(
                      title: context.tr('تحديد مكان الأصناف'),
                      subtitle: context.tr('اختار الخانة وامسح باركود كل صنف موجود فيها.'),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
                        DropdownButtonFormField<String>(
                          value: _loc.isEmpty ? null : _loc,
                          decoration: InputDecoration(labelText: context.tr('الخانة…')),
                          items: <DropdownMenuItem<String>>[for (final Loc l in mine) DropdownMenuItem<String>(value: l.id, child: Text(l.code))],
                          onChanged: (String? v) => setState(() => _loc = v ?? ''),
                        ),
                        const SizedBox(height: 8),
                        Row(children: <Widget>[
                          Expanded(child: TextField(controller: _scan, textDirection: TextDirection.ltr, decoration: InputDecoration(prefixIcon: const Icon(Icons.barcode_reader), hintText: context.tr('امسح الباركود أو اكتبه واضغط Enter')), onSubmitted: (String v) {
                                _place(v);
                                _scan.clear();
                              })),
                          if (cameraScanSupported) IconButton(icon: const Icon(Icons.qr_code_scanner), onPressed: () => showCameraScanner(context, _place)),
                        ]),
                        for (final String d in _done) ListTile(dense: true, title: Text(d)),
                        Text('${_placed.length} ${context.tr('صنف له مكان في المخزن ده')}'),
                      ]),
                    ),
                ],
              ]),
      ),
    );
  }
}
