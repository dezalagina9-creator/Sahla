// إعدادات النشاط للحساب الرئيسي: أسعار، رواتب، تخفيضات المنيو، مديولات، فريق، فروع — مطابق لـ OwnerSettings.tsx.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:sahla/core/localization/app_localizations.dart';
import 'package:sahla/core/logic/import_engine.dart' show parseNumber;
import 'package:sahla/core/logic/money.dart';
import 'package:sahla/core/logic/screens.dart';
import 'package:sahla/core/logic/subscription.dart';
import 'package:sahla/core/widgets/common.dart';
import 'package:sahla/features/activities/presentation/act_common.dart';
import 'package:sahla/features/admin/data/admin_repository.dart';
import 'package:sahla/features/admin/presentation/team_panel.dart';
import 'package:sahla/features/auth/domain/session_context.dart';
import 'package:sahla/features/auth/presentation/auth_controller.dart';

class OwnerSettingsScreen extends ConsumerStatefulWidget {
  const OwnerSettingsScreen({super.key});
  @override
  ConsumerState<OwnerSettingsScreen> createState() => _S();
}

class _S extends ConsumerState<OwnerSettingsScreen> {
  String _sec = 'prices';
  @override
  Widget build(BuildContext context) {
    final SessionContext c = ref.watch(sessionContextProvider)!;
    final bool rest = c.businessType == 'restaurant';
    final List<(String, String)> tabs = <(String, String)>[('prices', 'الأسعار'), ('salaries', 'الرواتب'), if (rest) ('discounts', 'التخفيضات'), ('modules', 'المديولات'), ('team', 'الموظفين والصلاحيات'), ('branches', 'الفروع والمخازن')];
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('إعدادات النشاط'))),
      body: ListView(padding: const EdgeInsets.all(12), children: <Widget>[
        Wrap(spacing: 6, children: <Widget>[for (final (String, String) t in tabs) ChoiceChip(label: Text(context.tr(t.$2)), selected: _sec == t.$1, onSelected: (_) => setState(() => _sec = t.$1))]),
        const SizedBox(height: 8),
        if (_sec == 'prices') _Prices(key: const ValueKey<String>('p'), ctx: c, rest: rest),
        if (_sec == 'salaries') _Salaries(key: const ValueKey<String>('s'), ctx: c),
        if (_sec == 'discounts') const _Discounts(key: ValueKey<String>('d')),
        if (_sec == 'modules') const _Modules(key: ValueKey<String>('m')),
        if (_sec == 'team') TeamPanel(key: const ValueKey<String>('t'), ctx: c, tenantId: c.profile.tenantId!),
        if (_sec == 'branches') _Branches(key: const ValueKey<String>('b'), ctx: c),
      ]),
    );
  }
}

/// قائمة اختيار بالبحث (أول 100).
class _Picker extends StatefulWidget {
  const _Picker({required this.rows, required this.sel, required this.onChanged, this.extra});
  final List<Map<String, dynamic>> rows;
  final Set<String> sel;
  final ValueChanged<Set<String>> onChanged;
  final String Function(Map<String, dynamic>)? extra;
  @override
  State<_Picker> createState() => _PickerState();
}

class _PickerState extends State<_Picker> {
  String _q = '';
  @override
  Widget build(BuildContext context) {
    final List<Map<String, dynamic>> f = widget.rows.where((Map<String, dynamic> r) => _q.isEmpty || '${r['name']}'.toLowerCase().contains(_q.toLowerCase())).take(100).toList();
    return Column(children: <Widget>[
      TextField(decoration: InputDecoration(hintText: context.tr('بحث بالاسم'), isDense: true, prefixIcon: const Icon(Icons.search)), onChanged: (String v) => setState(() => _q = v.trim())),
      Row(children: <Widget>[
        TextButton(onPressed: () => widget.onChanged(<String>{...widget.sel, ...f.map((Map<String, dynamic> r) => '${r['id']}')}), child: Text(context.tr('تحديد الظاهر'))),
        TextButton(onPressed: () => widget.onChanged(<String>{}), child: Text(context.tr('مسح التحديد'))),
        const Spacer(),
        Text('${context.tr('المحدد')}: ${widget.sel.length}'),
      ]),
      SizedBox(
          height: 260,
          child: ListView(children: <Widget>[
            for (final Map<String, dynamic> r in f)
              CheckboxListTile(dense: true, value: widget.sel.contains('${r['id']}'), title: Text('${r['name']}'), subtitle: widget.extra == null ? null : Text(widget.extra!(r)), onChanged: (bool? v) {
                final Set<String> n = <String>{...widget.sel};
                v == true ? n.add('${r['id']}') : n.remove('${r['id']}');
                widget.onChanged(n);
              }),
          ])),
    ]);
  }
}

