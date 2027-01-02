// الموظفين، أجهزة البصمة، سجل الحضور، الرواتب — مطابق لـ Hr.tsx.
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import 'package:sahla/core/localization/app_localizations.dart';
import 'package:sahla/core/logic/attendance.dart';
import 'package:sahla/core/logic/money.dart';
import 'package:sahla/core/widgets/common.dart';
import 'package:sahla/features/activities/presentation/act_common.dart';
import 'package:sahla/features/auth/domain/session_context.dart';
import 'package:sahla/features/auth/presentation/auth_controller.dart';
import 'package:sahla/features/hr/data/hr_repository.dart';

String _ymd(DateTime d) => d.toIso8601String().substring(0, 10);
String? _nn(String s) => s.trim().isEmpty ? null : s.trim();

// ------------------------------------------------------------------ الموظفين
class EmployeesScreen extends ConsumerStatefulWidget {
  const EmployeesScreen({super.key});
  @override
  ConsumerState<EmployeesScreen> createState() => _Emp();
}

class _Emp extends ConsumerState<EmployeesScreen> with ActState<EmployeesScreen> {
  late final HrRepository _repo;
  late final SessionContext _ctx;
  List<Map<String, dynamic>> _emps = <Map<String, dynamic>>[];
  final Map<String, TextEditingController> _c = <String, TextEditingController>{for (final String k in <String>['name', 'code', 'job', 'salary', 'pin', 'hire']) k: TextEditingController()};
  String? _branch;

  @override
  void initState() {
    super.initState();
    _repo = ref.read(hrRepositoryProvider)!;
    _ctx = ref.read(sessionContextProvider)!;
    _branch = _ctx.profile.branchIds.isNotEmpty ? _ctx.profile.branchIds.first : (_ctx.branches.isEmpty ? null : _ctx.branches.first.id);
    _load();
  }

  @override
  void dispose() {
    for (final TextEditingController c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    await guard(() async {
      final List<Map<String, dynamic>> e = await _repo.employees();
      if (mounted) setState(() => _emps = e);
    });
  }

  Future<void> _add() async {
    if (_c['name']!.text.trim().isEmpty) return say('اكتب الاسم', error: true);
    final bool ok = await guard(() => _repo.addEmployee(<String, dynamic>{
          'branch_id': _branch,
          'name': _c['name']!.text.trim(),
          'code': _nn(_c['code']!.text),
          'job_title': _nn(_c['job']!.text),
          'salary': toMinor(_c['salary']!.text.isEmpty ? '0' : _c['salary']!.text),
          'fingerprint_pin': _nn(_c['pin']!.text),
          'hire_date': _nn(_c['hire']!.text),
        }), lock: true);
    if (!ok) return;
    for (final TextEditingController c in _c.values) {
      c.clear();
    }
    say('اتضاف الموظف');
    await _load();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(context.tr('الموظفين')), actions: <Widget>[TextButton.icon(icon: const Icon(Icons.upload_file), label: Text(context.tr('استيراد إكسل')), onPressed: () async {
          await context.push('/import-employees');
          await _load();
        })]),
        body: ListView(padding: const EdgeInsets.all(12), children: <Widget>[
          SectionCard(
              title: context.tr('إضافة موظف'),
              child: Column(children: <Widget>[
                labeledField(_c['name']!, context.tr('الاسم')),
                labeledField(_c['code']!, context.tr('كود الموظف')),
                labeledField(_c['job']!, context.tr('الوظيفة')),
                labeledField(_c['salary']!, context.tr('الراتب الشهري'), num: true, ltr: true),
                labeledField(_c['pin']!, context.tr('رقم الموظف على جهاز البصمة'), ltr: true),
                DateField(label: context.tr('تاريخ التعيين'), value: _c['hire']!.text, allowEmpty: true, onChanged: (String v) => setState(() => _c['hire']!.text = v)),
                if (_ctx.hasBranches) dropdown<String>(context, label: context.tr('الفرع'), value: _branch, items: <DropdownMenuItem<String>>[for (final Branch b in _ctx.branches) DropdownMenuItem<String>(value: b.id, child: Text(b.name))], onChanged: (String? v) => setState(() => _branch = v)),
                FilledButton(onPressed: busy ? null : _add, child: Text(context.tr('إضافة موظف'))),
              ])),
          for (final Map<String, dynamic> e in _emps)
            Opacity(
                opacity: e['is_active'] == false ? 0.5 : 1,
                child: Card(
                    child: ListTile(
                  title: Text('${e['name']}'),
                  subtitle: Text('${e['job_title'] ?? ''}  ·  ${fmt(numOf(e['salary']).round(), _ctx.currency)}  ·  ${context.tr('بصمة')} ${e['fingerprint_pin'] ?? '—'}'),
                  trailing: TextButton(onPressed: () async {
                    if (await guard(() => _repo.setEmployeeActive('${e['id']}', e['is_active'] == false))) await _load();
                  }, child: Text(context.tr(e['is_active'] == false ? 'تفعيل' : 'إيقاف'))),
                ))),
        ]),
      );
}

