// شركات الشحن + لوحة المتجر + إعدادات الدفع — مطابق لـ ShippingCompanies/StoreDashboard/PaymentSettings.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:sahla/core/localization/app_localizations.dart';
import 'package:sahla/core/logic/money.dart';
import 'package:sahla/core/logic/store.dart';
import 'package:sahla/core/widgets/common.dart';
import 'package:sahla/features/activities/presentation/act_common.dart';
import 'package:sahla/features/auth/domain/session_context.dart';
import 'package:sahla/features/auth/presentation/auth_controller.dart';
import 'package:sahla/features/store/data/store_repository.dart';

// ------------------------------------------------------------------ شركات الشحن
class ShippingCompaniesScreen extends ConsumerStatefulWidget {
  const ShippingCompaniesScreen({super.key});
  @override
  ConsumerState<ShippingCompaniesScreen> createState() => _Ship();
}

class _Ship extends ConsumerState<ShippingCompaniesScreen> with ActState<ShippingCompaniesScreen> {
  late final StoreRepository _repo;
  late final String _cur;
  final TextEditingController _name = TextEditingController(), _fee = TextEditingController();
  List<Map<String, dynamic>> _rows = <Map<String, dynamic>>[];

  @override
  void initState() {
    super.initState();
    _repo = ref.read(storeRepositoryProvider)!;
    _cur = ref.read(sessionContextProvider)!.currency;
    _load();
  }

  @override
  void dispose() {
    _name.dispose();
    _fee.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    await guard(() async {
      final List<Map<String, dynamic>> r = await _repo.shipping();
      if (mounted) setState(() => _rows = r);
    });
  }

  Future<void> _run(Future<void> Function() f) async {
    if (await guard(f)) await _load();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(context.tr('شركات الشحن'))),
        body: ListView(padding: const EdgeInsets.all(12), children: <Widget>[
          Card(
              child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(children: <Widget>[
              Text(context.tr('ضيف شركات الشحن اللي بتتعامل معاها وتكلفة كل شركة.')),
              labeledField(_name, context.tr('اسم الشركة')),
              labeledField(_fee, context.tr('تكلفة الشحن'), num: true, ltr: true),
              FilledButton(
                  onPressed: () => _run(() async {
                        if (_name.text.trim().isEmpty) throw Exception('اكتب اسم الشركة');
                        await _repo.addShipping(_name.text.trim(), toMinor(_fee.text.isEmpty ? '0' : _fee.text));
                        _name.clear();
                        _fee.clear();
                      }),
                  child: Text(context.tr('إضافة'))),
            ]),
          )),
          for (final Map<String, dynamic> r in _rows)
            Card(
                child: ListTile(
              title: Text('${r['name']}'),
              subtitle: Text(fmt(numOf(r['fee']).round(), _cur)),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
                Switch(value: r['is_active'] == true, onChanged: (bool v) => _run(() => _repo.setShippingActive('${r['id']}', v))),
                IconButton(
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () async {
                      if (await confirm('حذف الشركة؟')) await _run(() => _repo.deleteShipping('${r['id']}'));
                    }),
              ]),
            )),
          if (_rows.isEmpty) Padding(padding: const EdgeInsets.all(16), child: Text(context.tr('لسه مضفتش شركات شحن.'))),
        ]),
      );
}

// ------------------------------------------------------------------ لوحة المتجر
class StoreDashboardScreen extends ConsumerStatefulWidget {
  const StoreDashboardScreen({super.key});
  @override
  ConsumerState<StoreDashboardScreen> createState() => _Dash();
}

class _Dash extends ConsumerState<StoreDashboardScreen> with ActState<StoreDashboardScreen> {
  late final StoreRepository _repo;
  late final SessionContext _ctx;
  int _days = 30;
  Map<String, dynamic>? _s;

  @override
  void initState() {
    super.initState();
    _repo = ref.read(storeRepositoryProvider)!;
    _ctx = ref.read(sessionContextProvider)!;
    _load();
  }

  Future<void> _load() async {
    final int d = _days;
    await guard(() async {
      final Map<String, dynamic> r = await _repo.analytics(d);
      if (mounted && d == _days) setState(() => _s = r);
    });
  }

  String _n(Object? v) => numOf(v).round().toString();
  String _egp(Object? v) => fmt(numOf(v).round(), _ctx.currency);

