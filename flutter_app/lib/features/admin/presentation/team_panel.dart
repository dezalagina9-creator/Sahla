// الموظفين والصلاحيات (دعوة بإيميل جوجل + الدور والفرع والشاشات) — مطابق لـ Team.tsx.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:sahla/core/localization/app_localizations.dart';
import 'package:sahla/core/logic/permissions.dart';
import 'package:sahla/core/logic/screens.dart';
import 'package:sahla/core/widgets/common.dart';
import 'package:sahla/features/activities/presentation/act_common.dart';
import 'package:sahla/features/admin/data/admin_repository.dart';
import 'package:sahla/features/auth/domain/session_context.dart';

const List<(Role, String)> kTeamRoles = <(Role, String)>[
  (Role.cfo, 'المدير المالي العام'),
  (Role.accountant, 'محاسب'),
  (Role.branchManager, 'مدير فرع'),
  (Role.cashier, 'موظف مبيعات (كاشير)'),
  (Role.storekeeper, 'موظف مخزن'),
  (Role.driver, 'طيار توصيل (مطاعم)'),
];

String roleAr(String wire) => kTeamRoles.where(((Role, String) r) => r.$1.wire == wire).map(((Role, String) r) => r.$2).firstOrNull ?? wire;

/// اختيار الشاشات حسب المديولات (شاشات المطعم/المقاولات حسب نوع النشاط).
class ScreensPicker extends StatelessWidget {
  const ScreensPicker({super.key, required this.value, required this.onChanged, this.biz});
  final List<String> value;
  final ValueChanged<List<String>> onChanged;
  final String? biz;
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
        for (final ModuleDef m in kModules.where((ModuleDef m) => (m.key != 'restaurant' || biz == 'restaurant') && (m.key != 'contracting' || biz == 'contracting')))
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: Text(context.tr(m.name), style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text('${m.screens.where((ScreenDef s) => value.contains(s.key)).length}/${m.screens.length}', style: const TextStyle(fontSize: 12)),
            children: <Widget>[
              for (final ScreenDef s in m.screens)
                CheckboxListTile(dense: true, contentPadding: EdgeInsets.zero, value: value.contains(s.key), title: Text(context.tr(s.name)), onChanged: (bool? v) => onChanged(v == true ? <String>[...value, s.key] : value.where((String x) => x != s.key).toList())),
            ],
          ),
      ]);
}

class TeamPanel extends ConsumerStatefulWidget {
  const TeamPanel({super.key, required this.ctx, required this.tenantId, this.isSuper = false});
  final SessionContext ctx;
  final String tenantId;
  final bool isSuper;
  @override
  ConsumerState<TeamPanel> createState() => _S();
}

class _S extends ConsumerState<TeamPanel> with ActState<TeamPanel> {
  late final AdminRepository _repo;
  List<Map<String, dynamic>> _users = <Map<String, dynamic>>[], _inv = <Map<String, dynamic>>[];
  final TextEditingController _email = TextEditingController(), _name = TextEditingController();
  Role _role = Role.cashier;
  List<String> _br = <String>[], _sc = defaultScreens(Role.cashier), _es = <String>[], _eb = <String>[];
  String? _edit;

  SessionContext get _ctx => widget.ctx;
  bool get _multi => _ctx.branches.length > 1;

  @override
  void initState() {
    super.initState();
    _repo = ref.read(adminRepositoryProvider)!;
    _load();
  }

  @override
  void dispose() {
    _email.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    await guard(() async {
      final List<Map<String, dynamic>> u = await _repo.users(widget.tenantId), i = await _repo.invites(widget.tenantId);
      if (mounted) setState(() {
        _users = u;
        _inv = i;
      });
    });
  }

  String _bnames(Object? ids) => _ctx.branches.where((Branch b) => ((ids as List<dynamic>?) ?? <dynamic>[]).contains(b.id)).map((Branch b) => b.name).join('، ');

