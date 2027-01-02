// الجرد (مطابق لـ Stocktake.tsx): عدّ/هالك/إعدام بالمسح، جلسة مشتركة لايف، مراجعة الفروقات، واعتماد.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show RealtimeChannel;
import 'package:uuid/uuid.dart';

import 'package:sahla/core/localization/app_localizations.dart';
import 'package:sahla/core/logic/pos_models.dart';
import 'package:sahla/core/logic/stocktake_logic.dart';
import 'package:sahla/core/widgets/common.dart';
import 'package:sahla/features/auth/domain/session_context.dart';
import 'package:sahla/features/auth/presentation/auth_controller.dart';
import 'package:sahla/features/inventory/data/inventory_repository.dart';
import 'package:sahla/features/inventory/data/product_index.dart';
import 'package:sahla/features/pos/presentation/widgets/camera_scanner.dart';
import 'package:sahla/features/pos/presentation/widgets/wedge_listener.dart';

class StocktakeScreen extends ConsumerStatefulWidget {
  const StocktakeScreen({super.key});
  @override
  ConsumerState<StocktakeScreen> createState() => _StocktakeScreenState();
}

class _StocktakeScreenState extends ConsumerState<StocktakeScreen> {
  late final InventoryRepository _repo;
  late final SessionContext _ctx;
  late final SharedPreferences _prefs;
  static const Uuid _uuid = Uuid();

  List<Wh> _whs = <Wh>[];
  String _wh = '';
  CountMode _mode = CountMode.count;
  bool _full = true, _busy = false, _review = false;
  List<CountLine> _lines = <CountLine>[];
  final List<String> _unknown = <String>[];
  Map<String, double> _system = <String, double>{};
  String? _sid;
  RealtimeChannel? _chan;
  List<Map<String, dynamic>> _history = <Map<String, dynamic>>[];
  final TextEditingController _scan = TextEditingController(), _qty = TextEditingController(text: '1');

  String get _draftKey => 'nv_count_$_wh';
  bool get _canPost => <String>['cfo', 'branch_manager', 'storekeeper'].contains(_ctx.profile.role.wire);

  @override
  void initState() {
    super.initState();
    _repo = ref.read(inventoryRepositoryProvider);
    _ctx = ref.read(sessionContextProvider)!;
    _prefs = ref.read(sharedPrefsProvider);
    unawaited(_init());
  }