// ------------------------------------------------------------------ أجهزة البصمة
class AttDevicesScreen extends ConsumerStatefulWidget {
  const AttDevicesScreen({super.key});
  @override
  ConsumerState<AttDevicesScreen> createState() => _Dev();
}

class _Dev extends ConsumerState<AttDevicesScreen> with ActState<AttDevicesScreen> {
  late final HrRepository _repo;
  late final SessionContext _ctx;
  List<Map<String, dynamic>> _devs = <Map<String, dynamic>>[], _pend = <Map<String, dynamic>>[];
  final Map<String, TextEditingController> _c = <String, TextEditingController>{for (final String k in <String>['name', 'model', 'serial', 'ip', 'port', 'comm', 'loc', 'notes']) k: TextEditingController()};
  String _brand = 'ZKTeco';
  String? _branch, _edit;
  static const List<String> _brands = <String>['ZKTeco', 'Hikvision', 'Suprema', 'Anviz', 'Realand', 'Virdi', 'eSSL', 'Dahua', 'Granding', 'أخرى'];

  @override
  void initState() {
    super.initState();
    _repo = ref.read(hrRepositoryProvider)!;
    _ctx = ref.read(sessionContextProvider)!;
    _branch = _ctx.profile.branchIds.isNotEmpty ? _ctx.profile.branchIds.first : (_ctx.branches.isEmpty ? null : _ctx.branches.first.id);
    _c['port']!.text = '4370';
    _load();
  }

