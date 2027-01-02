// أرصدة المخزون (مطابق لـ StockView.tsx): بحث والنواقص، نقل للهالك/إعدام (بالمسح)، سجل الهالك، وتحويل بين الفروع.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' hide TextDirection;

import 'package:sahla/core/localization/app_localizations.dart';
import 'package:sahla/core/widgets/common.dart';
import 'package:sahla/features/auth/domain/session_context.dart';
import 'package:sahla/features/auth/presentation/auth_controller.dart';
import 'package:sahla/features/inventory/data/inventory_repository.dart';
import 'package:sahla/features/reports/data/reports_repository.dart' show rowsToCsv;
import 'package:sahla/features/pos/presentation/widgets/camera_scanner.dart';
import 'package:sahla/features/pos/presentation/widgets/wedge_listener.dart';

class StockScreen extends ConsumerStatefulWidget {
  const StockScreen({super.key});
  @override
  ConsumerState<StockScreen> createState() => _StockScreenState();
}

class _Act {
  _Act(this.productId, this.destroy, [this.barcode]);
  final String productId;
  final bool destroy;
  final String? barcode;
}

class _StockScreenState extends ConsumerState<StockScreen> {
  late final InventoryRepository _repo;
  late final SessionContext _ctx;
  List<Wh> _whs = <Wh>[];
  String _wh = '';
  Map<String, Prod> _prods = <String, Prod>{};
  Map<String, double> _rows = <String, double>{};
  Map<String, String> _locs = <String, String>{};
  final TextEditingController _q = TextEditingController(), _aq = TextEditingController(), _ar = TextEditingController(), _scan = TextEditingController(), _tnote = TextEditingController(), _tqty = TextEditingController(text: '1');
  bool _low = false, _showAudit = false, _busy = false, _loading = true;
  List<Map<String, dynamic>> _audit = <Map<String, dynamic>>[], _transfers = <Map<String, dynamic>>[];
  _Act? _act;
  String _src = '', _dst = '', _tprod = '';
  final List<({String id, double qty})> _tlines = <({String id, double qty})>[];

  bool get _canAct => <String>['cfo', 'branch_manager', 'storekeeper'].contains(_ctx.profile.role.wire);
  Wh? get _cur => _whs.where((Wh w) => w.id == _wh).firstOrNull;

  @override
  void initState() {
    super.initState();
    _repo = ref.read(inventoryRepositoryProvider);
    _ctx = ref.read(sessionContextProvider)!;
    _src = _ctx.branches.firstOrNull?.id ?? '';
    _dst = _ctx.branches.length > 1 ? _ctx.branches[1].id : '';
    unawaited(_init());
  }

  @override
  void dispose() {
    for (final TextEditingController c in <TextEditingController>[_q, _aq, _ar, _scan, _tnote, _tqty]) {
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
      final String m = friendly(e);
      _say(m.contains('insufficient') ? 'الكمية المطلوبة أكبر من الرصيد المتاح.' : m, error: true);
    }
  }

  Future<void> _init() => _guard(() async {
        final List<Wh> w = await _repo.warehouses();
        _prods = await _repo.products();
        final Wh? first = w.where((Wh x) => x.id == _ctx.warehouseId).firstOrNull ?? w.where((Wh x) => x.kind != 'damaged').firstOrNull ?? w.firstOrNull;
        if (!mounted) return;
        setState(() {
          _whs = w;
          _wh = first?.id ?? '';
          _loading = false;
        });
        await _load();
        await _loadTransfers();
      });

  Future<void> _load() => _guard(() async {
        if (_wh.isEmpty) return;
        final String id = _wh;
        final Map<String, double> r = await _repo.stockMap(id);
        final Map<String, String> l = await _repo.productLocationCodes(id);
        if (mounted && id == _wh) setState(() {
          _rows = r;
          _locs = l;
        });
      });

  Future<void> _loadTransfers() async {
    if (_ctx.branches.length < 2) return;
    await _guard(() async {
      final List<Map<String, dynamic>> t = await _repo.transfers();
      if (mounted) setState(() => _transfers = t);
    });
  }