  Future<void> _add() async {
    final String e = _email.text.trim().toLowerCase();
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(e)) return say('اكتب إيميل جوجل صحيح', error: true);
    if (!<Role>[Role.cfo, Role.storekeeper, Role.driver].contains(_role) && _multi && _br.isEmpty) return say('اختار الفرع للموظف', error: true);
    final List<String> branches = _br.isNotEmpty ? _br : ((_role == Role.cfo || _multi) ? <String>[] : _ctx.branches.take(1).map((Branch b) => b.id).toList());
    final bool ok = await guard(() => _repo.addInvite(<String, dynamic>{'email': e, 'tenant_id': widget.tenantId, 'role': _role.wire, 'full_name': _name.text.trim().isEmpty ? null : _name.text.trim(), 'branch_ids': branches, 'screens': _sc}), lock: true);
    if (!ok) return;
    _email.clear();
    _name.clear();
    say('اتضاف. أول ما يدخل بحساب جوجل ده هيتفعّل تلقائي.');
    await _load();
  }

  Future<void> _upd(Map<String, dynamic> u, {bool? active, List<String>? screens, List<String>? branches}) async {
    if (await guard(() => _repo.updateMember('${u['user_id']}', active: active, screens: screens, branches: branches, isSuper: widget.isSuper), lock: true)) {
      setState(() => _edit = null);
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final String biz = _ctx.businessType;
    final List<(Role, String)> roles = kTeamRoles.where(((Role, String) r) => (widget.isSuper || r.$1 != Role.cfo) && (r.$1 != Role.driver || biz == 'restaurant')).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
      for (final Map<String, dynamic> u in _users)
        Card(
            child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
            Text('${u['full_name'] ?? ''}  ${u['is_active'] == false ? '(${context.tr('موقوف')})' : ''}', style: const TextStyle(fontWeight: FontWeight.w700)),
            Text('${u['email'] ?? u['username'] ?? ''}', textDirection: TextDirection.ltr, style: const TextStyle(fontSize: 12)),
            Text('${context.tr(roleAr('${u['role']}'))}${(u['branch_ids'] as List<dynamic>?)?.isNotEmpty == true ? ' — ${_bnames(u['branch_ids'])}' : ''}', style: const TextStyle(fontSize: 12)),
            if (widget.isSuper || !<String>['cfo', 'super_admin'].contains('${u['role']}'))
              Wrap(spacing: 8, children: <Widget>[
                OutlinedButton(onPressed: busy ? null : () => _upd(u, active: u['is_active'] == false), child: Text(context.tr(u['is_active'] == false ? 'تفعيل' : 'إيقاف'))),
                OutlinedButton(
                    onPressed: () => setState(() {
                          _edit = _edit == '${u['user_id']}' ? null : '${u['user_id']}';
                          _es = ((u['screens'] as List<dynamic>?) ?? defaultScreens(Role.parse('${u['role']}'))).map((dynamic x) => '$x').toList();
                          _eb = ((u['branch_ids'] as List<dynamic>?) ?? <dynamic>[]).map((dynamic x) => '$x').toList();
                        }),
                    child: Text(context.tr('الشاشات والفرع'))),
              ]),
            if (_edit == '${u['user_id']}') ...<Widget>[
              if (_multi) Wrap(spacing: 6, children: <Widget>[for (final Branch b in _ctx.branches) FilterChip(label: Text(b.name), selected: _eb.contains(b.id), onSelected: (bool v) => setState(() => v ? _eb.add(b.id) : _eb.remove(b.id)))]),
              ScreensPicker(value: _es, biz: biz, onChanged: (List<String> v) => setState(() => _es = v)),
              FilledButton(onPressed: busy ? null : () => _upd(u, screens: _es, branches: _multi ? _eb : null), child: Text(context.tr('حفظ'))),
            ],
          ]),
        )),
      if (_inv.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(context.tr('دعوات لسه ما دخلتش'), style: const TextStyle(fontWeight: FontWeight.w700))),
      for (final Map<String, dynamic> i in _inv)
        ListTile(dense: true, title: Text('${i['email']}', textDirection: TextDirection.ltr), subtitle: Text(context.tr(roleAr('${i['role']}'))), trailing: IconButton(icon: const Icon(Icons.delete_outline), onPressed: () async {
          if (await guard(() => _repo.deleteInvite('${i['email']}'))) await _load();
        })),
      SectionCard(
          title: context.tr('إضافة موظف (إيميل جوجل)'),
          child: Column(children: <Widget>[
            labeledField(_name, context.tr('الاسم')),
            labeledField(_email, context.tr('الإيميل (حساب جوجل)'), ltr: true),
            dropdown<Role>(context, label: context.tr('الدور'), value: _role, items: <DropdownMenuItem<Role>>[for (final (Role, String) r in roles) DropdownMenuItem<Role>(value: r.$1, child: Text(context.tr(r.$2)))], onChanged: (Role? v) => setState(() {
              _role = v ?? Role.cashier;
              _sc = defaultScreens(_role);
            })),
            if (_multi && _role != Role.cfo) Wrap(spacing: 6, children: <Widget>[for (final Branch b in _ctx.branches) FilterChip(label: Text(b.name), selected: _br.contains(b.id), onSelected: (bool v) => setState(() => v ? _br.add(b.id) : _br.remove(b.id)))]),
            Align(alignment: AlignmentDirectional.centerStart, child: Text(context.tr('الشاشات المسموحة'), style: const TextStyle(fontWeight: FontWeight.w700))),
            ScreensPicker(value: _sc, biz: biz, onChanged: (List<String> v) => setState(() => _sc = v)),
            FilledButton(onPressed: busy ? null : _add, child: Text(context.tr('إضافة'))),
          ])),
    ]);
  }
}
