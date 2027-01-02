// التصنيع (مطابق لـ Manufacturing.tsx): قوائم المواد BOM بإصدارات + أوامر الإنتاج (اعتماد، بدء وصرف، إتمام وترحيل التكلفة).
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:sahla/core/localization/app_localizations.dart';
import 'package:sahla/core/logic/money.dart';
import 'package:sahla/core/widgets/common.dart';
import 'package:sahla/features/activities/data/activity_repository.dart';
import 'package:sahla/features/activities/presentation/act_common.dart';
import 'package:sahla/features/auth/domain/session_access.dart';
import 'package:sahla/features/auth/domain/session_context.dart';
import 'package:sahla/features/auth/presentation/auth_controller.dart';

class _BomItem {
  _BomItem({this.productId = '', String qty = '1', String scrap = '0'})
      : qty = TextEditingController(text: qty),
        scrap = TextEditingController(text: scrap);
  String productId;
  final TextEditingController qty, scrap;
  void dispose() {
    qty.dispose();
    scrap.dispose();
  }
}

const Map<String, String> _status = <String, String>{'draft': 'مسودة', 'approved': 'معتمد', 'in_progress': 'قيد الإنتاج', 'completed': 'مكتمل', 'cancelled': 'ملغي'};

class ManufacturingScreen extends ConsumerStatefulWidget {
  const ManufacturingScreen({super.key, this.initialBoms = false});
  final bool initialBoms;
  @override
  ConsumerState<ManufacturingScreen> createState() => _S();
}

class _S extends ConsumerState<ManufacturingScreen> with ActState<ManufacturingScreen> {
  late final ActivityRepository _repo;
  late final SessionContext _ctx;
  List<Map<String, dynamic>> _boms = <Map<String, dynamic>>[], _orders = <Map<String, dynamic>>[], _products = <Map<String, dynamic>>[], _whs = <Map<String, dynamic>>[], _accts = <Map<String, dynamic>>[];
  late bool _bomsMode = widget.initialBoms;
  // BOM form
  String _bomId = '', _finished = '';
  final TextEditingController _bomName = TextEditingController(), _bomNotes = TextEditingController();
  List<_BomItem> _items = <_BomItem>[_BomItem()];
  // order form
  String _oBom = '', _oBranch = '', _oRaw = '', _oFin = '';
  final TextEditingController _oQty = TextEditingController(text: '1'), _oNotes = TextEditingController();
  DateTime? _due;

  bool get _canManage => <String>['cfo', 'branch_manager'].contains(_ctx.profile.role.wire);
  bool get _canBoms => _ctx.canOpen('manufacturing_bom');
  bool get _canOrders => _ctx.canOpen('manufacturing');

  @override
  void initState() {
    super.initState();
    _repo = ref.read(activityRepositoryProvider);
    _ctx = ref.read(sessionContextProvider)!;
    _oBranch = _ctx.branches.firstOrNull?.id ?? '';
    if (_bomsMode && !_canBoms) _bomsMode = false;
    if (!_bomsMode && !_canOrders) _bomsMode = true;
    unawaited(_load());
  }

  @override
  void dispose() {
    _bomName.dispose();
    _bomNotes.dispose();
    _oQty.dispose();
    _oNotes.dispose();
    for (final _BomItem i in _items) {
      i.dispose();
    }
    super.dispose();
  }

  Future<void> _load() => guard(() async {
        final List<List<Map<String, dynamic>>> r = await Future.wait(<Future<List<Map<String, dynamic>>>>[
          (_canBoms || _canOrders) ? _repo.boms() : Future<List<Map<String, dynamic>>>.value(<Map<String, dynamic>>[]),
          _canOrders ? _repo.mfgOrders() : Future<List<Map<String, dynamic>>>.value(<Map<String, dynamic>>[]),
          _canOrders ? _repo.mfgPaymentAccounts() : Future<List<Map<String, dynamic>>>.value(<Map<String, dynamic>>[]),
          _repo.activeProducts(),
          _repo.allWarehouses(),
        ]);
        if (mounted) setState(() {
          _boms = r[0];
          _orders = r[1];
          _accts = r[2];
          _products = r[3];
          _whs = r[4];
        });
      });

