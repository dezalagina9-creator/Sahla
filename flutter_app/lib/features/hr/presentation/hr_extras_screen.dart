// السلف والقروض والمكافآت والخصومات + الإجازات — مطابق لـ HrExtras.tsx.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:sahla/core/localization/app_localizations.dart';
import 'package:sahla/core/logic/money.dart';
import 'package:sahla/core/widgets/common.dart';
import 'package:sahla/features/activities/presentation/act_common.dart';
import 'package:sahla/features/auth/domain/session_context.dart';
import 'package:sahla/features/auth/presentation/auth_controller.dart';
import 'package:sahla/features/hr/data/hr_repository.dart';

const Map<String, String> _benefitTypes = <String, String>{'advance': 'سلفة', 'loan': 'قرض', 'bonus': 'مكافأة', 'penalty': 'جزاء', 'absence_deduction': 'خصم غياب', 'late_deduction': 'خصم تأخير', 'insurance': 'تأمينات', 'other_deduction': 'خصم آخر'};
const Map<String, String> _leaveTypes = <String, String>{'annual': 'سنوية', 'sick': 'مرضية', 'unpaid': 'بدون أجر', 'emergency': 'عارضة'};

class HrExtrasScreen extends ConsumerStatefulWidget {
  const HrExtrasScreen({super.key, required this.benefits});
  final bool benefits;
  @override
  ConsumerState<HrExtrasScreen> createState() => _S();
}

class _S extends ConsumerState<HrExtrasScreen> with ActState<HrExtrasScreen> {
  late final HrRepository _repo;
  late final SessionContext _ctx;
  String? _branch, _emp;
  String _type = '', _start = DateTime.now().toIso8601String().substring(0, 10), _end = DateTime.now().toIso8601String().substring(0, 10);
  final TextEditingController _amount = TextEditingController(), _inst = TextEditingController(text: '1'), _days = TextEditingController(text: '1'), _notes = TextEditingController();
  List<Map<String, dynamic>> _emps = <Map<String, dynamic>>[], _rows = <Map<String, dynamic>>[];

  Map<String, String> get _types => widget.benefits ? _benefitTypes : _leaveTypes;

  @override
  void initState() {
    super.initState();
    _repo = ref.read(hrRepositoryProvider)!;
    _ctx = ref.read(sessionContextProvider)!;
    _type = _types.keys.first;
    _branch = _ctx.profile.branchIds.isNotEmpty ? _ctx.profile.branchIds.first : (_ctx.branches.isEmpty ? null : _ctx.branches.first.id);
    _load();
  }

  @override
  void dispose() {
    _amount.dispose();
    _inst.dispose();
    _days.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final String? b = _branch;
    if (b == null) return;
    await guard(() async {
      final List<Map<String, dynamic>> e = await _repo.branchEmployees(b), r = await _repo.extrasRows(widget.benefits, b);
      if (mounted) setState(() {
        _emps = e;
        _rows = r;
      });
    });
  }

  Future<void> _save() async {
    final String? b = _branch;
    if (b == null) return say('اختار الفرع أولاً', error: true);
    if (_emp == null || !_emps.any((Map<String, dynamic> e) => '${e['id']}' == _emp)) return say('اختار موظف من الفرع الحالي', error: true);
    final Map<String, dynamic> row;
    if (widget.benefits) {
      final Minor amount = toMinor(_amount.text);
      if (amount <= 0) return say('اكتب مبلغ صحيح', error: true);
      row = <String, dynamic>{'tenant_id': _ctx.profile.tenantId, 'branch_id': b, 'employee_id': _emp, 'item_type': _type, 'amount': amount, 'remaining_amount': amount, 'installments': (int.tryParse(_inst.text) ?? 1) < 1 ? 1 : int.parse(_inst.text), 'effective_date': _start, 'notes': _notes.text.trim().isEmpty ? null : _notes.text.trim(), 'created_by': _ctx.profile.userId};
    } else {
      final double days = double.tryParse(_days.text) ?? 0;
      if (_end.compareTo(_start) < 0 || days <= 0) return say('راجع تاريخ الإجازة وعدد الأيام', error: true);
      row = <String, dynamic>{'tenant_id': _ctx.profile.tenantId, 'branch_id': b, 'employee_id': _emp, 'leave_type': _type, 'start_date': _start, 'end_date': _end, 'days': days, 'reason': _notes.text.trim().isEmpty ? null : _notes.text.trim()};
    }
    if (await guard(() => _repo.addExtra(widget.benefits, row), lock: true)) {
      say('تم الحفظ');
      _amount.clear();
      _notes.clear();
      await _load();
    }
  }

