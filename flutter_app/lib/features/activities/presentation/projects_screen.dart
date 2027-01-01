// مشاريع المقاولات (مطابق لـ Projects.tsx): ميزانية، تكاليف (مواد/عمالة/أخرى) ودفعات العميل، وربح المشروع.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:sahla/core/localization/app_localizations.dart';
import 'package:sahla/core/logic/money.dart';
import 'package:sahla/core/logic/projects.dart';
import 'package:sahla/core/widgets/common.dart';
import 'package:sahla/features/activities/data/activity_repository.dart';
import 'package:sahla/features/activities/presentation/act_common.dart';
import 'package:sahla/features/auth/domain/session_context.dart';
import 'package:sahla/features/auth/presentation/auth_controller.dart';

const Map<EntryKind, String> _kinds = <EntryKind, String>{EntryKind.material: 'مواد', EntryKind.labor: 'عمالة', EntryKind.other: 'مصروفات أخرى', EntryKind.income: 'دفعة من العميل'};
const Map<String, String> _st = <String, String>{'active': 'شغّال', 'paused': 'موقوف', 'done': 'خلص'};

class ProjectsScreen extends ConsumerStatefulWidget {
  const ProjectsScreen({super.key});
  @override
  ConsumerState<ProjectsScreen> createState() => _S();
}

class _S extends ConsumerState<ProjectsScreen> with ActState<ProjectsScreen> {
  late final ActivityRepository _repo;
  late final SessionContext _ctx;
  List<Map<String, dynamic>> _list = <Map<String, dynamic>>[], _entries = <Map<String, dynamic>>[];
  Map<String, dynamic>? _sel;
  EntryKind _k = EntryKind.material;
  final TextEditingController _n = TextEditingController(), _cl = TextEditingController(), _bd = TextEditingController(), _d = TextEditingController(), _q = TextEditingController(text: '1'), _u = TextEditingController();
  DateTime _dt = DateTime.now();

  bool get _canWrite => <String>['cfo', 'branch_manager'].contains(_ctx.profile.role.wire);
  bool get _canEntry => _canWrite || _ctx.profile.role.wire == 'accountant';

  @override
  void initState() {
    super.initState();
    _repo = ref.read(activityRepositoryProvider);
    _ctx = ref.read(sessionContextProvider)!;
    unawaited(_load());
  }