  List<Map<String, dynamic>> get _orderWhs => _whs.where((Map<String, dynamic> w) => !<String>['damaged', 'transit', 'returns'].contains(w['kind']) && (w['branch_id'] == (_oBranch.isEmpty ? null : _oBranch) || (_ctx.profile.role.wire == 'cfo' && _oBranch.isNotEmpty && w['branch_id'] == null))).toList();

  String _branchLabel(Object? id) => _ctx.branches.where((Branch b) => b.id == id).map((Branch b) => b.name).firstOrNull ?? (id != null ? context.tr('فرع') : context.tr('بدون فروع'));

  void _resetBom() {
    for (final _BomItem i in _items) {
      i.dispose();
    }
    setState(() {
      _bomId = '';
      _finished = '';
      _bomName.clear();
      _bomNotes.clear();
      _items = <_BomItem>[_BomItem()];
    });
  }

  Future<void> _saveBom() async {
    if (!_canBoms) return say(context.tr('ليس لديك صلاحية تعديل قوائم المواد.'), error: true);
    if (_bomName.text.trim().isEmpty || _finished.isEmpty) return say(context.tr('اكتب اسم قائمة المواد واختر المنتج التام.'), error: true);
    if (_items.isEmpty || _items.any((_BomItem i) => i.productId.isEmpty || !((double.tryParse(i.qty.text) ?? 0) > 0) || (double.tryParse(i.scrap.text) ?? 0) < 0 || (double.tryParse(i.scrap.text) ?? 0) > 100)) return say(context.tr('راجع الخامات والكميات ونسبة الهالك في كل سطر.'), error: true);
    if (_items.any((_BomItem i) => i.productId == _finished)) return say(context.tr('لا يمكن استخدام المنتج التام كخامة في نفس القائمة.'), error: true);
    if (_items.map((_BomItem i) => i.productId).toSet().length != _items.length) return say(context.tr('لا تكرر نفس الخامة في القائمة؛ اجمعها في سطر واحد.'), error: true);
    await guard(() async {
      final Map<String, dynamic> d = await _repo.saveBom(
        id: _bomId.isEmpty ? null : _bomId,
        name: _bomName.text.trim(),
        finished: _finished,
        items: <Map<String, dynamic>>[for (final _BomItem i in _items) <String, dynamic>{'product_id': i.productId, 'qty_per_unit': double.parse(i.qty.text), 'scrap_pct': double.tryParse(i.scrap.text) ?? 0}],
        notes: _bomNotes.text.trim().isEmpty ? null : _bomNotes.text.trim(),
      );
      say('${context.tr('تم حفظ قائمة المواد — الإصدار')} ${d['version'] ?? 1}.');
      _resetBom();
      await _load();
    }, lock: true);
  }

  void _editBom(Map<String, dynamic> b) {
    if (!_canBoms) return;
    for (final _BomItem i in _items) {
      i.dispose();
    }
    setState(() {
      _bomId = '${b['id']}';
      _bomName.text = '${b['name']}';
      _finished = '${b['finished_product_id']}';
      _bomNotes.text = '${b['notes'] ?? ''}';
      _items = <_BomItem>[for (final dynamic i in (b['items'] as List<dynamic>? ?? <dynamic>[])) _BomItem(productId: '${(i as Map)['product_id']}', qty: '${i['qty_per_unit']}', scrap: '${i['scrap_pct'] ?? 0}')];
      if (_items.isEmpty) _items = <_BomItem>[_BomItem()];
      _bomsMode = true;
    });
    say(context.tr('تعديل القائمة ينشئ إصداراً جديداً؛ أوامر الإنتاج السابقة تحتفظ بنسخة الخامات.'));
  }

  Future<void> _deactivate(Map<String, dynamic> b) async {
    if (!_canBoms || !await confirm('إيقاف قائمة المواد؟', 'لن تظهر في أوامر الإنتاج الجديدة، ولن تتأثر الأوامر السابقة.')) return;
    await guard(() async {
      await _repo.saveBom(
        id: '${b['id']}',
        name: '${b['name']}',
        finished: '${b['finished_product_id']}',
        items: <Map<String, dynamic>>[for (final dynamic i in (b['items'] as List<dynamic>? ?? <dynamic>[])) <String, dynamic>{'product_id': (i as Map)['product_id'], 'qty_per_unit': numOf(i['qty_per_unit']), 'scrap_pct': numOf(i['scrap_pct'])}],
        notes: b['notes'] as String?,
        active: false,
      );
      say(context.tr('تم إيقاف القائمة.'));
      await _load();
    }, lock: true);
  }