  Future<void> _loadAudit() => _guard(() async {
        final List<Map<String, dynamic>> a = await _repo.disposalAudit();
        if (mounted) setState(() => _audit = a);
      });

  Future<void> _run() async {
    final _Act? a = _act;
    if (a == null) return;
    final double n = double.tryParse(_aq.text.replaceAll(',', '.')) ?? 0;
    if (n <= 0) return _say(context.tr('اكتب كمية صحيحة'), error: true);
    if (n > (_rows[a.productId] ?? 0)) return _say(context.tr('الكمية أكبر من الرصيد'), error: true);
    setState(() => _busy = true);
    await _guard(() async {
      if (a.destroy) {
        await _repo.destroyDamaged(productId: a.productId, damagedWh: _wh, qty: n, reason: _ar.text, barcode: a.barcode);
      } else {
        await _repo.moveToDamaged(productId: a.productId, sourceWh: _wh, qty: n, reason: _ar.text, barcode: a.barcode);
      }
      _say(context.tr(a.destroy ? 'تم الإعدام النهائي وتسجيل مواصفات الهالك في سجل التخلص.' : 'تم نقل الكمية فعلياً إلى مخزن الهالك وتسجيل الحركة.'));
      if (mounted) setState(() {
        _act = null;
        _showAudit = true;
      });
      _aq.clear();
      _ar.clear();
      await _load();
      await _loadAudit();
    });
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _scanDisposal(String raw) => _guard(() async {
        final String code = raw.trim();
        if (code.isEmpty || !_canAct) return;
        String? pid = await _repo.productIdByBarcode(code);
        pid ??= _prods.values.where((Prod p) => p.sku == code).firstOrNull?.id;
        if (pid == null || !_prods.containsKey(pid)) throw Exception(context.tr('الباركود غير مسجل لصنف في هذا النشاط.'));
        if ((_rows[pid] ?? 0) <= 0) throw Exception(context.tr('الصنف لا يملك رصيداً في المخزن المحدد.'));
        if (!mounted) return;
        setState(() => _act = _Act(pid!, _cur?.kind == 'damaged', code));
        _aq.text = '1';
        _ar.clear();
        _say('${context.tr('تم التعرف على')} ${_prods[pid]!.name} — ${context.tr('راجع الكمية والسبب ثم أكد العملية.')}');
      });

  String _whName(String? id) => _whs.where((Wh w) => w.id == id).map((Wh w) => w.name).firstOrNull ?? '—';

  @override
  Widget build(BuildContext context) {
    final String q = _q.text.trim();
    final List<MapEntry<String, double>> list = _rows.entries.where((MapEntry<String, double> e) {
      final Prod? p = _prods[e.key];
      if (p == null) return false;
      if (q.isNotEmpty && !p.name.contains(q) && !p.sku.contains(q) && !(_locs[e.key] ?? '').contains(q)) return false;
      if (_low && !(p.reorder > 0 && e.value <= p.reorder)) return false;
      return true;
    }).toList()
      ..sort((MapEntry<String, double> a, MapEntry<String, double> b) => _prods[a.key]!.name.compareTo(_prods[b.key]!.name));
    final DateFormat df = DateFormat('yyyy/MM/dd HH:mm');

    return WedgeListener(
      enabled: _canAct && _act == null,
      onCode: _scanDisposal,
      child: Scaffold(
        appBar: AppBar(title: Text(context.tr('أرصدة المخزون')), actions: <Widget>[IconButton(icon: const Icon(Icons.refresh), onPressed: _load)]),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : ListView(padding: const EdgeInsets.all(14), children: <Widget>[
                Wrap(spacing: 8, runSpacing: 8, children: <Widget>[
                  for (final Wh w in _whs) ChoiceChip(label: Text(w.name), selected: w.id == _wh, onSelected: (_) {
                        setState(() {
                          _wh = w.id;
                          _act = null;
                        });
                        _load();
                      }),
                ]),
                const SizedBox(height: 10),
                Row(children: <Widget>[
                  Expanded(child: TextField(controller: _q, decoration: InputDecoration(isDense: true, prefixIcon: const Icon(Icons.search), hintText: context.tr('بحث بالاسم أو الكود أو المكان')), onChanged: (_) => setState(() {}))),
                ]),
                Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: <Widget>[
                  FilterChip(label: Text(context.tr('النواقص فقط')), selected: _low, onSelected: (bool v) => setState(() => _low = v)),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.download),
                    label: const Text('CSV'),
                    onPressed: () async {
                      final String csv = rowsToCsv(<Map<String, dynamic>>[
                        for (final MapEntry<String, double> e in list) <String, dynamic>{'الصنف': _prods[e.key]!.name, 'الكود': _prods[e.key]!.sku, 'الرصيد': e.value, 'حد الطلب': _prods[e.key]!.reorder, 'المكان': _locs[e.key] ?? ''},
                      ]);
                      if (csv.isEmpty) return _say(context.tr('مفيش بيانات للتصدير'), error: true);
                      await Clipboard.setData(ClipboardData(text: csv));
                      _say(context.tr('تم نسخ الجدول (CSV) — الصقه في إكسل'));
                    },
                  ),
                  FilterChip(label: Text(context.tr('سجل الهالك والإعدام')), selected: _showAudit, onSelected: (bool v) {
                    setState(() => _showAudit = v);
                    if (v) _loadAudit();
                  }),
                ]),
                if (_canAct)
                  SectionCard(
                    title: _cur?.kind == 'damaged' ? context.tr('مسح باركود للإعدام النهائي') : context.tr('مسح باركود لنقل الصنف إلى الهالك'),
                    child: Row(children: <Widget>[
                      Expanded(child: TextField(controller: _scan, textDirection: TextDirection.ltr, decoration: InputDecoration(prefixIcon: const Icon(Icons.barcode_reader), hintText: context.tr('امسح الباركود أو اكتبه')), onSubmitted: (String v) {
                            _scanDisposal(v);
                            _scan.clear();
                          })),
                      if (cameraScanSupported) IconButton(icon: const Icon(Icons.qr_code_scanner), onPressed: () => showCameraScanner(context, _scanDisposal)),
                    ]),
                  ),
                if (_act != null) _actCard(context),
                for (final MapEntry<String, double> e in list) _stockTile(context, e),
                if (list.isEmpty) Padding(padding: const EdgeInsets.all(16), child: Text(context.tr('مفيش أصناف تطابق البحث.'))),
                if (_showAudit)
                  SectionCard(
                    title: context.tr('سجل الهالك والإعدام النهائي'),
                    child: _audit.isEmpty
                        ? Text(context.tr('لا توجد حركات هالك أو إعدام مسجلة حتى الآن.'))
                        : Column(children: <Widget>[
                            for (final Map<String, dynamic> a in _audit)
                              ListTile(
                                dense: true,
                                title: Text('${a['event_type'] == 'moved_to_damaged' ? context.tr('نقل إلى مخزن الهالك') : context.tr('إعدام نهائي')} — ${(a['product_snapshot'] as Map?)?['name'] ?? ''} × ${a['quantity']}'),
                                subtitle: Text('${a['event_type'] == 'moved_to_damaged' ? '${_whName(a['source_warehouse_id'] as String?)} → ${_whName(a['damaged_warehouse_id'] as String?)}' : _whName(a['damaged_warehouse_id'] as String?)}\n${a['reason'] ?? ''}  •  ${df.format(DateTime.tryParse('${a['created_at']}')?.toLocal() ?? DateTime.now())}'),
                              ),
                          ]),
                  ),
                if (_ctx.branches.length > 1 && _canAct) _transferCard(context, df),
              ]),
      ),
    );
  }

  Widget _stockTile(BuildContext context, MapEntry<String, double> e) {
    final Prod p = _prods[e.key]!;
    final bool short = p.reorder > 0 && e.value <= p.reorder;
    return Card(
      elevation: 0,
      color: short ? Colors.amber.withValues(alpha: .15) : null,
      child: ListTile(
        title: Text(p.name),
        subtitle: Text('${p.sku}  •  ${context.tr('المكان')}: ${_locs[e.key]?.isNotEmpty == true ? _locs[e.key] : '—'}'),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
          Text('${e.value} ${p.unit}${short ? '  ${context.tr('ناقص')}' : ''}', style: TextStyle(fontWeight: FontWeight.w700, color: short ? Colors.red : null)),
          if (_canAct && e.value > 0)
            IconButton(
              tooltip: _cur?.kind == 'damaged' ? context.tr('إعدام') : context.tr('نقل للهالك'),
              icon: Icon(_cur?.kind == 'damaged' ? Icons.delete_forever : Icons.report_gmailerrorred),
              onPressed: () {
                setState(() => _act = _Act(e.key, _cur?.kind == 'damaged'));
                _aq.clear();
                _ar.clear();
              },
            ),
        ]),
      ),
    );
  }

  Widget _actCard(BuildContext context) {
    final _Act a = _act!;
    return SectionCard(
      title: '${a.destroy ? context.tr('تأكيد الإعدام النهائي') : context.tr('تأكيد النقل للهالك')}: ${_prods[a.productId]?.name ?? ''}',
      subtitle: '${context.tr('الرصيد')}: ${_rows[a.productId] ?? 0}',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
        TextField(controller: _aq, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: context.tr('الكمية'))),
        const SizedBox(height: 8),
        TextField(controller: _ar, decoration: InputDecoration(labelText: context.tr('السبب'))),
        const SizedBox(height: 10),
        Row(children: <Widget>[
          Expanded(child: FilledButton(onPressed: _busy ? null : _run, style: a.destroy ? FilledButton.styleFrom(backgroundColor: Colors.red) : null, child: Text(_busy ? '…' : (a.destroy ? context.tr('تأكيد الإعدام النهائي') : context.tr('تأكيد النقل للهالك'))))),
          const SizedBox(width: 8),
          TextButton(onPressed: () => setState(() => _act = null), child: Text(context.tr('إلغاء'))),
        ]),
      ]),
    );
  }

  Widget _transferCard(BuildContext context, DateFormat df) {
    final bool owner = _ctx.profile.role.wire == 'cfo';
    return SectionCard(
      title: context.tr('تحويل مخزون بين الفروع'),
      subtitle: context.tr('الشحن يخصم الكمية من الفرع المرسل وينقلها لمخزن «تحت التحويل». لا تدخل رصيد الفرع المستلم إلا بعد تأكيد الاستلام.'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
        Row(children: <Widget>[
          Expanded(child: DropdownButtonFormField<String>(value: _src.isEmpty ? null : _src, decoration: InputDecoration(labelText: context.tr('من فرع')), items: <DropdownMenuItem<String>>[for (final Branch b in _ctx.branches) DropdownMenuItem<String>(value: b.id, child: Text(b.name))], onChanged: (String? v) => setState(() => _src = v ?? ''))),
          const SizedBox(width: 8),
          Expanded(child: DropdownButtonFormField<String>(value: _ctx.branches.any((Branch b) => b.id == _dst && b.id != _src) ? _dst : null, decoration: InputDecoration(labelText: context.tr('إلى فرع')), items: <DropdownMenuItem<String>>[for (final Branch b in _ctx.branches.where((Branch b) => b.id != _src)) DropdownMenuItem<String>(value: b.id, child: Text(b.name))], onChanged: (String? v) => setState(() => _dst = v ?? ''))),
        ]),
        const SizedBox(height: 8),
        Row(children: <Widget>[
          Expanded(
            flex: 3,
            child: DropdownButtonFormField<String>(
              isExpanded: true,
              value: _tprod.isEmpty ? null : _tprod,
              decoration: InputDecoration(labelText: context.tr('الصنف')),
              items: <DropdownMenuItem<String>>[for (final Prod p in (_prods.values.toList()..sort((Prod a, Prod b) => a.name.compareTo(b.name))).take(300)) DropdownMenuItem<String>(value: p.id, child: Text(p.name, overflow: TextOverflow.ellipsis))],
              onChanged: (String? v) => setState(() => _tprod = v ?? ''),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(child: TextField(controller: _tqty, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: context.tr('الكمية')))),
          IconButton.filledTonal(
            icon: const Icon(Icons.add),
            onPressed: () {
              final double qty = double.tryParse(_tqty.text) ?? 0;
              if (_tprod.isEmpty || qty <= 0) return _say(context.tr('اختار الصنف واكتب كمية صحيحة.'), error: true);
              setState(() {
                final int i = _tlines.indexWhere((({String id, double qty}) x) => x.id == _tprod);
                if (i >= 0) {
                  _tlines[i] = (id: _tprod, qty: _tlines[i].qty + qty);
                } else {
                  _tlines.add((id: _tprod, qty: qty));
                }
                _tprod = '';
                _tqty.text = '1';
              });
            },
          ),
        ]),
        for (final ({String id, double qty}) l in _tlines) ListTile(dense: true, title: Text(_prods[l.id]?.name ?? ''), trailing: Text('× ${l.qty}'), leading: IconButton(icon: const Icon(Icons.close), onPressed: () => setState(() => _tlines.remove(l)))),
        TextField(controller: _tnote, decoration: InputDecoration(labelText: context.tr('ملاحظات'))),
        const SizedBox(height: 8),
        FilledButton(
          onPressed: _busy
              ? null
              : () async {
                  if (_src.isEmpty || _dst.isEmpty || _src == _dst || _tlines.isEmpty) return _say(context.tr('حدد فرع الإرسال والاستلام وأضف صنفاً واحداً على الأقل.'), error: true);
                  setState(() => _busy = true);
                  await _guard(() async {
                    final Map<String, dynamic> r = await _repo.createTransfer(from: _src, to: _dst, items: <Map<String, dynamic>>[for (final l in _tlines) <String, dynamic>{'product_id': l.id, 'qty': l.qty}], notes: _tnote.text.trim().isEmpty ? null : _tnote.text.trim());
                    _say('${context.tr('تم شحن التحويل رقم')} ${r['transfer_no'] ?? ''}');
                    setState(() => _tlines.clear());
                    _tnote.clear();
                    await _loadTransfers();
                    await _load();
                  });
                  if (mounted) setState(() => _busy = false);
                },
          child: Text(context.tr('شحن التحويل')),
        ),
        const Divider(height: 24),
        if (_transfers.isEmpty) Text(context.tr('لا توجد تحويلات بين الفروع حتى الآن.')),
        for (final Map<String, dynamic> x in _transfers)
          Card(
            elevation: 0,
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                Row(children: <Widget>[
                  Text('${context.tr('تحويل')} #${x['transfer_no']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                  const Spacer(),
                  Chip(label: Text(x['status'] == 'received' ? context.tr('تم الاستلام') : x['status'] == 'in_transit' ? context.tr('في الطريق') : context.tr('ملغي'))),
                ]),
                Text('${x['source_branch']} ← ${x['destination_branch']}'),
                for (final dynamic i in (x['items'] as List<dynamic>? ?? <dynamic>[])) Text('• ${(i as Map)['product_name']} × ${i['qty']} ${i['unit'] ?? ''}'),
                if (x['notes'] != null) Text('${x['notes']}', style: Theme.of(context).textTheme.bodySmall),
                if (x['status'] == 'in_transit' && (owner || _ctx.branches.any((Branch b) => b.id == x['destination_branch_id'])))
                  FilledButton(
                    onPressed: _busy ? null : () => _guard(() async {
                          await _repo.receiveTransfer('${x['id']}');
                          _say(context.tr('تم استلام التحويل وإضافة الكميات إلى مخزون الفرع المستلم.'));
                          await _loadTransfers();
                          await _load();
                        }),
                    child: Text(context.tr('تأكيد استلام الفرع')),
                  ),
              ]),
            ),
          ),
      ]),
    );
  }
}