// ------------------------------------------------------------------ أسعار بنسبة
class _Prices extends ConsumerStatefulWidget {
  const _Prices({super.key, required this.ctx, required this.rest});
  final SessionContext ctx;
  final bool rest;
  @override
  ConsumerState<_Prices> createState() => _PricesS();
}

class _PricesS extends ConsumerState<_Prices> with ActState<_Prices> {
  late final AdminRepository _repo;
  bool _menu = false;
  String _scope = 'all', _cat = '';
  int _round = 1;
  Set<String> _sel = <String>{};
  List<Map<String, dynamic>> _rows = <Map<String, dynamic>>[];
  final TextEditingController _pct = TextEditingController();
  bool _ok = false;

  @override
  void initState() {
    super.initState();
    _repo = ref.read(adminRepositoryProvider)!;
    _menu = widget.rest;
    _load();
  }

  @override
  void dispose() {
    _pct.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    await guard(() async {
      final List<Map<String, dynamic>> r = await _repo.priceRows(_menu);
      if (mounted) setState(() => _rows = r);
    });
  }

  List<String>? get _ids => _scope == 'all' ? null : (_scope == 'cat' ? _rows.where((Map<String, dynamic> r) => '${r['cat']}' == _cat).map((Map<String, dynamic> r) => '${r['id']}').toList() : _sel.toList());