  Future<void> _createOrder() async {
    final double q = double.tryParse(_oQty.text) ?? 0;
    if (_oBom.isEmpty || q <= 0 || _oRaw.isEmpty || _oFin.isEmpty) return say(context.tr('اختار قائمة المواد والمخزنين واكتب كمية إنتاج صحيحة.'), error: true);
    if (_ctx.hasBranches && _oBranch.isEmpty) return say(context.tr('اختار الفرع لأمر الإنتاج.'), error: true);
    await guard(() async {
      final Map<String, dynamic> d = await _repo.createMfgOrder(<String, dynamic>{
        'p_bom_id': _oBom,
        'p_branch_id': _oBranch.isEmpty ? null : _oBranch,
        'p_raw_warehouse_id': _oRaw,
        'p_finished_warehouse_id': _oFin,
        'p_planned_qty': q,
        'p_due_at': _due?.toUtc().toIso8601String(),
        'p_notes': _oNotes.text.trim().isEmpty ? null : _oNotes.text.trim(),
      });
      say('${context.tr('تم إنشاء أمر الإنتاج')} ${d['order_no'] ?? ''} ${context.tr('كمسودة. راجع الخامات ثم اعتمده.')}');
      setState(() {
        _oBom = '';
        _oRaw = '';
        _oFin = '';
        _oQty.text = '1';
        _oNotes.clear();
        _due = null;
      });
      await _load();
    }, lock: true);
  }

  Future<void> _action(Map<String, dynamic> o, String a) async {
    if (a == 'cancel' && !await confirm('إلغاء أمر الإنتاج قبل بدء الصرف؟')) return;
    await guard(() async {
      await _repo.mfgAction(a, '${o['id']}');
      say(a == 'approve' ? context.tr('تم اعتماد أمر الإنتاج.') : a == 'start' ? context.tr('بدأ الإنتاج وتم صرف الخامات من المخزن.') : context.tr('تم إلغاء المسودة/الأمر المعتمد.'));
      await _load();
    }, lock: true);
  }

