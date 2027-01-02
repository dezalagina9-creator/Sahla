// لوحة مدير المنصة (سوبر أدمن): الاشتراكات والدفع، أصحاب الأنشطة، بلاغات الدعم — مطابق لـ Admin.tsx.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:sahla/core/localization/app_localizations.dart';
import 'package:sahla/core/logic/money.dart';
import 'package:sahla/core/widgets/common.dart';
import 'package:sahla/features/activities/presentation/act_common.dart';
import 'package:sahla/features/admin/data/admin_repository.dart';
import 'package:sahla/features/admin/presentation/team_panel.dart';
import 'package:sahla/features/auth/domain/session_context.dart';
import 'package:sahla/features/auth/presentation/auth_controller.dart';

final RegExp _codeRe = RegExp(r'^[A-Za-z0-9-]{2,20}$');
final RegExp _emailRe = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

const List<(String, String)> kBizTypes = <(String, String)>[
  ('contracting', 'مقاولات / معمار'),
  ('retail', 'محلات / تجزئة'),
  ('supermarket', 'سوبر ماركت'),
  ('pharmacy', 'صيدلية'),
  ('mall', 'مول'),
  ('manufacturing', 'مصنع صغير'),
  ('restaurant', 'مطعم / كافيه'),
  ('other', 'أخرى'),
];

class PlatformAdminScreen extends ConsumerStatefulWidget {
  const PlatformAdminScreen({super.key});
  @override
  ConsumerState<PlatformAdminScreen> createState() => _PaState();
}

class _PaState extends ConsumerState<PlatformAdminScreen> {
  String _sec = 'billing';
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(context.tr('لوحة المنصة'))),
        body: ListView(padding: const EdgeInsets.all(12), children: <Widget>[
          Wrap(spacing: 6, children: <Widget>[
            for (final (String, String) t in const <(String, String)>[('billing', 'الاشتراكات والدفع'), ('owners', 'أصحاب الأنشطة'), ('support', 'بلاغات الدعم')]) ChoiceChip(label: Text(context.tr(t.$2)), selected: _sec == t.$1, onSelected: (_) => setState(() => _sec = t.$1)),
          ]),
          const SizedBox(height: 8),
          if (_sec == 'billing') const _Billing(key: ValueKey<String>('b')),
          if (_sec == 'owners') const _Owners(key: ValueKey<String>('o')),
          if (_sec == 'support') const _Support(key: ValueKey<String>('s')),
        ]),
      );
}

class _Billing extends ConsumerStatefulWidget {
  const _Billing({super.key});
  @override
  ConsumerState<_Billing> createState() => _BillingState();
}

class _Tier {
  _Tier({String min = '5', String pct = '5', this.from = '', this.until = ''})
      : min = TextEditingController(text: min),
        pct = TextEditingController(text: pct);
  final TextEditingController min, pct;
  String from, until;
}

class _BillingState extends ConsumerState<_Billing> with ActState<_Billing> {
  late AdminRepository _repo;
  final TextEditingController _bank = TextEditingController();
  final TextEditingController _wa = TextEditingController();
  final TextEditingController _price = TextEditingController(text: '0');
  final List<_Tier> _tiers = <_Tier>[];
  List<Map<String, dynamic>> _reqs = <Map<String, dynamic>>[];
  Map<String, String> _names = <String, String>{};

  @override
  void initState() {
    super.initState();
    _repo = ref.read(adminRepositoryProvider)!;
    _load();
  }