  @override
  Widget build(BuildContext context) {
    final double? p = parseNumber(_pct.text);
    final int count = _ids?.length ?? _rows.length;
    final bool valid = validAdjustPct(p, max: 500) && count > 0 && (_scope != 'cat' || _cat.isNotEmpty);
    final List<String> cats = _rows.map((Map<String, dynamic> r) => '${r['cat'] ?? ''}').where((String c) => c.isNotEmpty && c != 'null').toSet().toList();
    final Map<String, dynamic>? first = _rows.firstOrNull;
    final String unit = _menu ? 'وجبة' : 'صنف';
    return SectionCard(
      title: context.tr('زيادة / تخفيض الأسعار بنسبة مئوية'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
        if (widget.rest) SegmentedButton<bool>(segments: <ButtonSegment<bool>>[ButtonSegment<bool>(value: false, label: Text(context.tr('الأصناف'))), ButtonSegment<bool>(value: true, label: Text(context.tr('وجبات المنيو')))], selected: <bool>{_menu}, onSelectionChanged: (Set<bool> v) {
          setState(() {
            _menu = v.first;
            _scope = 'all';
            _sel = <String>{};
          });
          _load();
        }),
        SegmentedButton<String>(segments: <ButtonSegment<String>>[ButtonSegment<String>(value: 'all', label: Text('${context.tr('الكل')} (${_rows.length})')), ButtonSegment<String>(value: 'cat', label: Text(context.tr('قسم'))), ButtonSegment<String>(value: 'pick', label: Text(context.tr('اختيار')))], selected: <String>{_scope}, onSelectionChanged: (Set<String> v) => setState(() => _scope = v.first)),
        if (_scope == 'cat') dropdown<String>(context, label: context.tr('القسم'), value: _cat.isEmpty ? null : _cat, items: <DropdownMenuItem<String>>[for (final String c in cats) DropdownMenuItem<String>(value: c, child: Text(c))], onChanged: (String? v) => setState(() => _cat = v ?? '')),
        if (_scope == 'pick') _Picker(rows: _rows, sel: _sel, onChanged: (Set<String> s) => setState(() => _sel = s), extra: (Map<String, dynamic> r) => fmt(numOf(r['price']).round(), widget.ctx.currency)),
        labeledField(_pct, context.tr('النسبة % (سالب = تخفيض)'), num: true, ltr: true, onChanged: (_) => setState(() => _ok = false)),
        dropdown<int>(context, label: context.tr('تقريب السعر'), value: _round, items: <DropdownMenuItem<int>>[DropdownMenuItem<int>(value: 1, child: Text(context.tr('بدون (لأقرب قرش)'))), DropdownMenuItem<int>(value: 50, child: Text(context.tr('لأقرب 50 قرش'))), DropdownMenuItem<int>(value: 100, child: Text(context.tr('لأقرب جنيه')))], onChanged: (int? v) => setState(() => _round = v ?? 1)),
        if (valid && first != null) Text('${context.tr('هيتعدّل')} $count ${context.tr(unit)}. ${context.tr('مثال')}: ${first['name']}: ${fmt(numOf(first['price']).round(), widget.ctx.currency)} ← ${fmt(adjustedPrice(numOf(first['price']).round(), p!, _round), widget.ctx.currency)}', style: const TextStyle(fontSize: 12)),
        if (!_ok) FilledButton(onPressed: valid ? () => setState(() => _ok = true) : null, child: Text(context.tr('تطبيق'))) else Row(children: <Widget>[
          Expanded(child: Text('${context.tr('تأكيد تعديل')} $count ${context.tr('سعر بنسبة')} $p%؟', style: const TextStyle(fontWeight: FontWeight.w700))),
          FilledButton(
              onPressed: busy
                  ? null
                  : () async {
                      int n = 0;
                      final bool ok = await guard(() async => n = await _repo.priceAdjust(p!, _ids, _round, _menu), lock: true);
                      if (!mounted) return;
                      setState(() => _ok = false);
                      if (ok) {
                        say('اتعدّل سعر $n ${context.tr(unit)} بنسبة $p%');
                        _pct.clear();
                        await _load();
                      }
                    },
              child: Text(context.tr('أيوه، طبّق'))),
          TextButton(onPressed: () => setState(() => _ok = false), child: Text(context.tr('إلغاء'))),
        ]),
      ]),
    );
  }
}

// ------------------------------------------------------------------ رواتب بنسبة
class _Salaries extends ConsumerStatefulWidget {
  const _Salaries({super.key, required this.ctx});
  final SessionContext ctx;
  @override
  ConsumerState<_Salaries> createState() => _SalS();
}

class _SalS extends ConsumerState<_Salaries> with ActState<_Salaries> {
  late final AdminRepository _repo;
  List<Map<String, dynamic>> _rows = <Map<String, dynamic>>[];
  bool _all = true, _ok = false;
  Set<String> _sel = <String>{};
  final TextEditingController _pct = TextEditingController();

  @override
  void initState() {
    super.initState();
    _repo = ref.read(adminRepositoryProvider)!;
    _load();
  }

  @override
  void dispose() {
    _pct.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    await guard(() async {
      final List<Map<String, dynamic>> r = await _repo.activeEmployees();
      if (mounted) setState(() => _rows = r);
    });
  }

