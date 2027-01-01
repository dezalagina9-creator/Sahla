// المشتريات والنواقص ومرتجعات المشتريات (مطابق لـ Purchasing.tsx + PurchaseReturns.tsx).
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import 'package:sahla/core/localization/app_localizations.dart';
import 'package:sahla/core/logic/money.dart';
import 'package:sahla/core/widgets/common.dart';
import 'package:sahla/features/auth/domain/session_context.dart';
import 'package:sahla/features/auth/presentation/auth_controller.dart';
import 'package:sahla/features/inventory/data/inventory_repository.dart';
import 'package:sahla/features/reports/data/reports_repository.dart' show rowsToCsv;

class PurchasingScreen extends ConsumerStatefulWidget {
  const PurchasingScreen({super.key});
  @override
  ConsumerState<PurchasingScreen> createState() => _PurchasingScreenState();
}

class _PurchasingScreenState extends ConsumerState<PurchasingScreen> {
  static const Uuid _uuid = Uuid();
  late final InventoryRepository _repo;
  late final SessionContext _ctx;
  List<LowRow> _low = <LowRow>[];
  List<Map<String, dynamic>> _sup = <Map<String, dynamic>>[], _found = <Map<String, dynamic>>[];
  List<Wh> _allWhs = <Wh>[];
  List<PurchaseOrder> _pos = <PurchaseOrder>[];
  Map<String, int> _costs = <String, int>{};
  final List<PoLine> _lines = <PoLine>[];
  String _branch = '', _supplier = '', _wh = '', _pay = 'cash';
  bool _busy = false;
  String _key = _uuid.v4();
  Timer? _deb;
  final TextEditingController _q = TextEditingController();
  // مرتجعات
  List<Map<String, dynamic>> _retOrders = <Map<String, dynamic>>[], _returns = <Map<String, dynamic>>[];
  String _retSel = '';
  final Map<String, TextEditingController> _retQty = <String, TextEditingController>{};
  final TextEditingController _retNote = TextEditingController();
  String _retKey = _uuid.v4();

  bool get _canBuy => <String>['cfo', 'branch_manager', 'storekeeper', 'accountant'].contains(_ctx.profile.role.wire);
  List<Wh> get _whs => _allWhs.where((Wh w) => w.kind == 'branch' && w.branchId == _branch).toList();

  @override
  void initState() {
    super.initState();
    _repo = ref.read(inventoryRepositoryProvider);
    _ctx = ref.read(sessionContextProvider)!;
    _branch = _ctx.profile.branchIds.firstOrNull ?? _ctx.branches.firstOrNull?.id ?? '';
    unawaited(_load());
    unawaited(_loadReturns());
  }

  @override
  void dispose() {
    _deb?.cancel();
    _q.dispose();
    _retNote.dispose();
    for (final TextEditingController c in _retQty.values) {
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
        final List<Object> r = await Future.wait<Object>(<Future<Object>>[_repo.lowStock(_branch.isEmpty ? null : _branch), _repo.suppliers(), _repo.warehouses(), _repo.purchaseOrders(), _repo.productCosts()]);
        if (!mounted) return;
        final List<Wh> all = r[2] as List<Wh>;
        setState(() {
          _low = r[0] as List<LowRow>;
          _sup = r[1] as List<Map<String, dynamic>>;
          _allWhs = all;
          _pos = (r[3] as List<PurchaseOrder>).where((PurchaseOrder p) => all.where((Wh w) => w.id == p.warehouseId).firstOrNull?.branchId == _branch).toList();
          _costs = r[4] as Map<String, int>;
          if (!_whs.any((Wh w) => w.id == _wh)) _wh = _whs.firstOrNull?.id ?? '';
        });
      });

  Future<void> _loadReturns() => _guard(() async {
        final Map<String, dynamic> d = await _repo.purchaseReturns();
        final List<Map<String, dynamic>> o = ((d['orders'] as List<dynamic>?) ?? <dynamic>[]).map((dynamic e) => Map<String, dynamic>.from(e as Map)).toList();
        final List<Map<String, dynamic>> rr = ((d['returns'] as List<dynamic>?) ?? <dynamic>[]).map((dynamic e) => Map<String, dynamic>.from(e as Map)).toList();
        if (!mounted) return;
        setState(() {
          _retOrders = o;
          _returns = rr;
          if (!o.any((Map<String, dynamic> x) => x['id'] == _retSel)) _retSel = o.isEmpty ? '' : '${o.first['id']}';
        });
      });