  @override
  void dispose() {
    _bank.dispose();
    _wa.dispose();
    _price.dispose();
    for (final _Tier t in _tiers) {
      t.min.dispose();
      t.pct.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    await guard(() async {
      final Map<String, String> ps = await _repo.platformSettings();
      final List<Map<String, dynamic>> r = await _repo.paymentRequests();
      final List<Map<String, dynamic>> t = await _repo.tenants();
      if (!mounted) return;
      setState(() {
        _bank.text = ps['bank_info'] ?? '';
        _wa.text = ps['whatsapp'] ?? '';
        _price.text = (((num.tryParse(ps['price_per_branch'] ?? '0') ?? 0) / 100)).toString();
        for (final _Tier x in _tiers) {
          x.min.dispose();
          x.pct.dispose();
        }
        _tiers
          ..clear()
          ..addAll(_repo.parseTiers(ps['branch_discount_tiers']).map((Map<String, dynamic> x) => _Tier(min: '${x['min_branches'] ?? ''}', pct: '${x['discount_percent'] ?? ''}', from: '${x['valid_from'] ?? ''}', until: '${x['valid_until'] ?? ''}')));
        _reqs = r;
        _names = <String, String>{for (final Map<String, dynamic> x in t) '${x['id']}': '${x['name']}'};
      });
    });
  }

  Future<void> _save() async {
    final double? price = double.tryParse(_price.text.trim());
    if (price == null || price < 0) return say('اكتب سعرًا شهريًا صحيحًا غير سالب.', error: true);
    final List<Map<String, dynamic>> norm = <Map<String, dynamic>>[];
    final Set<int> seen = <int>{};
    for (final _Tier x in _tiers) {
      final int? mn = int.tryParse(x.min.text.trim());
      final double? pc = double.tryParse(x.pct.text.trim());
      if (mn == null || mn < 1 || mn > 100 || pc == null || pc < 0 || pc > 90 || (x.from.isNotEmpty && x.until.isNotEmpty && x.from.compareTo(x.until) > 0) || !seen.add(mn)) {
        return say('راجع شرائح الخصم: عدد الفروع 1–100 بدون تكرار، والخصم 0–90%، وتاريخ البداية قبل النهاية.', error: true);
      }
      norm.add(<String, dynamic>{'min_branches': mn, 'discount_percent': pc, 'valid_from': x.from.isEmpty ? null : x.from, 'valid_until': x.until.isEmpty ? null : x.until});
    }
    if (await guard(() async {
      await _repo.savePlatformSetting('whatsapp', _wa.text.replaceAll(RegExp(r'\D'), ''));
      await _repo.savePlatformSetting('bank_info', _bank.text);
      await _repo.savePlatformSetting('price_per_branch', '${jsRound(price * 100)}');
      await _repo.savePlatformSetting('branch_discount_tiers', jsonEncode(norm));
    }, lock: true)) {
      say('تم حفظ السعر العام وشرائح الخصم.');
      await _load();
    }
  }

  Future<void> _pickDate(_Tier t, bool from) async {
    final DateTime? d = await showDatePicker(context: context, initialDate: DateTime.now(), firstDate: DateTime(2020), lastDate: DateTime(2100));
    if (d == null) return;
    final String s = '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    setState(() => from ? t.from = s : t.until = s);
  }

  @override
  Widget build(BuildContext context) => Column(children: <Widget>[
        SectionCard(title: context.tr('الاشتراكات والدفع'), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
          labeledField(_bank, context.tr('بيانات الحساب البنكي اللي بتظهر للعملاء'), lines: 3),
          labeledField(_wa, context.tr('رقم واتساب دعم منصة سهلة (بالكود الدولي)'), ltr: true),
          labeledField(_price, context.tr('سعر الفرع الأساسي في الشهر (بالجنيه)'), num: true, ltr: true),
          const SizedBox(height: 6),
          Text(context.tr('خصومات عدد الفروع'), style: const TextStyle(fontWeight: FontWeight.w700)),
          Text(context.tr('بتتطبق أعلى شريحة مستوفاة على الفروع اللي بالسعر الأساسي بس.'), style: const TextStyle(fontSize: 12)),
          for (int i = 0; i < _tiers.length; i++)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Column(children: <Widget>[
                  Row(children: <Widget>[Expanded(child: labeledField(_tiers[i].min, context.tr('من عدد فروع'), num: true, ltr: true)), const SizedBox(width: 8), Expanded(child: labeledField(_tiers[i].pct, context.tr('الخصم %'), num: true, ltr: true))]),
                  Row(children: <Widget>[
                    TextButton(onPressed: () => _pickDate(_tiers[i], true), child: Text('${context.tr('يبدأ')}: ${_tiers[i].from.isEmpty ? '—' : _tiers[i].from}')),
                    TextButton(onPressed: () => _pickDate(_tiers[i], false), child: Text('${context.tr('ينتهي')}: ${_tiers[i].until.isEmpty ? '—' : _tiers[i].until}')),
                    const Spacer(),
                    IconButton(onPressed: () => setState(() => _tiers.removeAt(i)), icon: const Icon(Icons.delete_outline)),
                  ]),
                ]),
              ),
            ),
          Wrap(spacing: 8, children: <Widget>[
            OutlinedButton(onPressed: () => setState(() => _tiers.add(_Tier())), child: Text(context.tr('إضافة شريحة خصم'))),
            FilledButton(onPressed: busy ? null : _save, child: Text(context.tr('حفظ'))),
          ]),
        ])),
        SectionCard(title: context.tr('طلبات التحويل'), child: Column(children: <Widget>[
          if (_reqs.isEmpty) Text(context.tr('مفيش طلبات.')),
          for (final Map<String, dynamic> r in _reqs)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text('${_names['${r['tenant_id']}'] ?? '—'} · ${r['months']} ${context.tr('شهر')} · ${fmt((r['amount'] as num?)?.toInt() ?? 0)}'),
              subtitle: Text('${r['reference'] ?? ''}  ${r['note'] ?? ''}\n${context.tr(r['status'] == 'pending' ? 'قيد المراجعة' : r['status'] == 'approved' ? 'اتفعّل' : 'مرفوض')} · ${dateStr(r['created_at'])}', textDirection: TextDirection.ltr),
              isThreeLine: true,
              trailing: r['status'] == 'pending'
                  ? Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
                      IconButton(
                          tooltip: context.tr('قبول'),
                          icon: const Icon(Icons.check_circle_outline),
                          onPressed: () async {
                            if (await guard(() => _repo.decidePayment('${r['id']}', true))) say('اتفعّل الاشتراك');
                            await _load();
                          }),
                      IconButton(
                          tooltip: context.tr('رفض'),
                          icon: const Icon(Icons.cancel_outlined),
                          onPressed: () async {
                            if (await guard(() => _repo.decidePayment('${r['id']}', false))) say('اترفض');
                            await _load();
                          }),
                    ])
                  : null,
            ),
        ])),
      ]);
}