  @override
  void dispose() {
    for (final TextEditingController c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    await guard(() async {
      final List<Map<String, dynamic>> d = await _repo.devices(), p = await _repo.pendingDevices();
      if (mounted) setState(() {
        _devs = d;
        _pend = p;
      });
    });
  }

  Map<String, dynamic> _row(String serial, String name) => <String, dynamic>{
        'name': name.isEmpty ? (_c['name']!.text.trim().isEmpty ? 'جهاز بصمة' : _c['name']!.text.trim()) : name,
        'brand': _brand,
        'model': _nn(_c['model']!.text),
        'serial_no': serial.isEmpty ? null : serial,
        'ip_address': _nn(_c['ip']!.text),
        'port': int.tryParse(_c['port']!.text),
        'comm_key': _nn(_c['comm']!.text),
        'location': _nn(_c['loc']!.text),
        'notes': _nn(_c['notes']!.text),
        'branch_id': _branch,
        'protocol': serial.isEmpty ? 'manual' : 'adms',
      };

  void _reset() {
    for (final TextEditingController c in _c.values) {
      c.clear();
    }
    _c['port']!.text = '4370';
    _edit = null;
  }

  Future<void> _save(String serial, String name) async {
    if (name.isEmpty && _c['name']!.text.trim().isEmpty) return say('اكتب اسم الجهاز', error: true);
    final bool edit = _edit != null;
    final bool ok = await guard(() => _repo.saveDevice(_edit, _row(serial, name), pendingSerial: serial.isEmpty ? null : serial), lock: true);
    if (!ok) return;
    setState(_reset);
    say(edit ? 'اتحدّث الجهاز' : 'اتضاف الجهاز');
    await _load();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(context.tr('أجهزة البصمة'))),
        body: ListView(padding: const EdgeInsets.all(12), children: <Widget>[
          if (_pend.isNotEmpty)
            SectionCard(
                title: context.tr('أجهزة اتصلت وبانتظار الاعتماد'),
                child: Column(children: <Widget>[for (final Map<String, dynamic> p in _pend) ListTile(dense: true, title: Text('SN ${p['serial_no']}', textDirection: TextDirection.ltr), trailing: TextButton(onPressed: () => _save('${p['serial_no']}', 'جهاز ${p['serial_no']}'), child: Text(context.tr('اعتماد'))))])),
          SectionCard(
              title: context.tr(_edit == null ? 'إضافة جهاز بصمة' : 'تعديل جهاز'),
              child: Column(children: <Widget>[
                labeledField(_c['name']!, context.tr('اسم الجهاز (مثال: بصمة المدخل)')),
                dropdown<String>(context, label: context.tr('الماركة'), value: _brand, items: <DropdownMenuItem<String>>[for (final String b in _brands) DropdownMenuItem<String>(value: b, child: Text(b))], onChanged: (String? v) => setState(() => _brand = v ?? 'ZKTeco')),
                labeledField(_c['model']!, context.tr('الموديل (اختياري)')),
                labeledField(_c['serial']!, context.tr('الرقم التسلسلي SN (للربط التلقائي)'), ltr: true),
                labeledField(_c['ip']!, context.tr('عنوان IP (اختياري)'), ltr: true),
                labeledField(_c['port']!, context.tr('المنفذ'), ltr: true, num: true),
                labeledField(_c['comm']!, context.tr('كلمة الاتصال Comm Key'), ltr: true),
                labeledField(_c['loc']!, context.tr('مكان الجهاز')),
                labeledField(_c['notes']!, context.tr('ملاحظات')),
                if (_ctx.hasBranches) dropdown<String>(context, label: context.tr('الفرع'), value: _branch, items: <DropdownMenuItem<String>>[for (final Branch b in _ctx.branches) DropdownMenuItem<String>(value: b.id, child: Text(b.name))], onChanged: (String? v) => setState(() => _branch = v)),
                Row(children: <Widget>[
                  FilledButton(onPressed: busy ? null : () => _save(_c['serial']!.text.trim(), ''), child: Text(context.tr(_edit == null ? 'إضافة' : 'حفظ التعديل'))),
                  if (_edit != null) TextButton(onPressed: () => setState(_reset), child: Text(context.tr('إلغاء'))),
                ]),
                Padding(padding: const EdgeInsets.only(top: 8), child: Text(context.tr('الاستقبال التلقائي من الجهاز بيشتغل من نسخة الويندوز على كمبيوتر المتجر. من الموبايل تقدر تضيف الأجهزة وتستورد ملف الحضور.'), style: const TextStyle(fontSize: 12))),
              ])),
          for (final Map<String, dynamic> d in _devs)
            Opacity(
                opacity: d['is_active'] == false ? 0.5 : 1,
                child: Card(
                    child: ListTile(
                  title: Text('${d['name']}'),
                  subtitle: Text('${d['brand'] ?? ''} ${d['model'] ?? ''} · SN ${d['serial_no'] ?? '—'} · ${d['ip_address'] ?? ''}${d['port'] != null ? ':${d['port']}' : ''}\n${context.tr('آخر اتصال')}: ${d['last_seen'] == null ? '—' : dateStr(d['last_seen'])}'),
                  isThreeLine: true,
                  trailing: PopupMenuButton<String>(
                    onSelected: (String v) async {
                      if (v == 'edit') {
                        setState(() {
                          _edit = '${d['id']}';
                          _brand = '${d['brand'] ?? 'ZKTeco'}';
                          _branch = d['branch_id'] as String?;
                          _c['name']!.text = '${d['name'] ?? ''}';
                          _c['model']!.text = '${d['model'] ?? ''}';
                          _c['serial']!.text = '${d['serial_no'] ?? ''}';
                          _c['ip']!.text = '${d['ip_address'] ?? ''}';
                          _c['port']!.text = '${d['port'] ?? ''}';
                          _c['comm']!.text = '${d['comm_key'] ?? ''}';
                          _c['loc']!.text = '${d['location'] ?? ''}';
                          _c['notes']!.text = '${d['notes'] ?? ''}';
                        });
                      } else if (v == 'toggle') {
                        if (await guard(() => _repo.setDeviceActive('${d['id']}', d['is_active'] == false))) await _load();
                      } else if (v == 'del' && await confirm('حذف الجهاز؟')) {
                        if (await guard(() => _repo.deleteDevice('${d['id']}'))) await _load();
                      }
                    },
                    itemBuilder: (BuildContext c) => <PopupMenuEntry<String>>[
                      PopupMenuItem<String>(value: 'edit', child: Text(c.tr('تعديل'))),
                      PopupMenuItem<String>(value: 'toggle', child: Text(c.tr(d['is_active'] == false ? 'تفعيل' : 'إيقاف'))),
                      PopupMenuItem<String>(value: 'del', child: Text(c.tr('حذف'))),
                    ],
                  ),
                ))),
        ]),
      );
}

