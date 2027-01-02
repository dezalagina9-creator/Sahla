// الأصول والصيانة (مطابق لـ Maintenance.tsx): سجل أصول + أوامر صيانة (اعتماد، بدء وصرف قطع، إتمام وترحيل التكلفة).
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

const Map<String, String> _status = <String, String>{'draft': 'مسودة', 'approved': 'معتمد', 'in_progress': 'قيد التنفيذ', 'completed': 'مكتمل', 'cancelled': 'ملغي'};
const Map<String, String> _prio = <String, String>{'low': 'منخفض', 'normal': 'عادي', 'high': 'مرتفع', 'urgent': 'عاجل'};

class MaintenanceScreen extends ConsumerStatefulWidget {
  const MaintenanceScreen({super.key, this.initialAssets = false});
  final bool initialAssets;
  @override
  ConsumerState<MaintenanceScreen> createState() => _S();
}

class _Part {
  _Part([this.productId = '']) : qty = TextEditingController(text: '1');
  String productId;
  final TextEditingController qty;
}

class _S extends ConsumerState<MaintenanceScreen> with ActState<MaintenanceScreen> {
  late final ActivityRepository _repo;
  late final SessionContext _ctx;
  List<Map<String, dynamic>> _assets = <Map<String, dynamic>>[], _orders = <Map<String, dynamic>>[], _products = <Map<String, dynamic>>[], _whs = <Map<String, dynamic>>[], _techs = <Map<String, dynamic>>[], _accts = <Map<String, dynamic>>[];
  late bool _assetsMode = widget.initialAssets;
  String _aId = '', _aBranch = '';
  final Map<String, TextEditingController> _a = <String, TextEditingController>{for (final String k in <String>['tag', 'name', 'cat', 'serial', 'model', 'loc', 'buy', 'warranty', 'notes']) k: TextEditingController()};
  String _oAsset = '', _oType = 'corrective', _oPrio = 'normal', _oTech = '', _oWh = '';
  final TextEditingController _oDesc = TextEditingController();
  DateTime? _planned, _due;
  final List<_Part> _parts = <_Part>[];

  bool get _canManage => <String>['cfo', 'branch_manager'].contains(_ctx.profile.role.wire);
  bool get _canAssets => _ctx.canOpen('maintenance_assets');
  bool get _canOrders => _ctx.canOpen('maintenance_orders');

  @override
  void initState() {
    super.initState();
    _repo = ref.read(activityRepositoryProvider);
    _ctx = ref.read(sessionContextProvider)!;
    _aBranch = _ctx.branches.firstOrNull?.id ?? '';
    if (_assetsMode && !_canAssets) _assetsMode = false;
    if (!_assetsMode && !_canOrders) _assetsMode = true;
    unawaited(_load());
  }