class _Owners extends ConsumerStatefulWidget {
  const _Owners({super.key});
  @override
  ConsumerState<_Owners> createState() => _OwnersState();
}

class _OwnersState extends ConsumerState<_Owners> with ActState<_Owners> {
  late AdminRepository _repo;
  List<Map<String, dynamic>> _ts = <Map<String, dynamic>>[];
  String _q = '';
  Map<String, dynamic>? _sel;
  final TextEditingController _email = TextEditingController();
  final TextEditingController _name = TextEditingController();
  final TextEditingController _code = TextEditingController();
  final TextEditingController _br = TextEditingController(text: '1');
  String _status = 'trial';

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
    _code.dispose();
    _br.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    await guard(() async {
      final List<Map<String, dynamic>> t = await _repo.tenants();
      if (!mounted) return;
      setState(() {
        _ts = t;
        if (_sel != null) {
          final int i = t.indexWhere((Map<String, dynamic> x) => x['id'] == _sel!['id']);
          _sel = i < 0 ? null : t[i];
        }
      });
    });
  }

  Future<void> _addOwner() async {
    final String code = _code.text.trim().toUpperCase();
    if (!_codeRe.hasMatch(code)) return say('كود الشركة حروف إنجليزي وأرقام وشرطة (2 إلى 20)', error: true);
    if (!_emailRe.hasMatch(_email.text.trim())) return say('اكتب إيميل جوجل بتاع صاحب الحساب', error: true);
    if (await guard(() async {
      try {
        await _repo.addOwner(email: _email.text.trim(), name: _name.text.trim(), code: code, branches: int.tryParse(_br.text.trim()) ?? 1, status: _status);
      } catch (e) {
        throw Exception(adminErr(e));
      }
    }, lock: true)) {
      say('تمت إضافة الحساب الرئيسي. يدخل بجوجل بنفس الإيميل.');
      _email.clear();
      _name.clear();
      _code.clear();
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final List<Map<String, dynamic>> shown = _ts.where((Map<String, dynamic> t) {
      final String q = _q.trim().toLowerCase();
      return q.isEmpty || '${t['name']} ${t['code']} ${t['owner_email']}'.toLowerCase().contains(q);
    }).toList();
    final int active = _ts.where((Map<String, dynamic> t) => t['is_active'] != false && t['sub_status'] != 'expired').length;
    if (_sel != null) return _detail(context, _sel!);
    return Column(children: <Widget>[
      SectionCard(title: context.tr('إضافة صاحب نشاط'), subtitle: context.tr('مفيش تسجيل ذاتي: إنت بتضيف الحساب الرئيسي بإيميل جوجل.'), child: Column(children: <Widget>[
        labeledField(_email, context.tr('إيميل جوجل بتاع صاحب الحساب'), ltr: true),
        labeledField(_name, context.tr('اسم النشاط')),
        Row(children: <Widget>[Expanded(child: labeledField(_code, context.tr('كود الشركة'), ltr: true)), const SizedBox(width: 8), Expanded(child: labeledField(_br, context.tr('عدد الفروع'), num: true, ltr: true))]),
        dropdown<String>(context, label: context.tr('الحالة'), value: _status, items: <DropdownMenuItem<String>>[DropdownMenuItem<String>(value: 'trial', child: Text(context.tr('تجربة'))), DropdownMenuItem<String>(value: 'active', child: Text(context.tr('مشترك')))], onChanged: (String? v) => setState(() => _status = v ?? 'trial')),
        Align(alignment: AlignmentDirectional.centerStart, child: FilledButton(onPressed: busy ? null : _addOwner, child: Text(context.tr('إضافة')))),
      ])),
      SectionCard(title: '${context.tr('أصحاب الأنشطة')} (${_ts.length} · ${context.tr('نشط')} $active)', child: Column(children: <Widget>[
        TextField(decoration: InputDecoration(hintText: context.tr('بحث بالاسم أو الكود أو الإيميل'), isDense: true, prefixIcon: const Icon(Icons.search)), onChanged: (String v) => setState(() => _q = v)),
        for (final Map<String, dynamic> t in shown)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text('${t['name']} · ${t['code'] ?? ''}'),
            subtitle: Text('${t['owner_email'] ?? ''}\n${context.tr(t['sub_status'] == 'trial' ? 'تجربة' : t['sub_status'] == 'expired' ? 'منتهي' : 'مشترك')} · ${t['is_active'] == false ? context.tr('موقوف') : context.tr('شغال')}', textDirection: TextDirection.ltr),
            isThreeLine: true,
            onTap: () => setState(() => _sel = t),
          ),
      ])),
    ]);
  }

  Widget _detail(BuildContext context, Map<String, dynamic> t) {
    final String id = '${t['id']}';
    final TextEditingController planned = TextEditingController(text: '${t['planned_branches'] ?? 1}');
    final TextEditingController fee = TextEditingController(text: t['monthly_fee_override'] == null ? '' : '${(t['monthly_fee_override'] as num) / 100}');
    final TextEditingController bname = TextEditingController();
    String biz = '${t['business_type'] ?? 'retail'}';
    final List<String> mods = ((t['modules'] ?? t['engines'] ?? <dynamic>[]) as List<dynamic>).map((dynamic e) => '$e').toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
      TextButton.icon(onPressed: () => setState(() => _sel = null), icon: const Icon(Icons.arrow_back), label: Text(context.tr('رجوع'))),
      SectionCard(title: '${t['name']} · ${t['code'] ?? ''}', child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
        Text('${t['owner_email'] ?? ''}', textDirection: TextDirection.ltr),
        Text('${context.tr('التجربة تنتهي')}: ${dateStr(t['trial_ends_at'])} · ${context.tr('الاشتراك لحد')}: ${dateStr(t['subscription_until'])}', style: const TextStyle(fontSize: 12)),
        SwitchListTile(dense: true, value: t['is_active'] != false, title: Text(context.tr('الحساب شغال')), onChanged: (bool v) async {
          await guard(() => _repo.updateTenant(id, <String, dynamic>{'is_active': v}));
          await _load();
        }),
        Wrap(spacing: 6, children: <Widget>[for (final String m in mods) Chip(label: Text(m), visualDensity: VisualDensity.compact), if (mods.isEmpty) Text(context.tr('لم يتم تفعيل وحدات بعد'))]),
        const Divider(),
        Row(children: <Widget>[
          Expanded(child: labeledField(planned, context.tr('عدد الفروع المخطط (1–100)'), num: true, ltr: true)),
          const SizedBox(width: 8),
          Expanded(child: labeledField(fee, context.tr('سعر مخصص للشركة (جنيه/شهر)'), num: true, ltr: true)),
        ]),
        FilledButton(
            onPressed: () async {
              final int? p = int.tryParse(planned.text.trim());
              if (p == null || p < 1 || p > 100) return say('عدد الفروع لازم يكون من 1 إلى 100.', error: true);
              final double? f = fee.text.trim().isEmpty ? null : double.tryParse(fee.text.trim());
              if (fee.text.trim().isNotEmpty && (f == null || f < 0)) return say('سعر الشركة لازم يكون قيمة صحيحة غير سالبة.', error: true);
              if (await guard(() => _repo.updateTenant(id, <String, dynamic>{'planned_branches': p, 'monthly_fee_override': f == null ? null : jsRound(f * 100)}))) say('اتحفظ.');
              await _load();
            },
            child: Text(context.tr('حفظ الفروع والسعر'))),
      ])),
      SectionCard(title: context.tr('إضافة فرع'), child: Row(children: <Widget>[
        Expanded(child: labeledField(bname, context.tr('اسم الفرع'))),
        const SizedBox(width: 8),
        FilledButton(
            onPressed: () async {
              if (bname.text.trim().isEmpty) return;
              if (await guard(() async {
                try {
                  await _repo.adminCreateBranch(id, bname.text.trim());
                } catch (e) {
                  throw Exception(adminErr(e));
                }
              }, lock: true)) {
                say('تم إنشاء الفرع.');
                bname.clear();
              }
            },
            child: Text(context.tr('إضافة'))),
      ])),
      SectionCard(title: context.tr('تغيير نوع النشاط'), subtitle: context.tr('بيمسح كل البيانات القديمة.'), child: StatefulBuilder(builder: (BuildContext c, StateSetter set) => Column(children: <Widget>[
            dropdown<String>(context, label: context.tr('النشاط الجديد'), value: biz, items: <DropdownMenuItem<String>>[for (final (String, String) b in kBizTypes) DropdownMenuItem<String>(value: b.$1, child: Text(context.tr(b.$2)))], onChanged: (String? v) => set(() => biz = v ?? biz)),
            OutlinedButton(
                style: OutlinedButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
                onPressed: () async {
                  if (!await confirm('تغيير النشاط ومسح البيانات القديمة؟', 'العملية دي مينفعش ترجع فيها.')) return;
                  if (await guard(() => _repo.resetActivity(id, biz), lock: true)) say('اتغيّر النشاط واتمسحت البيانات القديمة');
                  await _load();
                },
                child: Text(context.tr('تغيير ومسح البيانات'))),
          ]))),
      TeamPanel(ctx: ref.read(sessionContextProvider)!, tenantId: id, isSuper: true),
    ]);
  }
}