// ------------------------------------------------------------------ سجل الحضور
class AttendanceScreen extends ConsumerStatefulWidget {
  const AttendanceScreen({super.key});
  @override
  ConsumerState<AttendanceScreen> createState() => _Att();
}

class _Att extends ConsumerState<AttendanceScreen> with ActState<AttendanceScreen> {
  late final HrRepository _repo;
  List<Map<String, dynamic>> _emps = <Map<String, dynamic>>[], _rows = <Map<String, dynamic>>[];
  final TextEditingController _from = TextEditingController(text: _ymd(DateTime.now().subtract(const Duration(days: 6)))), _to = TextEditingController(text: _ymd(DateTime.now())), _dt = TextEditingController();
  String? _emp, _mEmp;

  @override
  void initState() {
    super.initState();
    _repo = ref.read(hrRepositoryProvider)!;
    guard(() async {
      final List<Map<String, dynamic>> e = await _repo.employees();
      if (mounted) setState(() => _emps = e);
      await _load();
    });
  }

  @override
  void dispose() {
    _from.dispose();
    _to.dispose();
    _dt.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    await guard(() async {
      final String toEx = _ymd(DateTime.parse('${_to.text}T00:00:00Z').add(const Duration(days: 1)));
      final List<Map<String, dynamic>> r = await _repo.logs(_from.text, toEx, employeeId: _emp);
      if (mounted) setState(() => _rows = r);
    });
  }

  List<({String name, DayPunch d})> _view() {
    final Map<String, List<String>> by = <String, List<String>>{};
    for (final Map<String, dynamic> r in _rows) {
      final String k = r['employee_id'] != null ? '${r['employee_id']}' : 'pin:${r['pin']}';
      by.putIfAbsent(k, () => <String>[]).add('${r['ts']}'.replaceFirst('T', ' ').substring(0, 19));
    }
    final List<({String name, DayPunch d})> out = <({String name, DayPunch d})>[];
    for (final MapEntry<String, List<String>> e in by.entries) {
      final Map<String, dynamic>? emp = _emps.where((Map<String, dynamic> x) => '${x['id']}' == e.key).firstOrNull;
      final String name = emp != null ? '${emp['name']}' : 'غير مربوط (بصمة ${e.key.replaceFirst('pin:', '')})';
      for (final DayPunch d in dailyPunches(e.value)) {
        out.add((name: name, d: d));
      }
    }
    out.sort((({String name, DayPunch d}) a, ({String name, DayPunch d}) b) => b.d.date.compareTo(a.d.date));
    return out;
  }