  @override
  Widget build(BuildContext context) {
    final Map<String, dynamic>? s = _s;
    final String code = _ctx.profile.tenantId ?? '';
    final List<MapEntry<String, Object?>> funnel = s == null
        ? <MapEntry<String, Object?>>[]
        : <MapEntry<String, Object?>>[MapEntry<String, Object?>('زيارات', s['visits']), MapEntry<String, Object?>('مشاهدة منتج', s['product_views']), MapEntry<String, Object?>('إضافة للسلة', s['add_to_cart']), MapEntry<String, Object?>('بدء الدفع', s['checkout_started']), MapEntry<String, Object?>('طلبات', s['orders'])];
    final num top = funnel.fold<num>(1, (num a, MapEntry<String, Object?> e) => numOf(e.value) > a ? numOf(e.value) : a);
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('لوحة المتجر'))),
      body: ListView(padding: const EdgeInsets.all(12), children: <Widget>[
        Card(
            child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(children: <Widget>[
            QrBox('NVSTORE|$code', size: 96),
            const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
              Text(context.tr('كود متجرك'), style: const TextStyle(fontWeight: FontWeight.w700)),
              SelectableText(code, textDirection: TextDirection.ltr, style: const TextStyle(fontSize: 12)),
              TextButton(onPressed: () async {
                await Clipboard.setData(ClipboardData(text: code));
                say('اتنسخ');
              }, child: Text(context.tr('انسخ الكود'))),
            ])),
          ]),
        )),
        SegmentedButton<int>(
          segments: <ButtonSegment<int>>[ButtonSegment<int>(value: 1, label: Text(context.tr('اليوم'))), ButtonSegment<int>(value: 7, label: Text(context.tr('7 أيام'))), ButtonSegment<int>(value: 30, label: Text(context.tr('30 يوم')))],
          selected: <int>{_days},
          onSelectionChanged: (Set<int> v) {
            setState(() => _days = v.first);
            _load();
          },
        ),
        const SizedBox(height: 8),
        if (s == null) const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator())) else ...<Widget>[
          Wrap(spacing: 8, runSpacing: 8, children: <Widget>[
            _kpi('الزوار', _n(s['unique_visitors'])),
            _kpi('الطلبات', _n(s['orders'])),
            _kpi('المبيعات', _egp(s['revenue'])),
            _kpi('متوسط الطلب', _egp(s['average_order_value'])),
            _kpi('نسبة الشراء', '${_n(s['conversion_rate'])}٪'),
            _kpi('عملاء متكررين', _n(s['repeat_customers'])),
          ]),
          Card(
              child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
              Text(context.tr('من الزيارة للطلب'), style: const TextStyle(fontWeight: FontWeight.w700)),
              for (final MapEntry<String, Object?> f in funnel)
                Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: Row(children: <Widget>[
                  SizedBox(width: 92, child: Text(context.tr(f.key), style: const TextStyle(fontSize: 12))),
                  Expanded(child: LinearProgressIndicator(value: (numOf(f.value) / top).clamp(0.02, 1.0).toDouble(), minHeight: 10)),
                  SizedBox(width: 48, child: Text(_n(f.value), textAlign: TextAlign.end)),
                ])),
            ]),
          )),
          Card(
              child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
              Text(context.tr('الأكثر مبيعاً'), style: const TextStyle(fontWeight: FontWeight.w700)),
              for (final dynamic p in ((s['top_products'] as List<dynamic>?) ?? <dynamic>[]).take(6))
                ListTile(dense: true, title: Text('${(p as Map)['product_name']}'), subtitle: Text('${_n(p['qty'])} ${context.tr('وحدة')}'), trailing: Text(_egp(p['revenue']))),
              if (((s['top_products'] as List<dynamic>?) ?? <dynamic>[]).isEmpty) Text(context.tr('لسه مفيش مبيعات من المتجر في المدة دي.')),
            ]),
          )),
          if (((s['sources'] as List<dynamic>?) ?? <dynamic>[]).isNotEmpty)
            Card(
                child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
                Text(context.tr('الزوار جايين منين'), style: const TextStyle(fontWeight: FontWeight.w700)),
                for (final dynamic x in (s['sources'] as List<dynamic>).take(5)) ListTile(dense: true, title: Text(('${(x as Map)['source'] ?? ''}').isEmpty ? context.tr('مباشر') : '${x['source']}'), trailing: Text(_n(x['visits']))),
              ]),
            )),
        ],
      ]),
    );
  }

  Widget _kpi(String label, String v) => SizedBox(width: 150, child: Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[Text(context.tr(label), style: const TextStyle(fontSize: 12)), Text(v, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700))]))));
}

// ------------------------------------------------------------------ إعدادات الدفع
class PaymentSettingsScreen extends ConsumerStatefulWidget {
  const PaymentSettingsScreen({super.key});
  @override
  ConsumerState<PaymentSettingsScreen> createState() => _Pay();
}

