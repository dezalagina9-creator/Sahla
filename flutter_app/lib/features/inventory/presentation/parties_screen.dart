// العملاء والموردين (مطابق لـ Parties.tsx). استيراد الإكسل والأرصدة الافتتاحية بالإكسل في مرحلة 7.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:sahla/core/localization/app_localizations.dart';
import 'package:sahla/core/logic/money.dart';
import 'package:sahla/core/widgets/common.dart';
import 'package:sahla/features/auth/domain/session_context.dart';
import 'package:sahla/features/auth/presentation/auth_controller.dart';
import 'package:sahla/features/inventory/data/inventory_repository.dart';

class PartiesScreen extends ConsumerStatefulWidget {
  const PartiesScreen({super.key});
  @override
  ConsumerState<PartiesScreen> createState() => _PartiesScreenState();
}

class _PartiesScreenState extends ConsumerState<PartiesScreen> {
  late final InventoryRepository _repo;
  late final SessionContext _ctx;
  String _kind = 'customers';
  List<Map<String, dynamic>> _rows = <Map<String, dynamic>>[];
  bool _loading = true;
  final TextEditingController _name = TextEditingController(), _phone = TextEditingController(), _addr = TextEditingController(), _bal = TextEditingController(), _lim = TextEditingController(), _q = TextEditingController();

  @override
  void initState() {
    super.initState();
    _repo = ref.read(inventoryRepositoryProvider);
    _ctx = ref.read(sessionContextProvider)!;
    unawaited(_load());
  }

  @override
  void dispose() {
    for (final TextEditingController c in <TextEditingController>[_name, _phone, _addr, _bal, _lim, _q]) {
      c.dispose();
    }
    super.dispose();
  }

  void _say(String m, {bool error = false}) {
    if (mounted) toast(context, m, error: error);
  }

  Future<void> _load() async {
    try {
      final List<Map<String, dynamic>> r = await _repo.parties(_kind);
      if (mounted) setState(() {
        _rows = r;
        _loading = false;
      });
    } catch (e) {
      _say(friendly(e), error: true);
    }
  }

  Future<void> _add() async {
    if (_name.text.trim().isEmpty) return _say(context.tr('اكتب الاسم'), error: true);
    try {
      await _repo.addParty(_kind, name: _name.text, phone: _phone.text, address: _addr.text, opening: toMinor(_bal.text.isEmpty ? 0 : _bal.text), limit: toMinor(_lim.text.isEmpty ? 0 : _lim.text));
      for (final TextEditingController c in <TextEditingController>[_name, _phone, _addr, _bal, _lim]) {
        c.clear();
      }
      _say(context.tr('اتضاف'));
      await _load();
    } catch (e) {
      final String m = friendly(e);
      _say(m.contains('phone_uq') ? context.tr('رقم التليفون موجود قبل كده') : m, error: true);
    }
  }

  Future<void> _editLimit(Map<String, dynamic> r) async {
    final TextEditingController c = TextEditingController(text: (r['credit_limit'] as num?) != null && (r['credit_limit'] as num) > 0 ? '${(r['credit_limit'] as num) / 100}' : '');
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext dc) => AlertDialog(
        title: Text('${dc.tr('حد الآجل')}: ${r['name']}'),
        content: TextField(controller: c, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(hintText: dc.tr('بلا حد'))),
        actions: <Widget>[TextButton(onPressed: () => Navigator.pop(dc, false), child: Text(dc.tr('إلغاء'))), FilledButton(onPressed: () => Navigator.pop(dc, true), child: Text(dc.tr('حفظ')))],
      ),
    );
    final int v = toMinor(c.text.isEmpty ? 0 : c.text);
    c.dispose();
    if (ok != true || v == ((r['credit_limit'] as num?) ?? 0).toInt()) return;
    try {
      await _repo.setCreditLimit('${r['id']}', v);
      _say(context.tr('اتحفظ حد الآجل'));
      await _load();
    } catch (e) {
      _say(friendly(e), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final String q = _q.text.trim().toLowerCase();
    final List<Map<String, dynamic>> shown = _rows.where((Map<String, dynamic> r) => q.isEmpty || '${r['name']}'.toLowerCase().contains(q) || '${r['phone'] ?? ''}'.contains(q)).toList();
    final bool cust = _kind == 'customers';
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('العملاء والموردين')), actions: <Widget>[PopupMenuButton<String>(icon: const Icon(Icons.upload_file), tooltip: context.tr('استيراد إكسل'), onSelected: (String v) => context.push(v), itemBuilder: (BuildContext c) => <PopupMenuEntry<String>>[PopupMenuItem<String>(value: '/import-customers', child: Text(c.tr('استيراد عملاء'))), PopupMenuItem<String>(value: '/import-suppliers', child: Text(c.tr('استيراد موردين'))), PopupMenuItem<String>(value: '/import-balances', child: Text(c.tr('أرصدة افتتاحية')))])]),
      body: ListView(padding: const EdgeInsets.all(14), children: <Widget>[
        SegmentedButton<String>(
          segments: <ButtonSegment<String>>[ButtonSegment<String>(value: 'customers', label: Text(context.tr('العملاء'))), ButtonSegment<String>(value: 'suppliers', label: Text(context.tr('الموردين')))],
          selected: <String>{_kind},
          onSelectionChanged: (Set<String> s) {
            setState(() {
              _kind = s.first;
              _loading = true;
            });
            _load();
          },
        ),
        SectionCard(
          title: context.tr('إضافة'),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
            TextField(controller: _name, decoration: InputDecoration(labelText: context.tr('الاسم'))),
            TextField(controller: _phone, textDirection: TextDirection.ltr, keyboardType: TextInputType.phone, decoration: InputDecoration(labelText: context.tr('التليفون'))),
            TextField(controller: _addr, decoration: InputDecoration(labelText: context.tr('العنوان'))),
            TextField(controller: _bal, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: context.tr('الرصيد الافتتاحي'))),
            if (cust) TextField(controller: _lim, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: context.tr('حد الآجل (0 = بلا حد)'))),
            const SizedBox(height: 8),
            FilledButton(onPressed: _add, child: Text(context.tr('إضافة'))),
          ]),
        ),
        TextField(controller: _q, decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: context.tr('بحث بالاسم أو التليفون')), onChanged: (_) => setState(() {})),
        if (_loading) const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
        for (final Map<String, dynamic> r in shown)
          Card(
            elevation: 0,
            child: ListTile(
              title: Text('${r['name']}'),
              subtitle: Text('${r['phone'] ?? ''}  ${r['address'] ?? ''}\n${context.tr('الرصيد الافتتاحي')}: ${fmt(((r['opening_balance'] as num?) ?? 0).toInt(), _ctx.currency)}'),
              isThreeLine: true,
              trailing: cust ? TextButton(onPressed: () => _editLimit(r), child: Text(((r['credit_limit'] as num?) ?? 0) > 0 ? fmt((r['credit_limit'] as num).toInt(), _ctx.currency) : context.tr('بلا حد'))) : null,
            ),
          ),
        if (!_loading && shown.isEmpty) Padding(padding: const EdgeInsets.all(16), child: Text(context.tr('لا يوجد.'))),
      ]),
    );
  }
}