  Future<void> _importFile() async {
    final FilePickerResult? r = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: <String>['csv', 'txt', 'dat', 'log'], withData: true);
    final PlatformFile? f = r?.files.firstOrNull;
    if (f?.bytes == null) return;
    final List<Punch> punches = parseLogFile(utf8.decode(f!.bytes!, allowMalformed: true));
    if (punches.isEmpty) return say('الملف مفيهوش بصمات مفهومة. الصيغة: رقم الموظف، التاريخ والوقت.', error: true);
    final Map<String, Map<String, dynamic>> pins = <String, Map<String, dynamic>>{for (final Map<String, dynamic> e in _emps) if (e['fingerprint_pin'] != null) '${e['fingerprint_pin']}': e};
    final String? defBranch = ref.read(sessionContextProvider)!.profile.branchIds.firstOrNull;
    final List<Map<String, dynamic>> recs = <Map<String, dynamic>>[for (final Punch p in punches) _repo.punchRow(p.pin, p.ts, 'import', branchId: (pins[p.pin]?['branch_id'] as String?) ?? defBranch, employeeId: pins[p.pin]?['id'] as String?)];
    if (await guard(() => _repo.importPunches(recs), lock: true)) {
      say('اتستورد ${recs.length} بصمة (المكرر بيتجاهل)');
      await _load();
    }
  }

  Future<void> _manual() async {
    final Map<String, dynamic>? e = _emps.where((Map<String, dynamic> x) => '${x['id']}' == _mEmp).firstOrNull;
    if (e == null || e['fingerprint_pin'] == null || _dt.text.isEmpty) return say('اختار موظف له رقم بصمة وحدد الوقت', error: true);
    final String ts = normTs(_dt.text) ?? '';
    if (ts.isEmpty) return say('الوقت غير صحيح (مثال: 2026-03-05 08:30)', error: true);
    if (await guard(() => _repo.addPunch(_repo.punchRow('${e['fingerprint_pin']}', ts, 'manual', branchId: e['branch_id'] as String?, employeeId: '${e['id']}')), lock: true)) {
      say('اتسجّلت البصمة');
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final List<({String name, DayPunch d})> v = _view();
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('سجل الحضور والانصراف'))),
      body: ListView(padding: const EdgeInsets.all(12), children: <Widget>[
        Row(children: <Widget>[
          Expanded(child: DateField(label: context.tr('من'), value: _from.text, onChanged: (String v) {
            setState(() => _from.text = v);
            _load();
          })),
          const SizedBox(width: 8),
          Expanded(child: DateField(label: context.tr('إلى'), value: _to.text, onChanged: (String v) {
            setState(() => _to.text = v);
            _load();
          })),
        ]),
        dropdown<String?>(context, label: context.tr('الموظف'), value: _emp, items: <DropdownMenuItem<String?>>[DropdownMenuItem<String?>(value: null, child: Text(context.tr('كل الموظفين'))), for (final Map<String, dynamic> e in _emps) DropdownMenuItem<String?>(value: '${e['id']}', child: Text('${e['name']}'))], onChanged: (String? x) {
          setState(() => _emp = x);
          _load();
        }),
        if (v.isEmpty) Padding(padding: const EdgeInsets.all(12), child: Text(context.tr('مفيش بصمات في الفترة دي.'))),
        for (final ({String name, DayPunch d}) x in v) ListTile(dense: true, title: Text(x.name), subtitle: Text('${x.d.date} — ${weekdaysAr[weekdayOf(x.d.date)]}'), trailing: Text('${x.d.inTime}  →  ${x.d.outTime ?? '—'}', textDirection: TextDirection.ltr)),
        SectionCard(title: context.tr('استيراد ملف من الجهاز'), child: OutlinedButton.icon(icon: const Icon(Icons.upload_file), label: Text(context.tr('اختار ملف CSV / TXT')), onPressed: busy ? null : _importFile)),
        SectionCard(
            title: context.tr('تسجيل بصمة يدوي'),
            child: Column(children: <Widget>[
              dropdown<String>(context, label: context.tr('الموظف'), value: _mEmp, items: <DropdownMenuItem<String>>[for (final Map<String, dynamic> e in _emps) DropdownMenuItem<String>(value: '${e['id']}', child: Text('${e['name']}'))], onChanged: (String? x) => setState(() => _mEmp = x)),
              labeledField(_dt, context.tr('الوقت (2026-03-05 08:30)'), ltr: true),
              FilledButton(onPressed: busy ? null : _manual, child: Text(context.tr('تسجيل'))),
            ])),
      ]),
    );
  }
}

// ------------------------------------------------------------------ الرواتب
class _PayRow {
  _PayRow(this.emp, this.st, this.slip, this.recordedBonus, this.recordedDeduction, this.loan, this.unpaidDays, this.unpaidDeduction);
  final Map<String, dynamic> emp;
  final MonthStats st;
  final Payslip slip;
  final Minor recordedBonus, recordedDeduction, loan, unpaidDeduction;
  final double unpaidDays;
}

class PayrollScreen extends ConsumerStatefulWidget {
  const PayrollScreen({super.key});
  @override
  ConsumerState<PayrollScreen> createState() => _Pay();
}

class _Pay extends ConsumerState<PayrollScreen> with ActState<PayrollScreen> {
  late final HrRepository _repo;
  late final SessionContext _ctx;
  List<Map<String, dynamic>> _emps = <Map<String, dynamic>>[];
  List<_PayRow> _res = <_PayRow>[];
  final TextEditingController _ym = TextEditingController(text: _ymd(DateTime.now()).substring(0, 7)), _hol = TextEditingController(), _bonus = TextEditingController(), _other = TextEditingController();
  String? _emp, _branch;
  SalaryBasis _basis = SalaryBasis.thirty;
  List<int> _off = <int>[5];
  bool _showAbsent = true, _showPresent = false;