  @override
  void dispose() {
    for (final TextEditingController c in <TextEditingController>[_n, _cl, _bd, _d, _q, _u]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() => guard(() async {
        final List<Map<String, dynamic>> r = await _repo.projects();
        if (mounted) setState(() => _list = r);
      });

  Future<void> _open(Map<String, dynamic> p) async {
    setState(() => _sel = p);
    await guard(() async {
      final List<Map<String, dynamic>> e = await _repo.projectEntries('${p['id']}');
      if (mounted) setState(() => _entries = e);
    });
  }

  EntryKind _kindOf(Object? s) => EntryKind.values.firstWhere((EntryKind k) => k.name == s, orElse: () => EntryKind.other);

  @override
  Widget build(BuildContext context) {
    final String cur = _ctx.currency;
    final Map<String, dynamic>? sel = _sel;
    final ProjectSummary? sm = sel == null ? null : projectSummary(numOf(sel['budget']).toInt(), <Entry>[for (final Map<String, dynamic> e in _entries) Entry(_kindOf(e['kind']), numOf(e['amount']).toInt())]);
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('المشاريع'))),
      body: ListView(padding: const EdgeInsets.all(14), children: <Widget>[
        if (_canWrite)
          SectionCard(
            title: context.tr('مشروع جديد'),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
              labeledField(_n, context.tr('اسم المشروع')),
              labeledField(_cl, context.tr('العميل')),
              labeledField(_bd, context.tr('الميزانية'), num: true),
              FilledButton(onPressed: () async {
                if (_n.text.trim().isEmpty) return;
                if (await guard(() => _repo.addProject(_n.text, _cl.text, toMinor(_bd.text.isEmpty ? '0' : _bd.text)))) {
                  _n.clear();
                  _cl.clear();
                  _bd.clear();
                  await _load();
                }
              }, child: Text(context.tr('إضافة'))),
            ]),
          ),
        for (final Map<String, dynamic> p in _list)
          Card(
            elevation: 0,
            color: sel?['id'] == p['id'] ? Theme.of(context).colorScheme.primaryContainer.withValues(alpha: .4) : null,
            child: ListTile(onTap: () => _open(p), title: Text('${p['name']}'), subtitle: Text('${p['client'] ?? '—'}  •  ${context.tr(_st['${p['status']}'] ?? '')}'), trailing: Text('${context.tr('الميزانية')}: ${fmt(numOf(p['budget']).toInt(), cur)}')),
          ),
        if (_list.isEmpty) Card(child: Padding(padding: const EdgeInsets.all(16), child: Text(context.tr('مفيش مشاريع لسه.')))),
        if (sel != null && sm != null) _detail(context, sel, sm, cur),
      ]),
    );
  }

  Widget _detail(BuildContext context, Map<String, dynamic> sel, ProjectSummary sm, String cur) => SectionCard(
        title: '${sel['name']}',
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
          if (_canWrite)
            dropdown<String>(context, label: context.tr('الحالة'), value: '${sel['status']}', items: <DropdownMenuItem<String>>[for (final MapEntry<String, String> e in _st.entries) DropdownMenuItem<String>(value: e.key, child: Text(context.tr(e.value)))], onChanged: (String? v) async {
              if (v == null) return;
              if (await guard(() => _repo.setProjectStatus('${sel['id']}', v))) {
                setState(() => _sel = <String, dynamic>{...sel, 'status': v});
                await _load();
              }
            }),
          Wrap(spacing: 8, runSpacing: 8, children: <Widget>[
            _tile(context.tr('التكاليف'), fmt(sm.cost, cur), '${context.tr('مواد')} ${fmt(sm.material, cur)} · ${context.tr('عمالة')} ${fmt(sm.labor, cur)} · ${context.tr('أخرى')} ${fmt(sm.other, cur)}'),
            _tile(context.tr('دفعات العميل'), fmt(sm.income, cur), ''),
            _tile(context.tr('الربح'), fmt(sm.profit, cur), '', color: sm.profit < 0 ? Colors.red : Colors.green),
            _tile(context.tr('المتبقي من الميزانية'), fmt(sm.budgetLeft, cur), '${context.tr('اتصرف')} ${sm.usedPct}%', color: sm.overBudget ? Colors.red : null),
          ]),
          if (_canEntry) ...<Widget>[
            const Divider(height: 24),
            dropdown<EntryKind>(context, label: context.tr('النوع'), value: _k, items: <DropdownMenuItem<EntryKind>>[for (final MapEntry<EntryKind, String> e in _kinds.entries) DropdownMenuItem<EntryKind>(value: e.key, child: Text(context.tr(e.value)))], onChanged: (EntryKind? v) => setState(() => _k = v ?? EntryKind.material)),
            labeledField(_d, context.tr('البيان (مثال: أسمنت)')),
            Row(children: <Widget>[Expanded(child: labeledField(_q, context.tr('الكمية'), num: true)), const SizedBox(width: 8), Expanded(child: labeledField(_u, context.tr('سعر الوحدة'), num: true))]),
            ListTile(dense: true, contentPadding: EdgeInsets.zero, title: Text('${_dt.year}-${_dt.month.toString().padLeft(2, '0')}-${_dt.day.toString().padLeft(2, '0')}'), trailing: const Icon(Icons.event), onTap: () async {
              final DateTime? d = await showDatePicker(context: context, initialDate: _dt, firstDate: DateTime(2020), lastDate: DateTime(2100));
              if (d != null) setState(() => _dt = d);
            }),
            FilledButton(onPressed: () async {
              final double q = double.tryParse(_q.text.replaceAll(',', '.')) ?? 0;
              if (_d.text.trim().isEmpty || !(q > 0) || _u.text.isEmpty) return say(context.tr('اكتب البيان وكمية وسعر الوحدة'), error: true);
              final int up = toMinor(_u.text);
              final String date = '${_dt.year}-${_dt.month.toString().padLeft(2, '0')}-${_dt.day.toString().padLeft(2, '0')}';
              if (await guard(() => _repo.addProjectEntry(projectId: '${sel['id']}', kind: _k.name, description: _d.text.trim(), qty: q, unitPrice: up, amount: entryAmount(q, up), date: date))) {
                _d.clear();
                _u.clear();
                _q.text = '1';
                await _open(sel);
              }
            }, child: Text(context.tr('تسجيل'))),
          ],
          for (final Map<String, dynamic> e in _entries)
            ListTile(
              dense: true,
              title: Text('${e['description']}'),
              subtitle: Text('${e['entry_date']} • ${context.tr(_kinds[_kindOf(e['kind'])]!)} • ${e['qty']}'),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
                Text(fmt(numOf(e['amount']).toInt(), cur)),
                if (_canEntry) IconButton(icon: const Icon(Icons.delete_outline, color: Colors.red), onPressed: () async {
                  if (await confirm('حذف البند؟') && await guard(() => _repo.deleteProjectEntry('${e['id']}'))) await _open(sel);
                }),
              ]),
            ),
        ]),
      );

  Widget _tile(String t, String v, String sub, {Color? color}) => SizedBox(
        width: 160,
        child: Card(
          elevation: 0,
          child: Padding(padding: const EdgeInsets.all(10), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[Text(t), Text(v, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: color)), if (sub.isNotEmpty) Text(sub, style: const TextStyle(fontSize: 11))])),
        ),
      );
}