class _Support extends ConsumerStatefulWidget {
  const _Support({super.key});
  @override
  ConsumerState<_Support> createState() => _SupportState();
}

class _SupportState extends ConsumerState<_Support> with ActState<_Support> {
  late AdminRepository _repo;
  List<Map<String, dynamic>> _rows = <Map<String, dynamic>>[];
  Map<String, String> _names = <String, String>{};

  @override
  void initState() {
    super.initState();
    _repo = ref.read(adminRepositoryProvider)!;
    _load();
  }

  Future<void> _load() async {
    await guard(() async {
      final List<Map<String, dynamic>> r = await _repo.supportReports();
      final List<Map<String, dynamic>> t = await _repo.tenants();
      if (mounted) setState(() {
        _rows = r;
        _names = <String, String>{for (final Map<String, dynamic> x in t) '${x['id']}': '${x['name']}'};
      });
    }, lock: true);
  }

  String _label(String s) => s == 'new' ? 'جديد' : s == 'in_progress' ? 'قيد المتابعة' : s == 'resolved' ? 'تم الحل' : 'مغلق';

  @override
  Widget build(BuildContext context) => SectionCard(title: context.tr('بلاغات الدعم المحفوظة'), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
        OutlinedButton(onPressed: busy ? null : _load, child: Text(context.tr(busy ? 'جاري التحديث…' : 'تحديث البلاغات'))),
        if (_rows.isEmpty) Padding(padding: const EdgeInsets.all(8), child: Text(context.tr('مفيش بلاغات.'))),
        for (final Map<String, dynamic> r in _rows)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                Text('${_names['${r['tenant_id']}'] ?? '—'} · ${context.tr(_label('${r['status']}'))} · ${dateStr(r['created_at'])}', style: const TextStyle(fontWeight: FontWeight.w700)),
                Text(context.tr(r['report_scope'] == 'platform' ? 'دعم منصة سهلة' : 'بلاغ نشاط'), style: const TextStyle(fontSize: 12)),
                if ('${r['reporter_name'] ?? ''}'.isNotEmpty) Text('${context.tr('الاسم')}: ${r['reporter_name']}'),
                if ('${r['reporter_phone'] ?? ''}'.isNotEmpty) Text('${context.tr('الهاتف')}: ${r['reporter_phone']}', textDirection: TextDirection.ltr),
                Text('${r['message'] ?? ''}'),
                Wrap(spacing: 6, children: <Widget>[
                  for (final String s in const <String>['new', 'in_progress', 'resolved', 'closed'])
                    if (s != r['status'])
                      OutlinedButton(
                          onPressed: () async {
                            await guard(() => _repo.setReportStatus('${r['id']}', s));
                            await _load();
                          },
                          child: Text(context.tr(_label(s)))),
                ]),
              ]),
            ),
          ),
      ]));
}