  @override
  Widget build(BuildContext context) {
    final double? p = parseNumber(_pct.text);
    final int count = _all ? _rows.length : _sel.length;
    final bool valid = validAdjustPct(p, max: 300) && count > 0;
    return SectionCard(
      title: context.tr('رفع المرتبات بنسبة مئوية'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
        SegmentedButton<bool>(segments: <ButtonSegment<bool>>[ButtonSegment<bool>(value: true, label: Text('${context.tr('كل الموظفين')} (${_rows.length})')), ButtonSegment<bool>(value: false, label: Text(context.tr('أختارهم')))], selected: <bool>{_all}, onSelectionChanged: (Set<bool> v) => setState(() => _all = v.first)),
        if (!_all) _Picker(rows: _rows, sel: _sel, onChanged: (Set<String> s) => setState(() => _sel = s), extra: (Map<String, dynamic> r) => fmt(numOf(r['salary']).round(), widget.ctx.currency)),
        labeledField(_pct, context.tr('النسبة %'), num: true, ltr: true, onChanged: (_) => setState(() => _ok = false)),
        if (!_ok) FilledButton(onPressed: valid ? () => setState(() => _ok = true) : null, child: Text(context.tr('تطبيق'))) else Row(children: <Widget>[
          Expanded(child: Text('${context.tr('تأكيد تعديل مرتب')} $count ${context.tr('موظف بنسبة')} $p%؟', style: const TextStyle(fontWeight: FontWeight.w700))),
          FilledButton(
              onPressed: busy
                  ? null
                  : () async {
                      int n = 0;
                      final bool ok = await guard(() async => n = await _repo.salaryAdjust(p!, _all ? null : _sel.toList()), lock: true);
                      if (!mounted) return;
                      setState(() => _ok = false);
                      if (ok) {
                        say('اتعدّل مرتب $n موظف بنسبة $p%');
                        _pct.clear();
                        await _load();
                      }
                    },
              child: Text(context.tr('أيوه، طبّق'))),
          TextButton(onPressed: () => setState(() => _ok = false), child: Text(context.tr('إلغاء'))),
        ]),
      ]),
    );
  }
}

// ------------------------------------------------------------------ تخفيضات المنيو
class _Discounts extends ConsumerStatefulWidget {
  const _Discounts({super.key});
  @override
  ConsumerState<_Discounts> createState() => _DiscS();
}

class _DiscS extends ConsumerState<_Discounts> with ActState<_Discounts> {
  late final AdminRepository _repo;
  List<Map<String, dynamic>> _rows = <Map<String, dynamic>>[];
  Set<String> _sel = <String>{};
  final TextEditingController _pct = TextEditingController();

  @override
  void initState() {
    super.initState();
    _repo = ref.read(adminRepositoryProvider)!;
    _load();
  }

  @override
  void dispose() {
    _pct.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    await guard(() async {
      final List<Map<String, dynamic>> r = await _repo.menuItems();
      if (mounted) setState(() => _rows = r);
    });
  }

  @override
  Widget build(BuildContext context) {
    final double? p = parseNumber(_pct.text);
    final bool valid = p != null && p >= 0 && p <= 90 && _sel.isNotEmpty;
    return SectionCard(
      title: context.tr('تخفيضات المنيو'),
      child: Column(children: <Widget>[
        Text(context.tr('اختار الوجبات واكتب النسبة. 0 = شيل التخفيض. بيظهر للزباين كلمة «تخفيض» والنسبة.'), style: const TextStyle(fontSize: 12)),
        _Picker(rows: _rows, sel: _sel, onChanged: (Set<String> s) => setState(() => _sel = s), extra: (Map<String, dynamic> r) => numOf(r['discount_pct']) > 0 ? '${context.tr('تخفيض')} ${r['discount_pct']}%' : ''),
        labeledField(_pct, context.tr('نسبة التخفيض %'), num: true, ltr: true, onChanged: (_) => setState(() {})),
        FilledButton(
            onPressed: busy || !valid
                ? null
                : () async {
                    int n = 0;
                    final bool ok = await guard(() async => n = await _repo.setDiscount(_sel.toList(), p!.round()), lock: true);
                    if (ok) {
                      say(p == 0 ? 'اتشال التخفيض من $n وجبة' : 'اتحط تخفيض ${p!.round()}% على $n وجبة');
                      setState(() => _sel = <String>{});
                      _pct.clear();
                      await _load();
                    }
                  },
            child: Text(context.tr('تطبيق'))),
      ]),
    );
  }
}

// ------------------------------------------------------------------ المديولات
class _Modules extends ConsumerStatefulWidget {
  const _Modules({super.key});
  @override
  ConsumerState<_Modules> createState() => _ModS();
}

class _ModS extends ConsumerState<_Modules> with ActState<_Modules> {
  late final AdminRepository _repo;
  late List<String> _sel;