class _Pay extends ConsumerState<PaymentSettingsScreen> with ActState<PaymentSettingsScreen> {
  late final StoreRepository _repo;
  late final SessionContext _ctx;
  String? _branch;
  bool _manual = false, _prepaid = false, _acctOn = false;
  final Map<String, TextEditingController> _c = <String, TextEditingController>{
    for (final String k in <String>['instapay_address', 'mobile_wallet_number', 'bank_name', 'bank_account_name', 'bank_account_number']) k: TextEditingController(),
  };
  static const Map<String, String> _lbl = <String, String>{
    'instapay_address': 'عنوان InstaPay',
    'mobile_wallet_number': 'رقم المحفظة',
    'bank_name': 'اسم البنك',
    'bank_account_name': 'اسم صاحب الحساب',
    'bank_account_number': 'رقم الحساب / IBAN',
  };

  @override
  void initState() {
    super.initState();
    _repo = ref.read(storeRepositoryProvider)!;
    _ctx = ref.read(sessionContextProvider)!;
    _branch = _ctx.branches.isEmpty ? null : _ctx.branches.first.id;
    guard(() async {
      final Map<String, dynamic> s = await _repo.paymentSettings();
      if (mounted) setState(() {
        _manual = s['manual_transfer'] == true;
        _prepaid = s['is_prepaid_enabled'] == true;
      });
    });
    _loadAcct();
  }

  @override
  void dispose() {
    for (final TextEditingController c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _loadAcct() async {
    final String? b = _branch;
    if (b == null) return;
    await guard(() async {
      final Map<String, dynamic> a = await _repo.branchAccount(b);
      if (!mounted) return;
      setState(() {
        for (final MapEntry<String, TextEditingController> e in _c.entries) {
          e.value.text = '${a[e.key] ?? ''}';
        }
        _acctOn = a['is_enabled'] == true;
      });
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(context.tr('إعدادات الدفع'))),
        body: ListView(padding: const EdgeInsets.all(12), children: <Widget>[
          SectionCard(
            title: context.tr('طرق الدفع في المتجر'),
            child: Column(children: <Widget>[
              SwitchListTile(title: Text(context.tr('التحويل المباشر (InstaPay / محفظة / بنك)')), value: _manual, onChanged: (bool v) => setState(() => _manual = v)),
              SwitchListTile(title: Text(context.tr('الدفع الإلكتروني بالبطاقة')), subtitle: Text(context.tr('مفاتيح البوابة بتتظبط من إعدادات المنصة، مش من التطبيق.')), value: _prepaid, onChanged: (bool v) => setState(() => _prepaid = v)),
              FilledButton(
                  onPressed: busy
                      ? null
                      : () async {
                          if (await guard(() => _repo.savePaymentSettings(<String, dynamic>{'manual_transfer': _manual, 'is_prepaid_enabled': _prepaid}), lock: true)) say('اتحفظ');
                        },
                  child: Text(context.tr('حفظ'))),
            ]),
          ),
          SectionCard(
            title: context.tr('حساب تحويل الفرع'),
            child: Column(children: <Widget>[
              dropdown<String>(context, label: context.tr('الفرع'), value: _branch, items: <DropdownMenuItem<String>>[for (final Branch b in _ctx.branches) DropdownMenuItem<String>(value: b.id, child: Text(b.name))], onChanged: (String? v) {
                setState(() => _branch = v);
                _loadAcct();
              }),
              for (final MapEntry<String, TextEditingController> e in _c.entries) labeledField(e.value, context.tr(_lbl[e.key]!), ltr: true),
              SwitchListTile(title: Text(context.tr('تفعيل الحساب للعملاء')), value: _acctOn, onChanged: (bool v) => setState(() => _acctOn = v)),
              FilledButton(
                  onPressed: busy || _branch == null
                      ? null
                      : () async {
                          String t(String k) => _c[k]!.text.trim();
                          if (_acctOn && t('instapay_address').isEmpty && t('mobile_wallet_number').isEmpty && t('bank_account_number').isEmpty) return say('ضيف وسيلة تحويل واحدة على الأقل قبل التفعيل', error: true);
                          final bool ok = await guard(() => _repo.saveBranchAccount(_branch!, <String, dynamic>{for (final String k in _c.keys) k: t(k).isEmpty ? null : t(k), 'is_enabled': _acctOn}), lock: true);
                          if (ok) say('اتحفظ');
                        },
                  child: Text(context.tr('حفظ حساب الفرع'))),
            ]),
          ),
        ]),
      );
}