  @override
  void initState() {
    super.initState();
    _repo = ref.read(hrRepositoryProvider)!;
    _ctx = ref.read(sessionContextProvider)!;
    _branch = _ctx.profile.branchIds.isNotEmpty ? _ctx.profile.branchIds.first : (_ctx.branches.isEmpty ? null : _ctx.branches.first.id);
    guard(() async {
      final List<Map<String, dynamic>> e = await _repo.employees();
      final Map<String, dynamic> s = await _repo.tenantSettings();
      if (!mounted) return;
      setState(() {
        _emps = e;
        if (s['weekly_off'] is List) _off = (s['weekly_off'] as List<dynamic>).map((dynamic x) => (x as num).toInt()).toList();
        if (s['salary_basis'] == 'scheduled') _basis = SalaryBasis.scheduled;
      });
    });
  }

  @override
  void dispose() {
    _ym.dispose();
    _hol.dispose();
    _bonus.dispose();
    _other.dispose();
    super.dispose();
  }

  Future<void> _run() async {
    final List<String> p = _ym.text.split('-');
    if (p.length != 2) return say('اختار الشهر (2026-03)', error: true);
    final int y = int.parse(p[0]), m = int.parse(p[1]);
    await guard(() async {
      final List<Map<String, dynamic>> list = _emps.where((Map<String, dynamic> e) => e['is_active'] != false && (_branch == null || e['branch_id'] == _branch) && (_emp == null || '${e['id']}' == _emp)).toList();
      final String first = '${_ym.text}-01';
      final String nextD = _ymd(DateTime.utc(y, m + 1, 1));
      final List<Map<String, dynamic>> logs = await _repo.logs(first, nextD, branchId: _branch, limit: 50000);
      final List<String> ids = list.map((Map<String, dynamic> e) => '${e['id']}').toList();
      final List<Map<String, dynamic>> adj = await _repo.financialItems(ids, first, nextD, <String>['bonus', 'penalty', 'absence_deduction', 'late_deduction', 'other_deduction'], branchId: _branch);
      final List<Map<String, dynamic>> loans = await _repo.openLoans(ids, nextD, branchId: _branch);
      final List<Map<String, dynamic>> leaves = await _repo.approvedLeaves(ids, first, nextD, branchId: _branch);
      final List<String> hol = _hol.text.split(RegExp(r'[\s,]+')).where((String x) => RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(x)).toList();
      final String today = _ymd(DateTime.now());
      final List<_PayRow> out = <_PayRow>[];
      for (final Map<String, dynamic> e in list) {
        final String id = '${e['id']}';
        final Set<String> attended = <String>{for (final Map<String, dynamic> r in logs) if ('${r['employee_id']}' == id) '${r['ts']}'.substring(0, 10)};
        final LeaveEffect le = leaveEffect(<LeaveReq>[for (final Map<String, dynamic> l in leaves.where((Map<String, dynamic> x) => '${x['employee_id']}' == id)) LeaveReq(type: '${l['leave_type']}', start: '${l['start_date']}', end: '${l['end_date']}', days: numOf(l['days']).toDouble())], y, m, _off, hol, attended);
        attended.addAll(le.coveredDates);
        final MonthStats st = monthStats(y, m, _off, hol, attended, today, e['hire_date'] as String?);
        final Minor salary = numOf(e['salary']).round();
        final double daily = _basis == SalaryBasis.thirty ? salary / 30 : salary / (st.scheduledDays < 1 ? 1 : st.scheduledDays);
        final Minor unpaidDed = jsRound(daily * le.unpaidDays);
        final List<Map<String, dynamic>> mine = adj.where((Map<String, dynamic> a) => '${a['employee_id']}' == id).toList();
        final Minor rb = mine.where((Map<String, dynamic> a) => a['item_type'] == 'bonus').fold<Minor>(0, (Minor s, Map<String, dynamic> a) => s + numOf(a['amount']).round());
        final Minor rd = mine.where((Map<String, dynamic> a) => a['item_type'] != 'bonus').fold<Minor>(0, (Minor s, Map<String, dynamic> a) => s + numOf(a['amount']).round());
        final Minor loan = loans.where((Map<String, dynamic> a) => '${a['employee_id']}' == id).fold<Minor>(0, (Minor s, Map<String, dynamic> a) => s + loanInstallment(numOf(a['amount']).round(), numOf(a['remaining_amount']).round(), numOf(a['installments']).toInt()));
        out.add(_PayRow(e, st, payroll(salary, st, _basis, bonus: toMinor(_bonus.text.isEmpty ? '0' : _bonus.text) + rb, otherDeduction: toMinor(_other.text.isEmpty ? '0' : _other.text) + rd + loan + unpaidDed), rb, rd, loan, le.unpaidDays, unpaidDed));
      }
      if (mounted) setState(() => _res = out);
      if (out.isEmpty) say('مفيش موظفين');
    }, lock: true);
  }