  String _empName(Object? id) => _emps.where((Map<String, dynamic> e) => '${e['id']}' == '$id').map((Map<String, dynamic> e) => '${e['name']}').firstOrNull ?? '';

  @override
  Widget build(BuildContext context) {
    final bool ben = widget.benefits;
    return Scaffold(
      appBar: AppBar(title: Text(context.tr(ben ? 'السلف والمكافآت والخصومات' : 'الإجازات'))),
      body: ListView(padding: const EdgeInsets.all(12), children: <Widget>[
        dropdown<String>(context, label: context.tr('الفرع'), value: _branch, items: <DropdownMenuItem<String>>[for (final Branch b in _ctx.branches) DropdownMenuItem<String>(value: b.id, child: Text(b.name))], onChanged: (String? v) {
          setState(() {
            _branch = v;
            _emp = null;
          });
          _load();
        }),
        SectionCard(
            title: context.tr(ben ? 'إضافة بند' : 'طلب إجازة'),
            child: Column(children: <Widget>[
              dropdown<String>(context, label: context.tr('الموظف'), value: _emp, items: <DropdownMenuItem<String>>[for (final Map<String, dynamic> e in _emps) DropdownMenuItem<String>(value: '${e['id']}', child: Text('${e['name']}'))], onChanged: (String? v) => setState(() => _emp = v)),
              dropdown<String>(context, label: context.tr('النوع'), value: _type, items: <DropdownMenuItem<String>>[for (final MapEntry<String, String> t in _types.entries) DropdownMenuItem<String>(value: t.key, child: Text(context.tr(t.value)))], onChanged: (String? v) => setState(() => _type = v ?? _types.keys.first)),
              if (ben) ...<Widget>[
                labeledField(_amount, context.tr('المبلغ'), num: true, ltr: true),
                labeledField(_inst, context.tr('عدد الأقساط'), num: true, ltr: true),
                DateField(label: context.tr('تاريخ الاستحقاق'), value: _start, onChanged: (String v) => setState(() => _start = v)),
              ] else ...<Widget>[
                DateField(label: context.tr('من'), value: _start, onChanged: (String v) => setState(() => _start = v)),
                DateField(label: context.tr('إلى'), value: _end, onChanged: (String v) => setState(() => _end = v)),
                labeledField(_days, context.tr('عدد الأيام'), num: true, ltr: true),
              ],
              labeledField(_notes, context.tr(ben ? 'ملاحظات' : 'السبب'), lines: 2),
              FilledButton(onPressed: busy ? null : _save, child: Text(context.tr('حفظ'))),
            ])),
        for (final Map<String, dynamic> r in _rows)
          Card(
              child: ListTile(
            dense: true,
            title: Text(_empName(r['employee_id'])),
            subtitle: Text(ben ? '${context.tr(_benefitTypes['${r['item_type']}'] ?? '${r['item_type']}')} · ${dateStr(r['effective_date'])}${numOf(r['installments']) > 1 ? ' · ${r['installments']} ${context.tr('قسط')}' : ''}' : '${context.tr(_leaveTypes['${r['leave_type']}'] ?? '${r['leave_type']}')} · ${dateStr(r['start_date'])} → ${dateStr(r['end_date'])} · ${r['days']} ${context.tr('يوم')}'),
            trailing: ben ? Text(fmt(numOf(r['amount']).round(), _ctx.currency)) : Chip(label: Text('${r['status'] ?? ''}')),
          )),
      ]),
    );
  }
}
