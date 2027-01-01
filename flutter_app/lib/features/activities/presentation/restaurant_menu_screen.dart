// المنيو (مطابق لـ Menu في Restaurant.tsx): أقسام، أصناف، قائمة الفرع، ووصفات الأصناف وربطها بالمخزون.
// صفحة الخيارات (البنّاء) جزء من مرحلة المتجر (6).
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:sahla/core/localization/app_localizations.dart';
import 'package:sahla/core/logic/money.dart';
import 'package:sahla/core/widgets/common.dart';
import 'package:sahla/features/activities/data/activity_repository.dart';
import 'package:sahla/features/activities/presentation/act_common.dart';
import 'package:sahla/features/auth/domain/session_context.dart';
import 'package:sahla/features/auth/presentation/auth_controller.dart';

class RestaurantMenuScreen extends ConsumerStatefulWidget {
  const RestaurantMenuScreen({super.key});
  @override
  ConsumerState<RestaurantMenuScreen> createState() => _S();
}

class _S extends ConsumerState<RestaurantMenuScreen> with ActState<RestaurantMenuScreen> {
  late final ActivityRepository _repo;
  late final SessionContext _ctx;
  List<Map<String, dynamic>> _cats = <Map<String, dynamic>>[], _items = <Map<String, dynamic>>[], _products = <Map<String, dynamic>>[], _recipes = <Map<String, dynamic>>[];
  Map<String, Map<String, dynamic>> _rules = <String, Map<String, dynamic>>{};
  final Map<String, TextEditingController> _rulePrice = <String, TextEditingController>{};
  final Map<String, bool> _ruleAvail = <String, bool>{};
  String _branch = '', _cat = '', _rItem = '', _rProd = '';
  final TextEditingController _cn = TextEditingController(), _cne = TextEditingController(), _n = TextEditingController(), _ne = TextEditingController(), _pr = TextEditingController(), _ds = TextEditingController(), _img = TextEditingController(), _rq = TextEditingController(text: '1'), _rw = TextEditingController(text: '0');

  bool get _canBranch => <String>['cfo', 'branch_manager'].contains(_ctx.profile.role.wire);

  @override
  void initState() {
    super.initState();
    _repo = ref.read(activityRepositoryProvider);
    _ctx = ref.read(sessionContextProvider)!;
    _branch = _ctx.branches.firstOrNull?.id ?? '';
    unawaited(_load());
  }