  @override
  void initState() {
    super.initState();
    _repo = ref.read(adminRepositoryProvider)!;
    final SessionContext c = ref.read(sessionContextProvider)!;
    _sel = List<String>.of(c.modules ?? <String>[]);
  }

  @override
  Widget build(BuildContext context) => SectionCard(
        title: context.tr('المديولات المفعّلة'),
        child: Column(children: <Widget>[
          for (final OptModule m in kOptionalModules)
            CheckboxListTile(dense: true, value: _sel.contains(m.key), title: Text(context.tr(m.ar)), subtitle: Text(context.tr(m.descAr), style: const TextStyle(fontSize: 12)), onChanged: (bool? v) => setState(() => v == true ? _sel.add(m.key) : _sel.remove(m.key))),
          FilledButton(
              onPressed: busy
                  ? null
                  : () async {
                      if (await guard(() => _repo.setModules(_sel), lock: true)) {
                        say('اتحفظت المديولات. هتظهر بعد ما تعمل تحديث للجلسة.');
                        await ref.read(authControllerProvider.notifier).reload();
                      }
                    },
              child: Text(context.tr('حفظ'))),
        ]),
      );
}

// ------------------------------------------------------------------ الفروع
class _Branches extends ConsumerStatefulWidget {
  const _Branches({super.key, required this.ctx});
  final SessionContext ctx;
  @override
  ConsumerState<_Branches> createState() => _BrS();
}

class _BrS extends ConsumerState<_Branches> with ActState<_Branches> {
  late final AdminRepository _repo;
  List<Map<String, dynamic>> _rows = <Map<String, dynamic>>[], _wh = <Map<String, dynamic>>[];
  final TextEditingController _name = TextEditingController();

  @override
  void initState() {
    super.initState();
    _repo = ref.read(adminRepositoryProvider)!;
    _load();
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    await guard(() async {
      final List<Map<String, dynamic>> b = await _repo.branches(), w = await _repo.branchWarehouses();
      if (mounted) setState(() {
        _rows = b;
        _wh = w;
      });
    });
  }

  int get _planned => (widget.ctx.sub?.raw['planned_branches'] as num?)?.toInt() ?? 1;

  @override
  Widget build(BuildContext context) {
    final int limit = _planned < 1 ? 1 : _planned;
    final int active = _rows.where((Map<String, dynamic> x) => x['is_active'] != false).length;
    return SectionCard(
      title: context.tr('إدارة الفروع والمخازن والمتاجر'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
        Text(context.tr('كل فرع جديد بينشأ معاه مخزن فرعي ومتجر مستقل تلقائي.'), style: const TextStyle(fontSize: 12)),
        Text('${context.tr('الفروع النشطة')}: $active / $limit', style: const TextStyle(fontWeight: FontWeight.w700)),
        labeledField(_name, context.tr('اسم الفرع الجديد')),
        FilledButton(
            onPressed: busy || active >= limit
                ? null
                : () async {
                    if (_name.text.trim().length < 2) return say('اكتب اسم الفرع (حرفين على الأقل).', error: true);
                    if (await guard(() async {
                      try {
                        await _repo.createBranch(_name.text.trim());
                      } catch (e) {
                        throw Exception(adminErr(e));
                      }
                    }, lock: true)) {
                      say('تم إنشاء الفرع ومخزنه ومتجره.');
                      _name.clear();
                      await ref.read(authControllerProvider.notifier).reload();
                      await _load();
                    }
                  },
            child: Text(context.tr('إضافة فرع + مخزن + متجر'))),
        for (final Map<String, dynamic> b in _rows) ListTile(dense: true, title: Text('${b['name']}'), subtitle: Text('${context.tr('الكود')}: ${b['code'] ?? '—'} · ${_wh.where((Map<String, dynamic> w) => w['branch_id'] == b['id']).map((Map<String, dynamic> w) => '${w['name']}').join('، ')}'), trailing: Text(context.tr(b['is_active'] == false ? 'موقوف' : 'نشط'))),
      ]),
    );
  }
}