  @override
  void dispose() {
    final RealtimeChannel? c = _chan;
    if (c != null) unawaited(_repo.removeChannel(c));
    _scan.dispose();
    _qty.dispose();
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

  Future<void> _init() => _guard(() async {
        final List<Wh> all = await _repo.warehouses();
        final List<Wh> w = all.where((Wh x) => x.kind != 'damaged' && x.kind != 'transit').toList();
        final Wh? first = w.where((Wh x) => x.id == _ctx.warehouseId).firstOrNull ?? w.firstOrNull;
        if (!mounted) return;
        setState(() {
          _whs = w;
          _wh = first?.id ?? '';
        });
        _loadDraft();
        await _loadHistory();
      });

  void _loadDraft() {
    final String? raw = _prefs.getString(_draftKey);
    List<CountLine> l = <CountLine>[];
    if (raw != null) {
      try {
        l = (jsonDecode(raw) as List<dynamic>).map((dynamic e) => CountLine.fromJson(Map<String, dynamic>.from(e as Map))).toList();
      } catch (_) {}
    }
    setState(() {
      _lines = l;
      _review = false;
    });
  }

  void _saveDraft() => unawaited(_prefs.setString(_draftKey, jsonEncode(_lines.map((CountLine l) => l.toJson()).toList())));

  Future<void> _loadHistory() async {
    if (_wh.isEmpty) return;
    await _guard(() async {
      final List<Map<String, dynamic>> h = await _repo.stocktakeHistory(_wh);
      if (mounted) setState(() => _history = h);
    });
  }

  Future<void> _startSession() => _guard(() async {
        final String? sid = await _repo.openCountSession(_wh);
        if (sid == null) return _say(context.tr('مفيش جلسة جرد متاحة'), error: true);
        final List<CountLine> server = await _repo.sessionCounts(sid);
        await _chan?.let_(_repo.removeChannel);
        _chan = _repo.watchCounts(sid, () async {
          try {
            final List<CountLine> r = await _repo.sessionCounts(sid);
            if (mounted) {
              setState(() => _lines = r);
              _saveDraft();
            }
          } catch (_) {}
        });
        if (!mounted) return;
        setState(() {
          _sid = sid;
          _lines = server.isNotEmpty ? server : _lines;
        });
        _say(context.tr('بدأت جلسة جرد مشتركة — أي موظف يعدّ هيظهر هنا لايف.'));
      });

  Future<void> _onCode(String raw) async {
    final String code = raw.trim();
    if (code.isEmpty) return;
    final ProductIndex idx = await ref.read(productIndexProvider.future);
    final Product? p = idx.byCode[code];
    if (p == null) {
      if (mounted) setState(() => _unknown.contains(code) ? null : _unknown.add(code));
      return _say('${context.tr('باركود غير معروف')}: $code', error: true);
    }
    final double q = double.tryParse(_qty.text.replaceAll(',', '.')) ?? 1;
    if (q <= 0) return _say(context.tr('اكتب كمية صحيحة'), error: true);
    setState(() => _lines = addCount(_lines, p.id, q, _mode));
    _saveDraft();
    final String? sid = _sid;
    if (sid != null) {
      unawaited(_repo.countAdd(sid, p.id, _mode, q).catchError((Object _) {}));
    }
    _say('${p.name} +$q');
  }

  void _edit(CountLine l, double q) {
    setState(() => _lines = setCountQty(_lines, l.productId, l.mode, q));
    _saveDraft();
    final String? sid = _sid;
    if (sid != null) unawaited(_repo.countSet(sid, l.productId, l.mode, q).catchError((Object _) {}));
  }

  Future<void> _goReview() => _guard(() async {
        _system = await _repo.systemStock(_wh);
        if (mounted) setState(() => _review = true);
      });

  Future<void> _post() async {
    final Wh? w = _whs.where((Wh x) => x.id == _wh).firstOrNull;
    if (w == null) return;
    setState(() => _busy = true);
    await _guard(() async {
      final List<Variance> v = computeVariance(_system, _lines, _full);
      String? dmg;
      if (w.branchId != null) dmg = await _repo.damagedWarehouseOfBranch(w.branchId!);
      final bool needsDmg = v.any((Variance r) => r.damaged > 0);
      if (needsDmg && dmg == null) throw Exception(context.tr('مفيش مخزن هالك للفرع ده'));
      final List<StocktakeMove> moves = buildStocktakeMoves(v, _wh, dmg ?? _wh, _uuid.v4);
      await _repo.postStocktake(whId: _wh, full: _full, v: v.where((Variance r) => r.diff != 0 || r.damaged > 0 || r.destroyed > 0 || _lines.any((CountLine l) => l.productId == r.productId)).toList(), moves: moves, unknown: _unknown);
      final String? sid = _sid;
      if (sid != null) await _repo.countClose(sid, 'posted');
      await _chan?.let_(_repo.removeChannel);
      _chan = null;
      await _prefs.remove(_draftKey);
      _say(context.tr('تم اعتماد الجرد وتسوية الفروقات.'));
      if (mounted) setState(() {
        _lines = <CountLine>[];
        _unknown.clear();
        _sid = null;
        _review = false;
      });
      await _loadHistory();
    });
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _reset() async {
    final bool ok = await showDialog<bool>(
          context: context,
          builder: (BuildContext c) => AlertDialog(
            title: Text(c.tr('مسح الجرد الحالي؟')),
            content: Text(c.tr('هيتمسح كل اللي اتعدّ في الجلسة دي.')),
            actions: <Widget>[TextButton(onPressed: () => Navigator.pop(c, false), child: Text(c.tr('إلغاء'))), FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(c.tr('مسح')))],
          ),
        ) ??
        false;
    if (!ok) return;
    final String? sid = _sid;
    if (sid != null) await _guard(() => _repo.countClose(sid, 'cancelled'));
    await _chan?.let_(_repo.removeChannel);
    _chan = null;
    await _prefs.remove(_draftKey);
    if (mounted) setState(() {
      _lines = <CountLine>[];
      _unknown.clear();
      _sid = null;
      _review = false;
    });
  }

  String _modeLabel(BuildContext c, CountMode m) => m == CountMode.count ? c.tr('سليم') : m == CountMode.damage ? c.tr('هالك') : c.tr('إعدام');

  @override
  Widget build(BuildContext context) {
    final ProductIndex? idx = ref.watch(productIndexProvider).valueOrNull;
    String nm(String id) => idx?.name(id) ?? id;
    final DateFormat df = DateFormat('yyyy/MM/dd HH:mm');
    return WedgeListener(
      enabled: !_review,
      onCode: _onCode,
      child: Scaffold(
        appBar: AppBar(title: Text(context.tr('الجرد'))),
        body: ListView(padding: const EdgeInsets.all(14), children: <Widget>[
          Wrap(spacing: 8, runSpacing: 8, children: <Widget>[
            for (final Wh w in _whs)
              ChoiceChip(
                label: Text(w.name),
                selected: w.id == _wh,
                onSelected: (_) {
                  setState(() {
                    _wh = w.id;
                    _sid = null;
                    _unknown.clear();
                  });
                  _loadDraft();
                  _loadHistory();
                },
              ),
          ]),
          const SizedBox(height: 8),
          SwitchListTile(dense: true, title: Text(context.tr('جرد كامل (الأصناف اللي ما اتعدّتش = صفر)')), value: _full, onChanged: (bool v) => setState(() => _full = v)),
          if (!_review) ...<Widget>[
            SectionCard(
              title: context.tr('العدّ'),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
                SegmentedButton<CountMode>(
                  segments: <ButtonSegment<CountMode>>[for (final CountMode m in CountMode.values) ButtonSegment<CountMode>(value: m, label: Text(_modeLabel(context, m)))],
                  selected: <CountMode>{_mode},
                  onSelectionChanged: (Set<CountMode> s) => setState(() => _mode = s.first),
                ),
                const SizedBox(height: 8),
                Row(children: <Widget>[
                  SizedBox(width: 80, child: TextField(controller: _qty, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: context.tr('الكمية')))),
                  const SizedBox(width: 8),
                  Expanded(child: TextField(controller: _scan, textDirection: TextDirection.ltr, decoration: InputDecoration(prefixIcon: const Icon(Icons.barcode_reader), hintText: context.tr('امسح الباركود أو اكتبه')), onSubmitted: (String v) {
                        _onCode(v);
                        _scan.clear();
                      })),
                  if (cameraScanSupported) IconButton(icon: const Icon(Icons.qr_code_scanner), onPressed: () => showCameraScanner(context, _onCode)),
                ]),
                const SizedBox(height: 8),
                Wrap(spacing: 8, children: <Widget>[
                  OutlinedButton.icon(icon: Icon(_sid == null ? Icons.groups : Icons.wifi_tethering), label: Text(_sid == null ? context.tr('جلسة مشتركة لايف') : context.tr('الجلسة شغالة')), onPressed: _sid == null ? _startSession : null),
                  if (_lines.isNotEmpty || _unknown.isNotEmpty) TextButton(onPressed: _reset, child: Text(context.tr('مسح الجرد'))),
                ]),
              ]),
            ),
            if (_unknown.isNotEmpty) Card(color: Colors.red.withValues(alpha: .1), child: ListTile(title: Text(context.tr('باركودات غير معروفة')), subtitle: Text(_unknown.join('  •  ')))),
            for (final CountLine l in _lines)
              Card(
                elevation: 0,
                child: ListTile(
                  title: Text(nm(l.productId)),
                  subtitle: Text(_modeLabel(context, l.mode)),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
                    IconButton(icon: const Icon(Icons.remove_circle_outline), onPressed: () => _edit(l, l.qty - 1)),
                    Text('${l.qty}', style: const TextStyle(fontWeight: FontWeight.w700)),
                    IconButton(icon: const Icon(Icons.add_circle_outline), onPressed: () => _edit(l, l.qty + 1)),
                  ]),
                ),
              ),
            if (_lines.isEmpty) Padding(padding: const EdgeInsets.all(16), child: Text(context.tr('ابدأ بمسح الأصناف.'))),
            FilledButton(onPressed: _lines.isEmpty && !_full ? null : _goReview, child: Text(context.tr('مراجعة الفروقات'))),
          ] else ...<Widget>[
            _reviewCard(context, nm),
          ],
          SectionCard(
            title: context.tr('آخر جرد'),
            child: _history.isEmpty
                ? Text(context.tr('لا يوجد جرد سابق.'))
                : Column(children: <Widget>[
                    for (final Map<String, dynamic> h in _history)
                      ListTile(
                        dense: true,
                        title: Text(df.format(DateTime.tryParse('${h['created_at']}')?.toLocal() ?? DateTime.now())),
                        subtitle: Text(h['full_count'] == true ? context.tr('جرد كامل') : context.tr('جرد جزئي')),
                        trailing: Text('${((h['stocktake_lines'] as List<dynamic>?) ?? <dynamic>[]).where((dynamic x) => ((x as Map)['diff'] as num?) != 0).length} ${context.tr('فرق')}'),
                      ),
                  ]),
          ),
        ]),
      ),
    );
  }

  Widget _reviewCard(BuildContext context, String Function(String) nm) {
    final List<Variance> v = computeVariance(_system, _lines, _full)..sort((Variance a, Variance b) => b.diff.abs().compareTo(a.diff.abs()));
    final int bad = v.where((Variance r) => r.diff != 0).length;
    return SectionCard(
      title: '${context.tr('مراجعة الفروقات')} ($bad)',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
        for (final Variance r in v.where((Variance r) => r.diff != 0 || r.damaged > 0 || r.destroyed > 0))
          ListTile(
            dense: true,
            title: Text(nm(r.productId)),
            subtitle: Text('${context.tr('السيستم')}: ${r.system}  •  ${context.tr('سليم')}: ${r.counted}  •  ${context.tr('هالك')}: ${r.damaged}  •  ${context.tr('إعدام')}: ${r.destroyed}'),
            trailing: Text(r.diff > 0 ? '+${r.diff}' : '${r.diff}', style: TextStyle(fontWeight: FontWeight.w800, color: r.status == VarStatus.short ? Colors.red : Colors.green)),
          ),
        if (bad == 0) Padding(padding: const EdgeInsets.all(8), child: Text(context.tr('مفيش فروقات — الجرد مطابق.'))),
        const SizedBox(height: 8),
        Row(children: <Widget>[
          if (_canPost) Expanded(child: FilledButton(onPressed: _busy ? null : _post, child: Text(_busy ? '…' : context.tr('اعتماد الجرد وتسوية الفروقات')))),
          const SizedBox(width: 8),
          TextButton(onPressed: () => setState(() => _review = false), child: Text(context.tr('رجوع للعدّ'))),
        ]),
        if (!_canPost) Text(context.tr('الاعتماد لمدير الفرع أو أمين المخزن.')),
      ]),
    );
  }
}

extension _Let<T> on T {
  Future<void> let_(Future<void> Function(T) f) => f(this);
}