  @override
  void dispose() {
    for (final TextEditingController c in <TextEditingController>[_cn, _cne, _n, _ne, _pr, _ds, _img, _rq, _rw, ..._rulePrice.values]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() => guard(() async {
        final List<List<Map<String, dynamic>>> r = await Future.wait(<Future<List<Map<String, dynamic>>>>[_repo.menuCategories(), _repo.menuItems(), _repo.rawProducts(), _repo.recipes()]);
        if (!mounted) return;
        setState(() {
          _cats = r[0];
          _items = r[1];
          _products = r[2];
          _recipes = r[3];
          if (_rItem.isEmpty && _items.isNotEmpty) _rItem = '${_items.first['id']}';
        });
        await _loadRules();
      });

  Future<void> _loadRules() async {
    if (_branch.isEmpty || _items.isEmpty) return;
    await guard(() async {
      final Map<String, Map<String, dynamic>> saved = await _repo.branchMenuRules(_branch);
      if (!mounted) return;
      setState(() {
        _rules = saved;
        for (final Map<String, dynamic> i in _items) {
          final String id = '${i['id']}';
          final Map<String, dynamic>? s = saved[id];
          _ruleAvail[id] = s == null ? true : s['is_available'] == true;
          final TextEditingController c = _rulePrice.putIfAbsent(id, () => TextEditingController());
          c.text = s?['price'] == null ? '' : '${(s!['price'] as num) / 100}';
        }
      });
    });
  }

  Future<void> _run(Future<void> Function() f) async {
    if (await guard(f)) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final String cur = _ctx.currency;
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('المنيو'))),
      body: ListView(padding: const EdgeInsets.all(14), children: <Widget>[
        SectionCard(
          title: context.tr('الأقسام'),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
            labeledField(_cn, context.tr('اسم القسم')),
            labeledField(_cne, 'Name (EN)', ltr: true),
            FilledButton(
              onPressed: () {
                if (_cn.text.trim().isEmpty) return;
                final String a = _cn.text.trim(), b = _cne.text.trim();
                _cn.clear();
                _cne.clear();
                _run(() => _repo.addCategory(a, b.isEmpty ? null : b, _cats.length));
              },
              child: Text(context.tr('إضافة قسم')),
            ),
            Wrap(spacing: 6, children: <Widget>[
              for (final Map<String, dynamic> c in _cats)
                InputChip(label: Text('${c['name']}'), onDeleted: () async {
                  if (await confirm('حذف ${c['name']}؟')) _run(() => _repo.deleteCategory('${c['id']}'));
                }),
            ]),
          ]),
        ),
        SectionCard(
          title: context.tr('صنف جديد'),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
            labeledField(_n, context.tr('اسم الصنف')),
            labeledField(_ne, 'Name (EN)', ltr: true),
            labeledField(_pr, context.tr('السعر'), num: true),
            dropdown<String>(context, label: context.tr('القسم'), value: _cat, items: <DropdownMenuItem<String>>[DropdownMenuItem<String>(value: '', child: Text(context.tr('بدون قسم'))), for (final Map<String, dynamic> c in _cats) DropdownMenuItem<String>(value: '${c['id']}', child: Text('${c['name']}'))], onChanged: (String? v) => setState(() => _cat = v ?? '')),
            labeledField(_ds, context.tr('وصف قصير (اختياري)')),
            labeledField(_img, context.tr('رابط صورة (اختياري)'), ltr: true),
            FilledButton(
              onPressed: () {
                if (_n.text.trim().isEmpty || _pr.text.trim().isEmpty || (double.tryParse(_pr.text) ?? -1) < 0) return say(context.tr('اكتب الاسم وسعراً صحيحاً'), error: true);
                final Map<String, dynamic> row = <String, dynamic>{
                  'category_id': _cat.isEmpty ? null : _cat,
                  'name': _n.text.trim(),
                  'name_en': _ne.text.trim().isEmpty ? null : _ne.text.trim(),
                  'description': _ds.text.trim().isEmpty ? null : _ds.text.trim(),
                  'image_url': _img.text.trim().isEmpty ? null : _img.text.trim(),
                  'price': toMinor(_pr.text),
                  'sort': _items.length,
                };
                for (final TextEditingController c in <TextEditingController>[_n, _ne, _pr, _ds, _img]) {
                  c.clear();
                }
                _run(() => _repo.addMenuItem(row));
              },
              child: Text(context.tr('إضافة للمنيو')),
            ),
          ]),
        ),
        for (final Map<String, dynamic> i in _items)
          Card(
            elevation: 0,
            child: ListTile(
              title: Text('${i['name']}${i['name_en'] != null ? ' / ${i['name_en']}' : ''}'),
              subtitle: Text('${_cats.where((Map<String, dynamic> c) => c['id'] == i['category_id']).map((Map<String, dynamic> c) => c['name']).firstOrNull ?? '—'}  •  ${fmt(((i['price'] as num?) ?? 0).toInt(), cur)}'),
              leading: Switch(value: i['is_available'] == true, onChanged: (bool v) => _run(() => _repo.updateMenuItem('${i['id']}', <String, dynamic>{'is_available': v}))),
              trailing: IconButton(icon: const Icon(Icons.delete_outline, color: Colors.red), onPressed: () async {
                if (await confirm('حذف ${i['name']}؟')) _run(() => _repo.deleteMenuItem('${i['id']}'));
              }),
            ),
          ),
        if (_items.isEmpty) Card(child: Padding(padding: const EdgeInsets.all(16), child: Text(context.tr('المنيو فاضي. ضيف أقسام وأصناف وتظهر للعملاء فوراً.')))),
        if (_ctx.branches.isNotEmpty && _canBranch) _branchCard(context, cur),
        _recipeCard(context),
      ]),
    );
  }

  Widget _branchCard(BuildContext context, String cur) => SectionCard(
        title: context.tr('قائمة المطعم حسب الفرع'),
        subtitle: context.tr('كل فرع يقدر يوقف أصنافاً غير متاحة عنده أو يحدد سعراً مختلفاً، بينما تظل بيانات الصنف الأساسية مشتركة.'),
        child: Column(children: <Widget>[
          dropdown<String>(context, label: context.tr('الفرع'), value: _branch, items: <DropdownMenuItem<String>>[for (final Branch b in _ctx.branches) DropdownMenuItem<String>(value: b.id, child: Text(b.name))], onChanged: (String? v) {
            setState(() => _branch = v ?? '');
            _loadRules();
          }),
          for (final Map<String, dynamic> i in _items)
            ListTile(
              dense: true,
              leading: Checkbox(value: _ruleAvail['${i['id']}'] ?? true, onChanged: (bool? v) => setState(() => _ruleAvail['${i['id']}'] = v ?? true)),
              title: Text('${i['name']}'),
              subtitle: SizedBox(height: 40, child: TextField(controller: _rulePrice.putIfAbsent('${i['id']}', () => TextEditingController()), keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(isDense: true, hintText: '${context.tr('السعر العام')} ${fmt(((i['price'] as num?) ?? 0).toInt(), cur)}'))),
              trailing: TextButton(
                onPressed: () async {
                  final String id = '${i['id']}', t = _rulePrice[id]?.text.trim() ?? '';
                  if (await guard(() => _repo.saveBranchMenuRule(_branch, id, _ruleAvail[id] ?? true, t.isEmpty ? null : toMinor(t)))) say(context.tr('تم حفظ إعداد الصنف لهذا الفرع.'));
                },
                child: Text(context.tr('حفظ')),
              ),
            ),
        ]),
      );

  Widget _recipeCard(BuildContext context) => SectionCard(
        title: context.tr('وصفات الأصناف وربط المخزون'),
        subtitle: context.tr('حدد المواد الخام التي يستهلكها كل صنف، والكمية اللازمة لكل وجبة ونسبة الهالك. عند تسليم الطلب تُخصم المكونات من مخزون فرع المطعم ويُحسب سعر التكلفة في الفاتورة.'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
          dropdown<String>(context, label: context.tr('صنف المنيو'), value: _rItem, items: <DropdownMenuItem<String>>[for (final Map<String, dynamic> i in _items) DropdownMenuItem<String>(value: '${i['id']}', child: Text('${i['name']}'))], onChanged: (String? v) => setState(() => _rItem = v ?? '')),
          dropdown<String>(context, label: context.tr('المادة الخام'), value: _rProd, items: <DropdownMenuItem<String>>[for (final Map<String, dynamic> p in _products) DropdownMenuItem<String>(value: '${p['id']}', child: Text('${p['name']} · ${p['sku'] ?? ''} · ${p['unit'] ?? ''}', overflow: TextOverflow.ellipsis))], onChanged: (String? v) => setState(() => _rProd = v ?? '')),
          Row(children: <Widget>[Expanded(child: labeledField(_rq, context.tr('الكمية لكل وجبة'), num: true)), const SizedBox(width: 8), Expanded(child: labeledField(_rw, context.tr('الهالك %'), num: true))]),
          if (_products.isEmpty) Text(context.tr('أضف المواد الخام أولاً إلى قائمة المنتجات والمخزون.')),
          FilledButton(
            onPressed: _items.isEmpty || _products.isEmpty ? null : () {
              final double q = double.tryParse(_rq.text.replaceAll(',', '.')) ?? 0, w = double.tryParse(_rw.text.replaceAll(',', '.')) ?? -1;
              if (_rItem.isEmpty || _rProd.isEmpty || q <= 0 || w < 0 || w > 100) return say(context.tr('اختار صنفاً ومادة خام، وحدد كمية صحيحة ونسبة هالك من 0 إلى 100'), error: true);
              _run(() => _repo.saveRecipe(_rItem, _rProd, q, w));
            },
            child: Text(context.tr('حفظ المكون')),
          ),
          for (final Map<String, dynamic> r in _recipes)
            ListTile(
              dense: true,
              title: Text('${_items.where((Map<String, dynamic> x) => x['id'] == r['menu_item_id']).map((Map<String, dynamic> x) => x['name']).firstOrNull ?? context.tr('صنف محذوف')}  ←  ${_products.where((Map<String, dynamic> x) => x['id'] == r['product_id']).map((Map<String, dynamic> x) => x['name']).firstOrNull ?? context.tr('مادة محذوفة')}'),
              subtitle: Text('${r['qty']}  •  ${context.tr('الهالك')} ${numOf(r['waste_pct'])}%'),
              trailing: IconButton(icon: const Icon(Icons.delete_outline, color: Colors.red), onPressed: () async {
                if (await confirm('حذف مكون الوصفة؟')) _run(() => _repo.deleteRecipe('${r['id']}'));
              }),
            ),
          if (_recipes.isEmpty) Text(context.tr('لم يتم ربط وصفات بعد. الأصناف غير المرتبطة ستظهر طلباتها بحالة «وصفة ناقصة» ولن تخصم مكونات عشوائياً.')),
        ]),
      );
}