  @override
  void dispose() {
    for (final TextEditingController c in <TextEditingController>[..._a.values, _oDesc, ..._parts.map((_Part p) => p.qty)]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() => guard(() async {
        final List<Map<String, dynamic>> as = await _repo.assets(), ps = await _repo.activeProducts();
        List<Map<String, dynamic>> o = <Map<String, dynamic>>[], w = <Map<String, dynamic>>[], t = <Map<String, dynamic>>[], pay = <Map<String, dynamic>>[];
        if (_canOrders) {
          o = await _repo.mtnOrders();
          w = await _repo.mtnWarehouses();
          t = await _repo.technicians();
          pay = await _repo.mtnPaymentAccounts();
        }
        if (mounted) setState(() {
          _assets = as;
          _products = ps;
          _orders = o;
          _whs = w;
          _techs = t;
          _accts = pay;
        });
      });

  Map<String, dynamic>? get _selAsset => _assets.where((Map<String, dynamic> a) => a['id'] == _oAsset).firstOrNull;
  bool _inBranch(Object? rowBranch) {
    final Object? b = _selAsset?['branch_id'];
    return rowBranch == b || (_ctx.profile.role.wire == 'cfo' && b != null && rowBranch == null);
  }

  String _branchLabel(Object? id) => _ctx.branches.where((Branch b) => b.id == id).map((Branch b) => b.name).firstOrNull ?? (id != null ? context.tr('فرع') : context.tr('بدون فروع'));

  void _clearAsset() {
    for (final TextEditingController c in _a.values) {
      c.clear();
    }
    setState(() {
      _aId = '';
      _aBranch = _ctx.branches.firstOrNull?.id ?? '';
    });
  }

  Future<void> _saveAsset() async {
    if (_a['tag']!.text.trim().isEmpty || _a['name']!.text.trim().isEmpty) return say(context.tr('رقم الأصل واسمه مطلوبان.'), error: true);
    if (_ctx.hasBranches && _aBranch.isEmpty) return say(context.tr('اختار الفرع للأصل.'), error: true);
    String? n(String k) => _a[k]!.text.trim().isEmpty ? null : _a[k]!.text.trim();
    await guard(() async {
      await _repo.saveAsset(<String, dynamic>{
        'p_asset_id': _aId.isEmpty ? null : _aId,
        'p_branch_id': _aBranch.isEmpty ? null : _aBranch,
        'p_asset_tag': _a['tag']!.text.trim(),
        'p_name': _a['name']!.text.trim(),
        'p_category': n('cat'),
        'p_serial_number': n('serial'),
        'p_model': n('model'),
        'p_location': n('loc'),
        'p_purchase_date': n('buy'),
        'p_warranty_until': n('warranty'),
        'p_notes': n('notes'),
      });
      say(context.tr('تم حفظ بيانات الأصل.'));
      _clearAsset();
      await _load();
    }, lock: true);
  }

  void _editAsset(Map<String, dynamic> x) {
    setState(() {
      _aId = '${x['id']}';
      _aBranch = '${x['branch_id'] ?? ''}';
      _a['tag']!.text = '${x['asset_tag']}';
      _a['name']!.text = '${x['name']}';
      _a['cat']!.text = '${x['category'] ?? ''}';
      _a['serial']!.text = '${x['serial_number'] ?? ''}';
      _a['model']!.text = '${x['model'] ?? ''}';
      _a['loc']!.text = '${x['location'] ?? ''}';
      _a['buy']!.text = '${x['purchase_date'] ?? ''}';
      _a['warranty']!.text = '${x['warranty_until'] ?? ''}';
      _a['notes']!.text = '${x['notes'] ?? ''}';
      _assetsMode = true;
    });
  }

  Future<void> _assetStatus(Map<String, dynamic> x, String s) async {
    if (!await confirm(s == 'retired' ? 'تأكيد إخراج الأصل من الخدمة؟' : 'تأكيد إيقاف الأصل مؤقتاً؟')) return;
    await guard(() async {
      await _repo.setAssetStatus('${x['id']}', s);
      say(s == 'retired' ? context.tr('تم إخراج الأصل من الخدمة.') : context.tr('تم إيقاف الأصل.'));
      await _load();
    }, lock: true);
  }

  Future<void> _createOrder() async {
    if (_oAsset.isEmpty || _oDesc.text.trim().isEmpty || _oWh.isEmpty) return say(context.tr('اختار الأصل ومخزن قطع الغيار واكتب وصف العطل أو الصيانة.'), error: true);
    if (_parts.any((_Part p) => p.productId.isEmpty || !((double.tryParse(p.qty.text) ?? 0) > 0))) return say(context.tr('راجع قطع الغيار والكميات.'), error: true);
    if (_parts.map((_Part p) => p.productId).toSet().length != _parts.length) return say(context.tr('لا تكرر نفس قطعة الغيار في أكثر من سطر.'), error: true);
    await guard(() async {
      final Map<String, dynamic> d = await _repo.createMtnOrder(<String, dynamic>{
        'p_asset_id': _oAsset,
        'p_maintenance_type': _oType,
        'p_priority': _oPrio,
        'p_description': _oDesc.text.trim(),
        'p_assigned_employee_id': _oTech.isEmpty ? null : _oTech,
        'p_warehouse_id': _oWh,
        'p_planned_at': _planned?.toUtc().toIso8601String(),
        'p_due_at': _due?.toUtc().toIso8601String(),
        'p_parts': <Map<String, dynamic>>[for (final _Part p in _parts) <String, dynamic>{'product_id': p.productId, 'qty_planned': double.parse(p.qty.text)}],
      });
      say('${context.tr('تم إنشاء أمر الصيانة')} ${d['order_no'] ?? ''} ${context.tr('كمسودة.')}');
      _oDesc.clear();
      setState(() {
        _oAsset = '';
        _oWh = '';
        _oTech = '';
        _planned = null;
        _due = null;
        _parts.clear();
      });
      await _load();
    }, lock: true);
  }

  Future<void> _action(Map<String, dynamic> o, String a) async {
    if (a == 'cancel' && !await confirm('إلغاء أمر الصيانة قبل بدء التنفيذ؟')) return;
    await guard(() async {
      await _repo.mtnAction(a, '${o['id']}');
      say(a == 'approve' ? context.tr('تم اعتماد أمر الصيانة.') : a == 'start' ? context.tr('بدأ التنفيذ وتم صرف قطع الغيار المخططة.') : context.tr('تم إلغاء الأمر قبل التنفيذ.'));
      await _load();
    }, lock: true);
  }

  Future<void> _complete(Map<String, dynamic> o) async {
    final List<dynamic> items = (o['items'] as List<dynamic>?) ?? <dynamic>[];
    final Map<String, TextEditingController> used = <String, TextEditingController>{for (final dynamic i in items) '${(i as Map)['product_id']}': TextEditingController(text: '${i['qty_issued'] ?? 0}')};
    final TextEditingController labor = TextEditingController(text: '0'), other = TextEditingController(text: '0');
    String acct = _accts.where((Map<String, dynamic> a) => a['code'] == '1110').map((Map<String, dynamic> a) => '${a['id']}').firstOrNull ?? (_accts.isEmpty ? '' : '${_accts.first['id']}');
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext dc) => StatefulBuilder(
        builder: (BuildContext dc, void Function(void Function()) set) => AlertDialog(
          title: Text('${dc.tr('إتمام أمر الصيانة')} ${o['order_no']}'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
              Text(dc.tr('أدخل الكمية المستخدمة فعلياً. سيتم إعادة الكمية غير المستخدمة للمخزن، وأي زيادة ستُصرف بعد التحقق من الرصيد.')),
              for (final dynamic i in items) labeledField(used['${(i as Map)['product_id']}']!, '${i['product_name']} — ${dc.tr('مخطط/مصروف')} ${i['qty_planned']}/${i['qty_issued']}', num: true),
              labeledField(labor, dc.tr('تكلفة العمالة'), num: true),
              labeledField(other, dc.tr('مصروفات أخرى'), num: true),
              dropdown<String>(dc, label: dc.tr('حساب دفع المصروفات الأخرى'), value: acct, items: <DropdownMenuItem<String>>[for (final Map<String, dynamic> a in _accts) DropdownMenuItem<String>(value: '${a['id']}', child: Text('${a['code']} — ${a['name']}', overflow: TextOverflow.ellipsis))], onChanged: (String? v) => set(() => acct = v ?? '')),
            ]),
          ),
          actions: <Widget>[TextButton(onPressed: () => Navigator.pop(dc, false), child: Text(dc.tr('رجوع'))), FilledButton(onPressed: () => Navigator.pop(dc, true), child: Text(dc.tr('إتمام وترحيل التكلفة')))],
        ),
      ),
    );
    final List<Map<String, dynamic>> parts = <Map<String, dynamic>>[for (final MapEntry<String, TextEditingController> e in used.entries) <String, dynamic>{'product_id': e.key, 'qty_used': double.tryParse(e.value.text) ?? -1}];
    final String lc = labor.text, oc = other.text;
    for (final TextEditingController c in <TextEditingController>[...used.values, labor, other]) {
      c.dispose();
    }
    if (ok != true) return;
    if (parts.any((Map<String, dynamic> p) => (p['qty_used'] as double) < 0)) return say(context.tr('كمية الاستخدام الفعلية لا يمكن أن تكون سالبة.'), error: true);
    final int l = toMinor(lc.isEmpty ? '0' : lc), x = toMinor(oc.isEmpty ? '0' : oc);
    if (l < 0 || x < 0) return say(context.tr('التكاليف لا يمكن أن تكون سالبة.'), error: true);
    await guard(() async {
      final Map<String, dynamic> d = await _repo.completeMtn(<String, dynamic>{'p_order_id': o['id'], 'p_parts_actual': parts, 'p_labor_cost': l, 'p_other_cost': x, 'p_other_payment_account_id': acct.isEmpty ? null : acct});
      say('${context.tr('اكتملت الصيانة. إجمالي التكلفة')}: ${fmt(numOf(d['total_cost']).toInt(), _ctx.currency)}${d['journal_id'] != null ? ' — ${context.tr('تم ترحيل قيد محاسبي تلقائي.')}' : ''}');
      await _load();
    }, lock: true);
  }

  Future<DateTime?> _pick() => showDatePicker(context: context, initialDate: DateTime.now(), firstDate: DateTime.now().subtract(const Duration(days: 30)), lastDate: DateTime.now().add(const Duration(days: 1095)));

  @override
  Widget build(BuildContext context) {
    if (!_canManage) return Scaffold(appBar: AppBar(title: Text(context.tr('الصيانة'))), body: Center(child: Text(context.tr('ليس لديك صلاحية إدارة الصيانة.'))));
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('إدارة الأصول والصيانة')), actions: <Widget>[IconButton(icon: const Icon(Icons.refresh), onPressed: _load)]),
      body: ListView(padding: const EdgeInsets.all(14), children: <Widget>[
        Text(context.tr('سجل المعدات مرتبط بأوامر الصيانة والمخزون. عند بدء الأمر تُصرف قطع الغيار، وعند الإتمام تُسجل الكميات المستخدمة وتُعاد غير المستخدمة، ثم تُرحّل التكلفة إلى حساب الصيانة 6600.')),
        const SizedBox(height: 8),
        SegmentedButton<bool>(
          segments: <ButtonSegment<bool>>[
            if (_canAssets) ButtonSegment<bool>(value: true, label: Text('${context.tr('الأصول والمعدات')} (${_assets.length})')),
            if (_canOrders) ButtonSegment<bool>(value: false, label: Text('${context.tr('أوامر الصيانة')} (${_orders.length})')),
          ],
          selected: <bool>{_assetsMode},
          onSelectionChanged: (Set<bool> s) => setState(() => _assetsMode = s.first),
        ),
        if (_assetsMode && _canAssets) ..._assetSection(context),
        if (!_assetsMode && _canOrders) ..._orderSection(context),
      ]),
    );
  }

  List<Widget> _assetSection(BuildContext context) => <Widget>[
        SectionCard(
          title: _aId.isEmpty ? context.tr('تسجيل أصل / معدة جديدة') : context.tr('تعديل أصل'),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
            labeledField(_a['tag']!, context.tr('كود الأصل'), ltr: true),
            labeledField(_a['name']!, context.tr('اسم المعدة')),
            if (_ctx.hasBranches) dropdown<String>(context, label: context.tr('الفرع'), value: _aBranch, items: <DropdownMenuItem<String>>[for (final Branch b in _ctx.branches) DropdownMenuItem<String>(value: b.id, child: Text(b.name))], onChanged: (String? v) => setState(() => _aBranch = v ?? '')),
            labeledField(_a['cat']!, context.tr('التصنيف')),
            labeledField(_a['serial']!, context.tr('الرقم المسلسل'), ltr: true),
            labeledField(_a['model']!, context.tr('الموديل')),
            labeledField(_a['loc']!, context.tr('الموقع داخل الفرع')),
            labeledField(_a['buy']!, '${context.tr('تاريخ الشراء')} (YYYY-MM-DD)', ltr: true),
            labeledField(_a['warranty']!, '${context.tr('نهاية الضمان')} (YYYY-MM-DD)', ltr: true),
            labeledField(_a['notes']!, context.tr('ملاحظات الأصل'), lines: 2),
            Row(children: <Widget>[Expanded(child: FilledButton(onPressed: busy ? null : _saveAsset, child: Text(busy ? '…' : context.tr('حفظ الأصل')))), if (_aId.isNotEmpty) TextButton(onPressed: _clearAsset, child: Text(context.tr('إلغاء التعديل')))]),
          ]),
        ),
        SectionCard(
          title: '${context.tr('سجل الأصول')} (${_assets.length})',
          child: _assets.isEmpty
              ? Text(context.tr('لا توجد أصول مسجلة بعد.'))
              : Column(children: <Widget>[
                  for (final Map<String, dynamic> a in _assets)
                    Card(
                      elevation: 0,
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                          Text('${a['asset_tag']} — ${a['name']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                          Text('${a['category'] ?? '—'} • ${a['location'] ?? '—'} • ${_branchLabel(a['branch_id'])}'),
                          Text('${a['serial_number'] ?? context.tr('بدون مسلسل')} • ${a['model'] ?? context.tr('بدون موديل')}'),
                          Text('${context.tr('الضمان')}: ${a['warranty_until'] != null ? dateStr(a['warranty_until']) : '—'} • ${a['status'] == 'active' ? context.tr('نشط') : a['status'] == 'inactive' ? context.tr('موقوف') : context.tr('خارج الخدمة')} • ${context.tr('أوامر مفتوحة')}: ${a['open_orders'] ?? 0}'),
                          Wrap(children: <Widget>[
                            TextButton(onPressed: () => _editAsset(a), child: Text(context.tr('تعديل'))),
                            if (_canOrders && a['status'] == 'active') TextButton(onPressed: () => setState(() {
                                  _oAsset = '${a['id']}';
                                  _oWh = '';
                                  _oTech = '';
                                  _assetsMode = false;
                                }), child: Text(context.tr('أمر صيانة'))),
                            if (a['status'] == 'active') TextButton(onPressed: busy ? null : () => _assetStatus(a, 'inactive'), child: Text(context.tr('إيقاف'))),
                            if (a['status'] != 'retired') TextButton(onPressed: busy ? null : () => _assetStatus(a, 'retired'), child: Text(context.tr('إخراج من الخدمة'))),
                          ]),
                        ]),
                      ),
                    ),
                ]),
        ),
      ];

  List<Widget> _orderSection(BuildContext context) => <Widget>[
        SectionCard(
          title: context.tr('إنشاء أمر صيانة'),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
            dropdown<String>(context, label: context.tr('الأصل / المعدة'), value: _oAsset, items: <DropdownMenuItem<String>>[for (final Map<String, dynamic> a in _assets.where((Map<String, dynamic> a) => a['status'] == 'active')) DropdownMenuItem<String>(value: '${a['id']}', child: Text('${a['asset_tag']} — ${a['name']}', overflow: TextOverflow.ellipsis))], onChanged: (String? v) => setState(() {
                  _oAsset = v ?? '';
                  _oWh = '';
                  _oTech = '';
                })),
            dropdown<String>(context, label: context.tr('نوع الصيانة'), value: _oType, items: <DropdownMenuItem<String>>[DropdownMenuItem<String>(value: 'corrective', child: Text(context.tr('تصحيحية / عطل'))), DropdownMenuItem<String>(value: 'preventive', child: Text(context.tr('وقائية / دورية')))], onChanged: (String? v) => setState(() => _oType = v ?? 'corrective')),
            dropdown<String>(context, label: context.tr('الأولوية'), value: _oPrio, items: <DropdownMenuItem<String>>[for (final MapEntry<String, String> e in _prio.entries) DropdownMenuItem<String>(value: e.key, child: Text(context.tr(e.value)))], onChanged: (String? v) => setState(() => _oPrio = v ?? 'normal')),
            labeledField(_oDesc, context.tr('وصف العطل أو أعمال الصيانة'), lines: 3),
            dropdown<String>(context, label: context.tr('الفني المسؤول'), value: _oTech, items: <DropdownMenuItem<String>>[DropdownMenuItem<String>(value: '', child: Text(context.tr('غير محدد'))), for (final Map<String, dynamic> e in _techs.where((Map<String, dynamic> e) => _inBranch(e['branch_id']))) DropdownMenuItem<String>(value: '${e['id']}', child: Text('${e['name']}${e['job_title'] != null ? ' — ${e['job_title']}' : ''}'))], onChanged: (String? v) => setState(() => _oTech = v ?? '')),
            dropdown<String>(context, label: context.tr('مخزن قطع الغيار'), value: _oWh, items: <DropdownMenuItem<String>>[for (final Map<String, dynamic> w in _whs.where((Map<String, dynamic> w) => _inBranch(w['branch_id']))) DropdownMenuItem<String>(value: '${w['id']}', child: Text('${w['name']}'))], onChanged: (String? v) => setState(() => _oWh = v ?? '')),
            ListTile(dense: true, contentPadding: EdgeInsets.zero, title: Text(_planned == null ? context.tr('موعد التنفيذ (اختياري)') : dateStr(_planned!.toIso8601String())), trailing: const Icon(Icons.event), onTap: () async {
              final DateTime? d = await _pick();
              if (d != null) setState(() => _planned = d);
            }),
            ListTile(dense: true, contentPadding: EdgeInsets.zero, title: Text(_due == null ? context.tr('الموعد المستهدف للانتهاء (اختياري)') : dateStr(_due!.toIso8601String())), trailing: const Icon(Icons.event_available), onTap: () async {
              final DateTime? d = await _pick();
              if (d != null) setState(() => _due = d);
            }),
            Text(context.tr('قطع الغيار المخططة'), style: const TextStyle(fontWeight: FontWeight.w700)),
            for (int n = 0; n < _parts.length; n++)
              Row(children: <Widget>[
                Expanded(flex: 3, child: dropdown<String>(context, label: context.tr('قطعة الغيار'), value: _parts[n].productId, items: <DropdownMenuItem<String>>[for (final Map<String, dynamic> p in _products) DropdownMenuItem<String>(value: '${p['id']}', child: Text('${p['name']} · ${p['sku'] ?? ''}', overflow: TextOverflow.ellipsis))], onChanged: (String? v) => setState(() => _parts[n].productId = v ?? ''))),
                const SizedBox(width: 6),
                Expanded(child: labeledField(_parts[n].qty, context.tr('الكمية'), num: true)),
                IconButton(icon: const Icon(Icons.delete_outline), onPressed: () => setState(() => _parts.removeAt(n).qty.dispose())),
              ]),
            OutlinedButton.icon(icon: const Icon(Icons.add), label: Text(context.tr('إضافة قطعة غيار')), onPressed: () => setState(() => _parts.add(_Part()))),
            const SizedBox(height: 8),
            FilledButton(onPressed: busy ? null : _createOrder, child: Text(busy ? '…' : context.tr('إنشاء أمر الصيانة'))),
          ]),
        ),
        SectionCard(
          title: '${context.tr('أوامر الصيانة')} (${_orders.length})',
          child: _orders.isEmpty
              ? Text(context.tr('لا توجد أوامر صيانة مسجلة بعد.'))
              : Column(children: <Widget>[
                  for (final Map<String, dynamic> o in _orders)
                    Card(
                      elevation: 0,
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                          Text('${o['order_no']}  •  ${context.tr(_status['${o['status']}'] ?? '${o['status']}')}', style: const TextStyle(fontWeight: FontWeight.w800)),
                          Text('${o['asset_tag']} — ${o['asset_name']}'),
                          Text('${o['description']}'),
                          Text('${o['maintenance_type'] == 'preventive' ? context.tr('وقائية') : context.tr('تصحيحية')} • ${context.tr(_prio['${o['priority']}'] ?? '')} • ${o['assigned_employee_name'] ?? context.tr('غير محدد')}'),
                          Text('${((o['items'] as List<dynamic>?) ?? <dynamic>[]).length} ${context.tr('صنف')} • ${context.tr('التكلفة')}: ${fmt(numOf(o['total_cost']).toInt(), _ctx.currency)} • ${o['entry_no'] != null ? '${context.tr('قيد')}: ${o['entry_no']}' : context.tr('لم يرحّل بعد')}'),
                          Wrap(spacing: 8, children: <Widget>[
                            if (o['status'] == 'draft') ...<Widget>[OutlinedButton(onPressed: busy ? null : () => _action(o, 'approve'), child: Text(context.tr('اعتماد'))), TextButton(onPressed: busy ? null : () => _action(o, 'cancel'), child: Text(context.tr('إلغاء')))],
                            if (o['status'] == 'approved') ...<Widget>[FilledButton(onPressed: busy ? null : () => _action(o, 'start'), child: Text(context.tr('بدء وصرف'))), TextButton(onPressed: busy ? null : () => _action(o, 'cancel'), child: Text(context.tr('إلغاء')))],
                            if (o['status'] == 'in_progress') FilledButton(onPressed: () => _complete(o), child: Text(context.tr('تسجيل الإتمام والتكلفة'))),
                          ]),
                        ]),
                      ),
                    ),
                ]),
        ),
      ];
}