  Future<void> _slip(_PayRow r) async {
    final pw.Font reg = pw.Font.ttf(await rootBundle.load('assets/fonts/IBMPlexSansArabic-Regular.ttf'));
    final pw.Font bold = pw.Font.ttf(await rootBundle.load('assets/fonts/IBMPlexSansArabic-Bold.ttf'));
    final pw.Document doc = pw.Document(theme: pw.ThemeData.withFont(base: reg, bold: bold));
    String f(Minor v) => fmt(v, _ctx.currency);
    final List<String> lines = <String>[
      'الموظف: ${r.emp['name']}',
      'الوظيفة: ${r.emp['job_title'] ?? ''}',
      '---',
      'الراتب الأساسي: ${f(r.slip.salary)}',
      'أيام الحضور: ${r.st.presentDays} من ${r.st.scheduledDays}',
      'أيام الغياب: ${r.slip.absentDays}',
      'أجر اليوم: ${f(r.slip.dailyRate)}',
      'خصم الغياب التلقائي: ${f(r.slip.deduction)}',
      if (r.recordedBonus > 0) 'مكافآت مسجلة في HR: ${f(r.recordedBonus)}',
      if (r.recordedDeduction > 0) 'جزاءات وخصومات مسجلة في HR: ${f(r.recordedDeduction)}',
      if (r.loan > 0) 'قسط سلفة/قرض: ${f(r.loan)}',
      if (r.unpaidDays > 0) 'إجازة بدون أجر: ${r.unpaidDays.toStringAsFixed(2)} يوم — ${f(r.unpaidDeduction)}',
      if (r.slip.bonus - r.recordedBonus > 0) 'علاوة إضافية: ${f(r.slip.bonus - r.recordedBonus)}',
      if (r.slip.otherDeduction - r.recordedDeduction - r.loan - r.unpaidDeduction > 0) 'خصومات أخرى: ${f(r.slip.otherDeduction - r.recordedDeduction - r.loan - r.unpaidDeduction)}',
      if (_showAbsent && r.st.absent.isNotEmpty) ...<String>['---', 'أيام الغياب', for (final AbsentDay a in r.st.absent) '${a.date} — ${a.weekday}'],
      if (_showPresent && r.st.presentDates.isNotEmpty) ...<String>['---', 'أيام الحضور', for (final String d in r.st.presentDates) '$d — ${weekdaysAr[weekdayOf(d)]}'],
    ];
    doc.addPage(pw.Page(
      pageFormat: const PdfPageFormat(80 * PdfPageFormat.mm, double.infinity, marginAll: 4 * PdfPageFormat.mm),
      textDirection: pw.TextDirection.rtl,
      build: (pw.Context c) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: <pw.Widget>[
        pw.Center(child: pw.Text('قسيمة راتب', style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold))),
        pw.Center(child: pw.Text(_ym.text)),
        for (final String l in lines) l == '---' ? pw.Divider() : pw.Text(l, style: const pw.TextStyle(fontSize: 10)),
        pw.Divider(),
        pw.Text('صافي الراتب: ${f(r.slip.net)}', style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold)),
      ]),
    ));
    final Uint8List bytes = await doc.save();
    await guard(() => Printing.layoutPdf(onLayout: (PdfPageFormat _) async => bytes, name: 'payslip-${r.emp['name']}-${_ym.text}'));
  }

  @override
  Widget build(BuildContext context) {
    final Minor total = _res.fold<Minor>(0, (Minor s, _PayRow r) => s + r.slip.net);
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('الرواتب'))),
      body: ListView(padding: const EdgeInsets.all(12), children: <Widget>[
        Text(context.tr('المعاينة بتراعي الإجازات المعتمدة (بدون أجر بتتخصم لوحدها) وبتشمل مكافآت وخصومات الشهر وقسط السلفة/القرض. مفيش اعتماد مسير أو قيد محاسبي من هنا.'), style: const TextStyle(fontSize: 12)),
        SectionCard(
            title: context.tr('إعدادات الحساب'),
            child: Column(children: <Widget>[
              if (_ctx.branches.isNotEmpty) dropdown<String>(context, label: context.tr('الفرع'), value: _branch, items: <DropdownMenuItem<String>>[for (final Branch b in _ctx.branches) DropdownMenuItem<String>(value: b.id, child: Text(b.name))], onChanged: (String? v) => setState(() {
                _branch = v;
                _emp = null;
                _res = <_PayRow>[];
              })),
              labeledField(_ym, context.tr('الشهر (2026-03)'), ltr: true),
              dropdown<String?>(context, label: context.tr('الموظف'), value: _emp, items: <DropdownMenuItem<String?>>[DropdownMenuItem<String?>(value: null, child: Text(context.tr('كل الموظفين'))), for (final Map<String, dynamic> e in _emps.where((Map<String, dynamic> e) => _branch == null || e['branch_id'] == _branch)) DropdownMenuItem<String?>(value: '${e['id']}', child: Text('${e['name']}'))], onChanged: (String? v) => setState(() => _emp = v)),
              dropdown<SalaryBasis>(context, label: context.tr('أجر اليوم'), value: _basis, items: <DropdownMenuItem<SalaryBasis>>[DropdownMenuItem<SalaryBasis>(value: SalaryBasis.thirty, child: Text(context.tr('الراتب ÷ 30'))), DropdownMenuItem<SalaryBasis>(value: SalaryBasis.scheduled, child: Text(context.tr('الراتب ÷ أيام العمل الفعلية')))], onChanged: (SalaryBasis? v) => setState(() => _basis = v ?? SalaryBasis.thirty)),
              Wrap(spacing: 4, children: <Widget>[for (int i = 0; i < 7; i++) FilterChip(label: Text(weekdaysAr[i]), selected: _off.contains(i), onSelected: (bool v) => setState(() => v ? _off.add(i) : _off.remove(i)))]),
              labeledField(_hol, context.tr('عطلات رسمية: 2026-11-10, 2026-11-11'), ltr: true),
              Row(children: <Widget>[Expanded(child: labeledField(_bonus, context.tr('علاوة'), num: true, ltr: true)), const SizedBox(width: 8), Expanded(child: labeledField(_other, context.tr('خصومات أخرى'), num: true, ltr: true))]),
              CheckboxListTile(dense: true, contentPadding: EdgeInsets.zero, value: _showAbsent, title: Text(context.tr('اطبع أيام الغياب')), onChanged: (bool? v) => setState(() => _showAbsent = v ?? true)),
              CheckboxListTile(dense: true, contentPadding: EdgeInsets.zero, value: _showPresent, title: Text(context.tr('اطبع أيام الحضور')), onChanged: (bool? v) => setState(() => _showPresent = v ?? false)),
              FilledButton(onPressed: busy ? null : _run, child: Text(context.tr('احسب الرواتب'))),
            ])),
        if (_res.isNotEmpty) ...<Widget>[
          Card(child: Padding(padding: const EdgeInsets.all(12), child: Text('${context.tr('إجمالي الرواتب')}: ${fmt(total, _ctx.currency)}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)))),
          for (final _PayRow r in _res)
            Card(
                child: ListTile(
              title: Text('${r.emp['name']}'),
              subtitle: Text('${context.tr('أساسي')} ${fmt(r.slip.salary, _ctx.currency)} · ${context.tr('حضور')} ${r.st.presentDays}/${r.st.scheduledDays} · ${context.tr('غياب')} ${r.slip.absentDays}\n${context.tr('خصم الغياب')} ${fmt(r.slip.deduction, _ctx.currency)}${r.unpaidDeduction > 0 ? ' · ${context.tr('بدون أجر')} ${fmt(r.unpaidDeduction, _ctx.currency)}' : ''}'),
              isThreeLine: true,
              trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: <Widget>[Text(fmt(r.slip.net, _ctx.currency), style: const TextStyle(fontWeight: FontWeight.w700)), InkWell(onTap: () => _slip(r), child: Text(context.tr('طباعة القسيمة'), style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.primary)))]),
            )),
        ],
      ]),
    );
  }
}