  void _search(String v) {
    _deb?.cancel();
    if (v.trim().length < 2) {
      setState(() => _found = <Map<String, dynamic>>[]);
      return;
    }
    _deb = Timer(const Duration(milliseconds: 250), () => _guard(() async {
          final List<Map<String, dynamic>> r = await _repo.searchProducts(v);
          if (mounted) setState(() => _found = r);
        }));
  }

  void _add(String id, String name, double qty, int cost) {
    if (_lines.any((PoLine l) => l.productId == id)) return;
    setState(() => _lines.add(PoLine(productId: id, name: name, qty: '$qty'.replaceFirst(RegExp(r'\.0$'), ''), cost: cost > 0 ? (cost / 100).toStringAsFixed(2) : '')));
  }

  int get _total => _lines.fold<int>(0, (int s, PoLine l) => s + ((double.tryParse(l.qty) ?? 0) * toMinor(l.cost.isEmpty ? 0 : l.cost)).round());

  Future<void> _save(bool receive) async {
    if (_lines.isEmpty || _wh.isEmpty || !_whs.any((Wh w) => w.id == _wh)) return _say(context.tr('اختار مخزن الفرع الصحيح وأضف أصنافاً'), error: true);
    if (_lines.any((PoLine l) => !((double.tryParse(l.qty) ?? 0) > 0))) return _say(context.tr('راجع الكميات: لازم تكون أرقامًا أكبر من صفر'), error: true);
    if (_lines.any((PoLine l) => l.cost.isNotEmpty && (double.tryParse(l.cost) ?? -1) < 0)) return _say(context.tr('راجع تكلفة الشراء لكل صنف'), error: true);
    if (_pay == 'credit' && _supplier.isEmpty) return _say(context.tr('الشراء الآجل لازم يتحدد له مورد'), error: true);
    setState(() => _busy = true);
    await _guard(() async {
      final Map<String, dynamic> r = await _repo.createPurchaseOrder(supplierId: _supplier.isEmpty ? null : _supplier, warehouseId: _wh, payKind: _pay, lines: _lines, receive: receive, requestKey: _key);
      _key = _uuid.v4();
      setState(_lines.clear);
      _say(r['duplicate'] == true ? context.tr('أمر الشراء ده اتسجل بالفعل.') : receive ? context.tr('تم استلام أمر الشراء وترحيله للمخزون والمحاسبة.') : context.tr('اتحفظ أمر الشراء كمسودة.'));
      await _load();
      await _loadReturns();
    });
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _po(Future<void> Function() f, String ok) async {
    setState(() => _busy = true);
    await _guard(() async {
      await f();
      _say(ok);
      await _load();
      await _loadReturns();
    });
    if (mounted) setState(() => _busy = false);
  }

  String _whName(String id) {
    final Wh? w = _allWhs.where((Wh x) => x.id == id).firstOrNull;
    if (w == null) return '';
    final String b = _ctx.branches.where((Branch x) => x.id == w.branchId).map((Branch x) => x.name).firstOrNull ?? '';
    return b.isEmpty ? w.name : '${w.name} — $b';
  }

  String _status(String s) => s == 'draft' ? context.tr('مسودة') : s == 'received' ? context.tr('مستلم') : context.tr('ملغي');

  @override
  Widget build(BuildContext context) {
    final DateFormat df = DateFormat('yyyy/MM/dd');
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('المشتريات والنواقص'))),
      body: ListView(padding: const EdgeInsets.all(14), children: <Widget>[
        if (_ctx.branches.length > 1)
          DropdownButtonFormField<String>(
            value: _branch.isEmpty ? null : _branch,
            decoration: InputDecoration(labelText: context.tr('فرع الشراء والمخزون')),
            items: <DropdownMenuItem<String>>[for (final Branch b in _ctx.branches) DropdownMenuItem<String>(value: b.id, child: Text(b.name))],
            onChanged: (String? v) {
              setState(() {
                _branch = v ?? '';
                _wh = '';
              });
              _load();
            },
          )
        else if (_ctx.branches.length == 1)
          Text('${context.tr('المشتريات والأرصدة المعروضة تخص فرع')}: ${_ctx.branches.first.name}'),
        SectionCard(
          title: '${context.tr('النواقص')} (${_low.length})',
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
            Wrap(spacing: 8, children: <Widget>[
              OutlinedButton(
                onPressed: _low.isEmpty || !_canBuy ? null : () {
                  for (final LowRow r in _low) {
                    _add(r.productId, r.name, (r.reorder * 2 - r.qty).ceilToDouble().clamp(1.0, double.infinity).toDouble(), _costs[r.productId] ?? 0);
                  }
                },
                child: Text(context.tr('ضيف كل النواقص للأمر')),
              ),
              OutlinedButton(
                onPressed: _low.isEmpty ? null : () async {
                  await Clipboard.setData(ClipboardData(text: rowsToCsv(<Map<String, dynamic>>[for (final LowRow r in _low) <String, dynamic>{'الصنف': r.name, 'الرصيد': r.qty, 'حد التنبيه': r.reorder}])));
                  _say(context.tr('تم نسخ الجدول (CSV) — الصقه في إكسل'));
                },
                child: const Text('CSV'),
              ),
            ]),
            if (_low.isEmpty) Padding(padding: const EdgeInsets.all(8), child: Text(context.tr('مفيش نواقص. اضبط «حد التنبيه» لكل صنف من شاشة الأصناف.'))),
            for (final LowRow r in _low)
              ListTile(
                dense: true,
                title: Text(r.name, style: TextStyle(color: r.qty <= 0 ? Colors.red : Colors.amber.shade800)),
                subtitle: Text('${context.tr('الرصيد')}: ${r.qty}  •  ${context.tr('حد التنبيه')}: ${r.reorder}'),
                trailing: _canBuy ? TextButton(onPressed: () => _add(r.productId, r.name, (r.reorder * 2 - r.qty).ceilToDouble().clamp(1.0, double.infinity).toDouble(), _costs[r.productId] ?? 0), child: Text(context.tr('اطلب'))) : null,
              ),
          ]),
        ),
        if (_canBuy) _newOrder(context),
        SectionCard(
          title: context.tr('آخر أوامر الشراء'),
          child: _pos.isEmpty
              ? Text(context.tr('لا يوجد.'))
              : Column(children: <Widget>[
                  for (final PurchaseOrder p in _pos)
                    ListTile(
                      dense: true,
                      title: Text('${_sup.where((Map<String, dynamic> s) => s['id'] == p.supplierId).map((Map<String, dynamic> s) => s['name']).firstOrNull ?? '—'}  •  ${fmt(p.total, _ctx.currency)}'),
                      subtitle: Text('${df.format(p.createdAt)}  •  ${_whName(p.warehouseId)}  •  ${_status(p.status)}'),
                      trailing: p.status == 'draft' && _canBuy
                          ? Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
                              TextButton(onPressed: _busy ? null : () => _po(() => _repo.receivePo(p.id), context.tr('تم الاستلام وزاد رصيد المخزن.')), child: Text(context.tr('استلام'))),
                              TextButton(onPressed: _busy ? null : () => _po(() => _repo.cancelPo(p.id), context.tr('تم إلغاء أمر الشراء المسودة.')), child: Text(context.tr('إلغاء'))),
                            ])
                          : null,
                    ),
                ]),
        ),
        if (_canBuy) _returnsCard(context, df),
      ]),
    );
  }

  Widget _newOrder(BuildContext context) => SectionCard(
        title: context.tr('أمر شراء جديد'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
          DropdownButtonFormField<String>(
            value: _supplier.isEmpty ? null : _supplier,
            decoration: InputDecoration(labelText: context.tr('المورد')),
            items: <DropdownMenuItem<String>>[DropdownMenuItem<String>(value: '', child: const Text('—')), for (final Map<String, dynamic> s in _sup) DropdownMenuItem<String>(value: '${s['id']}', child: Text('${s['name']}'))],
            onChanged: (String? v) => setState(() => _supplier = v ?? ''),
          ),
          DropdownButtonFormField<String>(
            value: _whs.any((Wh w) => w.id == _wh) ? _wh : null,
            decoration: InputDecoration(labelText: context.tr('مخزن الفرع')),
            items: <DropdownMenuItem<String>>[for (final Wh w in _whs) DropdownMenuItem<String>(value: w.id, child: Text(w.name))],
            onChanged: (String? v) => setState(() => _wh = v ?? ''),
          ),
          DropdownButtonFormField<String>(
            value: _pay,
            decoration: InputDecoration(labelText: context.tr('الدفع')),
            items: <DropdownMenuItem<String>>[
              DropdownMenuItem<String>(value: 'cash', child: Text(context.tr('نقدي'))),
              DropdownMenuItem<String>(value: 'bank', child: Text(context.tr('تحويل بنكي'))),
              DropdownMenuItem<String>(value: 'credit', child: Text(context.tr('آجل'))),
            ],
            onChanged: (String? v) => setState(() => _pay = v ?? 'cash'),
          ),
          TextField(controller: _q, decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: context.tr('ابحث عن صنف لإضافته')), onChanged: _search),
          for (final Map<String, dynamic> p in _found)
            ListTile(dense: true, title: Text('${p['name']}'), trailing: TextButton(onPressed: () {
              _add('${p['id']}', '${p['name']}', 1, ((p['cost'] as num?) ?? 0).toInt());
              _q.clear();
              setState(() => _found = <Map<String, dynamic>>[]);
            }, child: Text(context.tr('إضافة')))),
          for (final PoLine l in _lines)
            Row(children: <Widget>[
              Expanded(flex: 3, child: Text(l.name)),
              Expanded(child: TextFormField(key: ValueKey<String>('q${l.productId}'), initialValue: l.qty, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: context.tr('الكمية'), isDense: true), onChanged: (String v) => setState(() => l.qty = v))),
              const SizedBox(width: 6),
              Expanded(child: TextFormField(key: ValueKey<String>('c${l.productId}'), initialValue: l.cost, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: context.tr('التكلفة'), isDense: true), onChanged: (String v) => setState(() => l.cost = v))),
              IconButton(icon: const Icon(Icons.close), onPressed: () => setState(() => _lines.remove(l))),
            ]),
          if (_lines.isNotEmpty) ...<Widget>[
            const SizedBox(height: 8),
            Text('${context.tr('الإجمالي')}: ${fmt(_total, _ctx.currency)}', style: const TextStyle(fontWeight: FontWeight.w700)),
            Row(children: <Widget>[
              Expanded(child: OutlinedButton(onPressed: _busy ? null : () => _save(false), child: Text(context.tr('حفظ كمسودة')))),
              const SizedBox(width: 8),
              Expanded(child: FilledButton(onPressed: _busy ? null : () => _save(true), child: Text(context.tr('حفظ واستلام الآن')))),
            ]),
          ],
        ]),
      );

  Map<String, dynamic>? get _retOrder => _retOrders.where((Map<String, dynamic> o) => o['id'] == _retSel).firstOrNull;

  int get _retTotal {
    final Map<String, dynamic>? o = _retOrder;
    if (o == null) return 0;
    int s = 0;
    for (final dynamic l in (o['lines'] as List<dynamic>)) {
      final Map<dynamic, dynamic> m = l as Map;
      final double q = double.tryParse(_retQty['${m['id']}']?.text ?? '') ?? 0;
      if (q > 0) s += jsRound(q * (m['unit_cost'] as num).toDouble());
    }
    return s;
  }

  Future<void> _submitReturn() async {
    final Map<String, dynamic>? o = _retOrder;
    if (o == null) return _say(context.tr('اختار أمر شراء مستلم.'), error: true);
    final List<Map<String, dynamic>> items = <Map<String, dynamic>>[];
    for (final dynamic l in (o['lines'] as List<dynamic>)) {
      final Map<dynamic, dynamic> m = l as Map;
      final double q = double.tryParse(_retQty['${m['id']}']?.text.replaceAll(',', '.') ?? '') ?? 0;
      if (q <= 0) continue;
      if (q > (m['returnable_qty'] as num).toDouble()) return _say(context.tr('راجع الكميات: الكمية المرتجعة لا تتجاوز الكمية المتاحة من أمر الشراء.'), error: true);
      items.add(<String, dynamic>{'purchase_line_id': m['id'], 'qty': q});
    }
    if (items.isEmpty) return _say(context.tr('اكتب كمية مرتجعة لصنف واحد على الأقل.'), error: true);
    setState(() => _busy = true);
    final int total = _retTotal;
    await _guard(() async {
      final Map<String, dynamic> r = await _repo.returnPurchase(poId: '${o['id']}', lines: items, note: _retNote.text, requestKey: _retKey);
      _say(r['duplicate'] == true ? context.tr('المرتجع ده اتسجل بالفعل.') : '${context.tr('تم إصدار إشعار الخصم')} ${r['return_no'] ?? ''} ${context.tr('بقيمة')} ${fmt(((r['total'] as num?) ?? total).toInt(), _ctx.currency)}');
      for (final TextEditingController c in _retQty.values) {
        c.clear();
      }
      _retNote.clear();
      _retKey = _uuid.v4();
      await _loadReturns();
      await _load();
    });
    if (mounted) setState(() => _busy = false);
  }

  Widget _returnsCard(BuildContext context, DateFormat df) {
    final Map<String, dynamic>? o = _retOrder;
    return SectionCard(
      title: context.tr('مرتجعات المشتريات وإشعارات الخصم'),
      subtitle: context.tr('المرتجع بيقلل رصيد المورد ويخصم الكمية من المخزن بسعر تكلفتها وقت الشراء. ده إشعار خصم للمورد، مش تحويل نقدي.'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
        if (_retOrders.isEmpty) Text(context.tr('مفيش أوامر شراء مستلمة قابلة للمرتجع حالياً.')),
        if (_retOrders.isNotEmpty)
          DropdownButtonFormField<String>(
            isExpanded: true,
            value: _retSel.isEmpty ? null : _retSel,
            decoration: InputDecoration(labelText: context.tr('أمر الشراء المستلم')),
            items: <DropdownMenuItem<String>>[for (final Map<String, dynamic> x in _retOrders) DropdownMenuItem<String>(value: '${x['id']}', child: Text('${x['supplier_name']} · ${df.format(DateTime.tryParse('${x['created_at']}')?.toLocal() ?? DateTime.now())} · ${x['warehouse_name']}', overflow: TextOverflow.ellipsis))],
            onChanged: (String? v) => setState(() {
              _retSel = v ?? '';
              for (final TextEditingController c in _retQty.values) {
                c.clear();
              }
            }),
          ),
        if (o != null) ...<Widget>[
          Text('${context.tr('قيمة الأمر')}: ${fmt((o['total'] as num).toInt(), _ctx.currency)}'),
          for (final dynamic l in (o['lines'] as List<dynamic>))
            Builder(builder: (BuildContext _) {
              final Map<dynamic, dynamic> m = l as Map;
              final String id = '${m['id']}';
              final double avail = (m['returnable_qty'] as num).toDouble();
              final TextEditingController c = _retQty.putIfAbsent(id, () => TextEditingController());
              return ListTile(
                dense: true,
                title: Text('${m['product_name']}'),
                subtitle: Text('${context.tr('المستلم')}: ${m['qty']}  •  ${context.tr('مرتجع سابق')}: ${m['returned_qty']}  •  ${context.tr('متاح')}: $avail  •  ${fmt((m['unit_cost'] as num).toInt(), _ctx.currency)}'),
                trailing: SizedBox(
                  width: 120,
                  child: Row(children: <Widget>[
                    Expanded(child: TextField(controller: c, enabled: avail > 0, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(isDense: true), onChanged: (_) => setState(() {}))),
                    TextButton(onPressed: avail > 0 ? () => setState(() => c.text = '$avail') : null, child: Text(context.tr('الكل'))),
                  ]),
                ),
              );
            }),
          TextField(controller: _retNote, decoration: InputDecoration(labelText: context.tr('سبب / ملاحظة المرتجع (اختياري)'))),
          const SizedBox(height: 8),
          Text('${context.tr('إجمالي إشعار الخصم')}: ${fmt(_retTotal, _ctx.currency)}', style: const TextStyle(fontWeight: FontWeight.w700)),
          FilledButton(onPressed: _busy || _retTotal <= 0 ? null : _submitReturn, child: Text(_busy ? '…' : context.tr('اعتماد المرتجع وترحيله'))),
        ],
        const Divider(height: 24),
        Text(context.tr('آخر إشعارات الخصم'), style: const TextStyle(fontWeight: FontWeight.w700)),
        if (_returns.isEmpty) Text(context.tr('لا توجد مرتجعات مشتريات مسجلة.')),
        for (final Map<String, dynamic> r in _returns)
          ListTile(
            dense: true,
            title: Text('${r['return_no']}  •  ${r['supplier_name']}  •  ${fmt((r['total'] as num).toInt(), _ctx.currency)}'),
            subtitle: Text('${df.format(DateTime.tryParse('${r['created_at']}')?.toLocal() ?? DateTime.now())}  •  ${r['warehouse_name']}\n${((r['lines'] as List<dynamic>?) ?? <dynamic>[]).map((dynamic x) => '${(x as Map)['product_name']} × ${x['qty']}').join('، ')}'),
          ),
      ]),
    );
  }
}

int jsRound(double x) => (x + 0.5).floor();