  Future<void> _complete(Map<String, dynamic> o) async {
    final List<dynamic> items = (o['items'] as List<dynamic>?) ?? <dynamic>[];
    final Map<String, TextEditingController> used = <String, TextEditingController>{for (final dynamic i in items) '${(i as Map)['product_id']}': TextEditingController(text: '${i['qty_issued'] ?? 0}')};
    final TextEditingController prod = TextEditingController(text: '${o['planned_qty']}'), labor = TextEditingController(text: '0'), other = TextEditingController(text: '0');
    String acct = _accts.where((Map<String, dynamic> a) => a['code'] == '1110').map((Map<String, dynamic> a) => '${a['id']}').firstOrNull ?? (_accts.isEmpty ? '' : '${_accts.first['id']}');
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext dc) => StatefulBuilder(
        builder: (BuildContext dc, void Function(void Function()) set) => AlertDialog(
          title: Text('${dc.tr('إتمام أمر الإنتاج')} ${o['order_no']}'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
              Text(dc.tr('سجّل الاستهلاك الفعلي لكل خامة. سيتم إرجاع الفائض للمخزن، وصرف أي زيادة بعد فحص الرصيد، ثم ترحيل تكلفة المنتج التام محاسبياً.')),
              for (final dynamic i in items) labeledField(used['${(i as Map)['product_id']}']!, '${i['product_name']} — ${dc.tr('المصروف')} ${i['qty_issued'] ?? 0}', num: true),
              labeledField(prod, dc.tr('الكمية المنتجة'), num: true),
              labeledField(labor, dc.tr('تكلفة العمالة'), num: true),
              labeledField(other, dc.tr('مصروفات تشغيل أخرى'), num: true),
              dropdown<String>(dc, label: dc.tr('حساب دفع المصروفات الأخرى'), value: acct, items: <DropdownMenuItem<String>>[for (final Map<String, dynamic> a in _accts) DropdownMenuItem<String>(value: '${a['id']}', child: Text('${a['code']} — ${a['name']}', overflow: TextOverflow.ellipsis))], onChanged: (String? v) => set(() => acct = v ?? '')),
            ]),
          ),
          actions: <Widget>[TextButton(onPressed: () => Navigator.pop(dc, false), child: Text(dc.tr('رجوع'))), FilledButton(onPressed: () => Navigator.pop(dc, true), child: Text(dc.tr('إتمام وترحيل التكلفة')))],
        ),
      ),
    );
    final double pq = double.tryParse(prod.text) ?? 0;
    final List<Map<String, dynamic>> mats = <Map<String, dynamic>>[for (final MapEntry<String, TextEditingController> e in used.entries) <String, dynamic>{'product_id': e.key, 'qty_used': double.tryParse(e.value.text) ?? -1}];
    final String lc = labor.text, oc = other.text;
    for (final TextEditingController c in <TextEditingController>[...used.values, prod, labor, other]) {
      c.dispose();
    }
    if (ok != true) return;
    if (!(pq > 0) || pq > numOf(o['planned_qty'])) return say(context.tr('كمية المنتج التام يجب أن تكون أكبر من صفر ولا تتجاوز الكمية المخططة.'), error: true);
    if (mats.any((Map<String, dynamic> m) => (m['qty_used'] as double) < 0)) return say(context.tr('كمية الخامات المستخدمة لا يمكن أن تكون سالبة.'), error: true);
    await guard(() async {
      final Map<String, dynamic> d = await _repo.completeMfg(<String, dynamic>{
        'p_order_id': o['id'],
        'p_material_actual': mats,
        'p_produced_qty': pq,
        'p_labor_cost': toMinor(lc.isEmpty ? '0' : lc),
        'p_other_cost': toMinor(oc.isEmpty ? '0' : oc),
        'p_other_payment_account_id': acct.isEmpty ? null : acct,
      });
      say('${context.tr('اكتمل الإنتاج. التكلفة الإجمالية')}: ${fmt(numOf(d['total_cost']).toInt(), _ctx.currency)}، ${context.tr('وتكلفة الوحدة')}: ${fmt(numOf(d['unit_cost']).toInt(), _ctx.currency)}${d['journal_id'] != null ? ' — ${context.tr('تم ترحيل قيد المخزون والإنتاج تلقائياً.')}' : ''}');
      await _load();
    }, lock: true);
  }

  @override
  Widget build(BuildContext context) {
    if (!_canManage) return Scaffold(appBar: AppBar(title: Text(context.tr('التصنيع'))), body: Center(child: Text(context.tr('ليس لديك صلاحية إدارة التصنيع.'))));
    final List<Map<String, dynamic>> active = _boms.where((Map<String, dynamic> b) => b['is_active'] == true).toList();
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('إدارة التصنيع والإنتاج')), actions: <Widget>[IconButton(icon: const Icon(Icons.refresh), onPressed: _load)]),
      body: ListView(padding: const EdgeInsets.all(14), children: <Widget>[
        Text(context.tr('قائمة المواد تحدد استهلاك الخامات لكل وحدة. عند بدء الأمر تُصرف الخامات، وعند الإتمام تُسجل الكميات المستخدمة فعلياً وتُعاد غير المستخدمة، ويُضاف المنتج التام للمخزون مع قيد محاسبي للتكلفة.')),
        const SizedBox(height: 8),
        SegmentedButton<bool>(
          segments: <ButtonSegment<bool>>[
            if (_canOrders) ButtonSegment<bool>(value: false, label: Text('${context.tr('أوامر الإنتاج')} (${_orders.length})')),
            if (_canBoms) ButtonSegment<bool>(value: true, label: Text('${context.tr('قوائم المواد')} (${_boms.length})')),
          ],
          selected: <bool>{_bomsMode},
          onSelectionChanged: (Set<bool> s) => setState(() => _bomsMode = s.first),
        ),
        if (_bomsMode && _canBoms) ..._bomSection(context),
        if (!_bomsMode && _canOrders) ..._orderSection(context, active),
      ]),
    );
  }

  List<Widget> _bomSection(BuildContext context) => <Widget>[
        SectionCard(
          title: _bomId.isEmpty ? context.tr('قائمة مواد جديدة (BOM)') : context.tr('تعديل قائمة المواد'),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
            labeledField(_bomName, context.tr('اسم القائمة')),
            dropdown<String>(context, label: context.tr('المنتج التام'), value: _finished, items: <DropdownMenuItem<String>>[for (final Map<String, dynamic> p in _products) DropdownMenuItem<String>(value: '${p['id']}', child: Text('${p['name']} · ${p['sku'] ?? ''}', overflow: TextOverflow.ellipsis))], onChanged: (String? v) => setState(() {
                  _finished = v ?? '';
                  for (final _BomItem i in _items) {
                    if (i.productId == _finished) i.productId = '';
                  }
                })),
            Text(context.tr('الخامات لكل وحدة منتج'), style: const TextStyle(fontWeight: FontWeight.w700)),
            for (int n = 0; n < _items.length; n++)
              Card(
                elevation: 0,
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Column(children: <Widget>[
                    dropdown<String>(context, label: context.tr('الخامة'), value: _items[n].productId, items: <DropdownMenuItem<String>>[for (final Map<String, dynamic> p in _products.where((Map<String, dynamic> p) => p['id'] != _finished)) DropdownMenuItem<String>(value: '${p['id']}', child: Text('${p['name']} · ${p['sku'] ?? ''}', overflow: TextOverflow.ellipsis))], onChanged: (String? v) => setState(() => _items[n].productId = v ?? '')),
                    Row(children: <Widget>[Expanded(child: labeledField(_items[n].qty, context.tr('الكمية'), num: true)), const SizedBox(width: 8), Expanded(child: labeledField(_items[n].scrap, context.tr('هالك %'), num: true)), IconButton(icon: const Icon(Icons.delete_outline), onPressed: _items.length == 1 ? null : () => setState(() => _items.removeAt(n).dispose()))]),
                  ]),
                ),
              ),
            OutlinedButton.icon(icon: const Icon(Icons.add), label: Text(context.tr('إضافة خامة')), onPressed: () => setState(() => _items.add(_BomItem()))),
            const SizedBox(height: 8),
            labeledField(_bomNotes, context.tr('ملاحظات التشغيل / المواصفات'), lines: 2),
            Row(children: <Widget>[Expanded(child: FilledButton(onPressed: busy ? null : _saveBom, child: Text(busy ? '…' : context.tr('حفظ قائمة المواد')))), if (_bomId.isNotEmpty) TextButton(onPressed: _resetBom, child: Text(context.tr('إلغاء التعديل')))]),
          ]),
        ),
        SectionCard(
          title: context.tr('قوائم المواد المسجلة'),
          child: _boms.isEmpty
              ? Text(context.tr('لا توجد قوائم مواد بعد.'))
              : Column(children: <Widget>[
                  for (final Map<String, dynamic> b in _boms)
                    Card(
                      elevation: 0,
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                          Text('${b['name']}  •  ${b['is_active'] == true ? context.tr('نشطة') : context.tr('موقوفة')}  •  ${context.tr('إصدار')} ${b['version']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                          Text('${context.tr('المنتج التام')}: ${b['finished_product_name']}'),
                          for (final dynamic i in (b['items'] as List<dynamic>? ?? <dynamic>[])) Text('• ${(i as Map)['product_name']}: ${i['qty_per_unit']} ${i['unit'] ?? ''}  (${i['scrap_pct'] ?? 0}%)'),
                          Wrap(children: <Widget>[TextButton(onPressed: () => _editBom(b), child: Text(context.tr('تعديل / إصدار جديد'))), if (b['is_active'] == true) TextButton(onPressed: busy ? null : () => _deactivate(b), child: Text(context.tr('إيقاف')))]),
                        ]),
                      ),
                    ),
                ]),
        ),
      ];

  List<Widget> _orderSection(BuildContext context, List<Map<String, dynamic>> active) => <Widget>[
        SectionCard(
          title: context.tr('إنشاء أمر إنتاج'),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
            dropdown<String>(context, label: context.tr('قائمة المواد'), value: _oBom, items: <DropdownMenuItem<String>>[for (final Map<String, dynamic> b in active) DropdownMenuItem<String>(value: '${b['id']}', child: Text('${b['name']} — ${b['finished_product_name']}', overflow: TextOverflow.ellipsis))], onChanged: (String? v) => setState(() => _oBom = v ?? '')),
            if (_ctx.hasBranches) dropdown<String>(context, label: context.tr('الفرع'), value: _oBranch, items: <DropdownMenuItem<String>>[for (final Branch b in _ctx.branches) DropdownMenuItem<String>(value: b.id, child: Text(b.name))], onChanged: (String? v) => setState(() {
                  _oBranch = v ?? '';
                  _oRaw = '';
                  _oFin = '';
                })),
            dropdown<String>(context, label: context.tr('مخزن الخامات'), value: _oRaw, items: <DropdownMenuItem<String>>[for (final Map<String, dynamic> w in _orderWhs) DropdownMenuItem<String>(value: '${w['id']}', child: Text('${w['name']}'))], onChanged: (String? v) => setState(() => _oRaw = v ?? '')),
            dropdown<String>(context, label: context.tr('مخزن المنتج التام'), value: _oFin, items: <DropdownMenuItem<String>>[for (final Map<String, dynamic> w in _orderWhs) DropdownMenuItem<String>(value: '${w['id']}', child: Text('${w['name']}'))], onChanged: (String? v) => setState(() => _oFin = v ?? '')),
            labeledField(_oQty, context.tr('الكمية المخططة'), num: true),
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(_due == null ? context.tr('موعد التسليم المستهدف (اختياري)') : dateStr(_due!.toIso8601String())),
              trailing: const Icon(Icons.event),
              onTap: () async {
                final DateTime? d = await showDatePicker(context: context, initialDate: DateTime.now(), firstDate: DateTime.now().subtract(const Duration(days: 1)), lastDate: DateTime.now().add(const Duration(days: 730)));
                if (d != null) setState(() => _due = d);
              },
            ),
            labeledField(_oNotes, context.tr('ملاحظات أمر الإنتاج'), lines: 2),
            FilledButton(onPressed: busy || active.isEmpty ? null : _createOrder, child: Text(busy ? '…' : context.tr('إنشاء أمر إنتاج كمسودة'))),
          ]),
        ),
        SectionCard(
          title: '${context.tr('أوامر الإنتاج')} (${_orders.length})',
          child: _orders.isEmpty
              ? Text(context.tr('لا توجد أوامر إنتاج مسجلة بعد.'))
              : Column(children: <Widget>[
                  for (final Map<String, dynamic> o in _orders)
                    Card(
                      elevation: 0,
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                          Text('${o['order_no']}  •  ${context.tr(_status['${o['status']}'] ?? '${o['status']}')}', style: const TextStyle(fontWeight: FontWeight.w800)),
                          Text('${o['finished_product_name']}  (${o['bom_name']})'),
                          Text('${_branchLabel(o['branch_id'])} — ${context.tr('خامات')}: ${o['raw_warehouse_name']} ← ${context.tr('تام')}: ${o['finished_warehouse_name']}'),
                          Text('${context.tr('المخطط / المنتج')}: ${o['planned_qty']} / ${o['produced_qty']} ${o['finished_unit'] ?? ''}'),
                          Text('${context.tr('التكلفة')}: ${fmt(numOf(o['total_cost'] ?? o['material_cost']).toInt(), _ctx.currency)}  •  ${context.tr('تكلفة الوحدة')}: ${fmt(numOf(o['unit_cost']).toInt(), _ctx.currency)}  •  ${o['entry_no'] != null ? '${context.tr('قيد')}: ${o['entry_no']}' : context.tr('لم يرحّل بعد')}'),
                          if (o['due_at'] != null) Text('${context.tr('مطلوب')} ${dateStr(o['due_at'])}'),
                          Wrap(spacing: 8, children: <Widget>[
                            if (o['status'] == 'draft') ...<Widget>[OutlinedButton(onPressed: busy ? null : () => _action(o, 'approve'), child: Text(context.tr('اعتماد'))), TextButton(onPressed: busy ? null : () => _action(o, 'cancel'), child: Text(context.tr('إلغاء')))],
                            if (o['status'] == 'approved') ...<Widget>[FilledButton(onPressed: busy ? null : () => _action(o, 'start'), child: Text(context.tr('بدء وصرف الخامات'))), TextButton(onPressed: busy ? null : () => _action(o, 'cancel'), child: Text(context.tr('إلغاء')))],
                            if (o['status'] == 'in_progress') FilledButton(onPressed: () => _complete(o), child: Text(context.tr('تسجيل الإنتاج التام'))),
                          ]),
                        ]),
                      ),
                    ),
                  if (_orders.any((Map<String, dynamic> o) => o['status'] == 'in_progress')) Text(context.tr('بعد بدء صرف الخامات لا يمكن إلغاء الأمر من هذه الشاشة؛ سجّل كمية المنتج التام الفعلية حتى تظهر تكلفة الهالك ضمن تكلفة الوحدة.')),
                ]),
        ),
      ];
}
