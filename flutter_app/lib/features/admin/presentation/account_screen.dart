// حسابي والاشتراك: حالة الاشتراك، الدفع بالتحويل، خطة المديولات، واتساب، حذف الحساب — مطابق لـ Account.tsx.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:sahla/core/localization/app_localizations.dart';
import 'package:sahla/core/logic/money.dart';
import 'package:sahla/core/logic/screens.dart';
import 'package:sahla/core/logic/subscription.dart';
import 'package:sahla/core/widgets/common.dart';
import 'package:sahla/features/activities/presentation/act_common.dart';
import 'package:sahla/features/admin/data/admin_repository.dart';
import 'package:sahla/features/auth/domain/session_context.dart';
import 'package:sahla/features/auth/presentation/auth_controller.dart';

class AccountScreen extends ConsumerStatefulWidget {
  const AccountScreen({super.key});
  @override
  ConsumerState<AccountScreen> createState() => _AccountState();
}

class _AccountState extends ConsumerState<AccountScreen> with ActState<AccountScreen> {
  late AdminRepository _repo;
  Map<String, dynamic> _sub = <String, dynamic>{};
  String _wa = '';
  int _months = 1;
  bool _confirmDel = false;
  final TextEditingController _ref = TextEditingController();
  final TextEditingController _note = TextEditingController();

  @override
  void initState() {
    super.initState();
    _repo = ref.read(adminRepositoryProvider)!;
    _load();
  }

  @override
  void dispose() {
    _ref.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final Map<String, dynamic>? s = await _repo.mySubscription();
      final String w = await _repo.contactWhatsapp();
      if (mounted) setState(() {
        _sub = s ?? <String, dynamic>{};
        _wa = w;
      });
    } catch (_) {/* أوفلاين: نعرض المحفوظ */}
  }

  int _i(String k) => (_sub[k] as num?)?.toInt() ?? 0;
  String _d(dynamic s) {
    return s == null ? '—' : dateStr('$s');
  }

  Future<void> _wapp(String text) => launchUrl(Uri.parse('https://wa.me/$_wa?text=${Uri.encodeComponent(text)}'), mode: LaunchMode.externalApplication);

  @override
  Widget build(BuildContext context) {
    final SessionContext c = ref.watch(sessionContextProvider)!;
    final Subscription? sub = c.sub;
    final bool owner = c.profile.role.wire == 'cfo';
    final String state = '${_sub['state'] ?? sub?.state.name ?? ''}';
    final int? daysLeft = (_sub['days_left'] as num?)?.toInt() ?? sub?.daysLeft;
    final SubState st = SubState.parse(state);
    final SubBanner b = subBanner(st, daysLeft);
    final int monthly = _i('monthly_total') > 0 ? _i('monthly_total') : _i('price_per_branch') * (_i('planned_branches') < 1 ? 1 : _i('planned_branches'));
    final int amount = subscriptionAmount(monthly, 1, _months);
    final Map<String, dynamic>? last = _sub['last_request'] is Map ? Map<String, dynamic>.from(_sub['last_request'] as Map) : null;
    final String until = _d(st == SubState.trial ? (_sub['trial_ends_at'] ?? sub?.trialEndsAt) : (_sub['subscription_until'] ?? sub?.subscriptionUntil));
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('حسابي والاشتراك'))),
      body: ListView(padding: const EdgeInsets.all(12), children: <Widget>[
        SectionCard(title: context.tr('الاشتراك'), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
          Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: <Widget>[
            Chip(label: Text(context.tr(switch (st) { SubState.trial => 'تجربة مجانية', SubState.active => 'مشترك', SubState.expired => 'منتهي', _ => 'موقوف' }))),
            if (daysLeft != null && st != SubState.expired) Text('${context.tr('باقي')} $daysLeft ${context.tr('يوم')}'),
            Text('${context.tr('ينتهي')}: $until', style: const TextStyle(fontSize: 12)),
          ]),
          if (b == SubBanner.trialWarn || b == SubBanner.renewWarn || b == SubBanner.expired)
            Padding(padding: const EdgeInsets.only(top: 8), child: Text(context.tr(b == SubBanner.expired ? 'الاشتراك انتهى. حوّل المبلغ وابعت رقم العملية عشان يتفعّل تاني. بياناتك محفوظة.' : 'الاشتراك قرّب يخلص. حوّل المبلغ قبل الانتهاء عشان ما يتوقفش الشغل.'), style: TextStyle(color: Theme.of(context).colorScheme.error))),
          if (last != null)
            Padding(padding: const EdgeInsets.only(top: 8), child: Text('${context.tr('آخر طلب')}: ${context.tr(last['status'] == 'pending' ? 'قيد المراجعة' : last['status'] == 'approved' ? 'اتفعّل' : 'مرفوض')}  ${last['reference'] ?? ''}')),
          if (!owner) Padding(padding: const EdgeInsets.only(top: 8), child: Text(context.tr('الاشتراك بيديره صاحب العمل.'))),
        ])),
        if (owner) ...<Widget>[
          SectionCard(title: context.tr('الدفع بالتحويل البنكي'), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
            SelectableText('${_sub['bank_info'] ?? '—'}'),
            const Divider(),
            _row(context.tr('عدد الفروع النشطة'), '${_sub['active_branches'] ?? '—'}'),
            _row(context.tr('سعر الفرع الأساسي'), fmt(_i('price_per_branch'), c.currency)),
            if (((_sub['branch_discount_percent'] ?? _sub['branch_discount_pct']) as num? ?? 0) > 0) _row(context.tr('خصم عدد الفروع'), '${_sub['branch_discount_percent'] ?? _sub['branch_discount_pct']}%'),
            _row(context.tr('الإجمالي الشهري'), fmt(monthly, c.currency), bold: true),
            const SizedBox(height: 8),
            Row(children: <Widget>[
              Text(context.tr('المدة')),
              const SizedBox(width: 8),
              DropdownButton<int>(value: _months, items: <int>[1, 3, 6, 12].map((int m) => DropdownMenuItem<int>(value: m, child: Text('$m ${context.tr('شهر')}'))).toList(), onChanged: (int? v) => setState(() => _months = v ?? 1)),
              const Spacer(),
              Text('${context.tr('المطلوب')}: ${fmt(amount, c.currency)}', style: const TextStyle(fontWeight: FontWeight.w800)),
            ]),
            labeledField(_ref, context.tr('رقم عملية التحويل / المرجع'), ltr: true, onChanged: (_) => setState(() {})),
            labeledField(_note, context.tr('ملاحظة (اختياري)')),
            FilledButton(
                onPressed: busy || _ref.text.trim().isEmpty
                    ? null
                    : () async {
                        if (await guard(() async {
                          try {
                            await _repo.requestPayment(_months, _ref.text.trim(), _note.text.trim().isEmpty ? null : _note.text.trim());
                          } catch (e) {
                            throw Exception(adminErr(e));
                          }
                        }, lock: true)) {
                          _ref.clear();
                          _note.clear();
                          say('اتبعت طلبك. هيتفعّل الاشتراك بعد مراجعة التحويل.');
                          await _load();
                        }
                      },
                child: Text(context.tr('أرسلت التحويل'))),
            if (_wa.isNotEmpty) OutlinedButton(onPressed: () => _wapp('عايز أدفع اشتراك ${c.tenantCode ?? ''} ($_months شهر)'), child: Text(context.tr('ادفع / تواصل معانا على واتساب'))),
          ])),
          _ModulePlan(ctx: c, sub: _sub, wa: _wa, repo: _repo, onWapp: _wapp),
          if (_wa.isNotEmpty)
            SectionCard(title: context.tr('تغيير نوع النشاط'), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
              Text(context.tr('تغيير النشاط بيمسح كل البيانات القديمة، وبيتم عن طريق الدعم.')),
              TextButton(onPressed: () => _wapp('عايز أغيّر نوع النشاط لـ ${c.tenantCode ?? ''}'), child: Text(context.tr('اطلب التغيير على واتساب'))),
            ])),
        ],
        SectionCard(title: context.tr('حذف الحساب'), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
          Text(context.tr('حذف حسابك نهائي. لو انت صاحب العمل الوحيد، الشركة هتتوقف.')),
          const SizedBox(height: 6),
          if (!_confirmDel)
            OutlinedButton(style: OutlinedButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error), onPressed: () => setState(() => _confirmDel = true), child: Text(context.tr('حذف حسابي')))
          else
            Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: <Widget>[
              Text(context.tr('متأكد؟'), style: const TextStyle(fontWeight: FontWeight.w700)),
              FilledButton(
                  style: FilledButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.error),
                  onPressed: busy
                      ? null
                      : () async {
                          final AuthController auth = ref.read(authControllerProvider.notifier);
                          if (await guard(() async {
                            try {
                              await _repo.deleteAccount();
                            } catch (e) {
                              final String m = adminErr(e);
                              throw Exception(m == 'مش مسموح' ? 'حساب مدير المنصة مينفعش يتحذف من هنا' : m);
                            }
                          }, lock: true)) {
                            await auth.signOut();
                          }
                        },
                  child: Text(context.tr('أيوه، احذف'))),
              OutlinedButton(onPressed: () => setState(() => _confirmDel = false), child: Text(context.tr('لأ'))),
            ]),
        ])),
      ]),
    );
  }

  Widget _row(String k, String v, {bool bold = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: <Widget>[Text(k), Text(v, style: TextStyle(fontWeight: bold ? FontWeight.w800 : FontWeight.w500))]),
      );
}

/// حاسبة خطة المديولات: سعر المديول × عدد المديولات × الفروع الإضافية بعد خصم الفروع + المتجر.
class _ModulePlan extends StatefulWidget {
  const _ModulePlan({required this.ctx, required this.sub, required this.wa, required this.repo, required this.onWapp});
  final SessionContext ctx;
  final Map<String, dynamic> sub;
  final String wa;
  final AdminRepository repo;
  final Future<void> Function(String) onWapp;
  @override
  State<_ModulePlan> createState() => _ModulePlanState();
}

class _ModulePlanState extends State<_ModulePlan> {
  late Set<String> _sel;
  int _months = 1;
  bool _store = false;

  @override
  void initState() {
    super.initState();
    _sel = <String>{...(widget.ctx.modules ?? <String>[])}..removeWhere((String m) => m == 'settings' || m == 'surveillance');
    _store = _sel.contains('store');
  }

  @override
  Widget build(BuildContext context) {
    final int planned = (widget.sub['planned_branches'] as num?)?.toInt() ?? 1;
    final double pct = ((widget.sub['branch_discount_percent'] ?? widget.sub['branch_discount_pct']) as num?)?.toDouble() ?? 0;
    final List<OptModule> mods = kOptionalModules.where((OptModule m) => m.key != 'settings' && m.key != 'surveillance' && m.key != 'store').toList();
    final int n = _sel.where((String k) => k != 'store').length;
    final PlanOut p = planTotal(modules: n, months: _months, extraBranches: planned > 1 ? planned - 1 : 0, branchDiscountPct: pct, store: _store);
    return SectionCard(
      title: context.tr('احسب اشتراكك حسب المديولات'),
      subtitle: context.tr('سعر المديول 5 دولار شهريًا، والمتجر الإلكتروني 5 دولار في السنة.'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
        for (final OptModule m in mods) CheckboxListTile(dense: true, value: _sel.contains(m.key), title: Text(context.tr(m.ar)), onChanged: (bool? v) => setState(() => v == true ? _sel.add(m.key) : _sel.remove(m.key))),
        SwitchListTile(dense: true, value: _store, title: Text(context.tr('المتجر الإلكتروني')), onChanged: (bool v) => setState(() => _store = v)),
        Row(children: <Widget>[
          Text(context.tr('المدة')),
          const SizedBox(width: 8),
          DropdownButton<int>(value: _months, items: <int>[1, 3, 6, 12, 24].map((int m) => DropdownMenuItem<int>(value: m, child: Text('$m ${context.tr('شهر')}'))).toList(), onChanged: (int? v) => setState(() => _months = v ?? 1)),
        ]),
        Text('${context.tr('شهريًا')}: \$${(p.perMonth / 100).toStringAsFixed(2)}'),
        Text('${context.tr('الإجمالي')}: \$${(p.total / 100).toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.w800)),
        if (widget.wa.isNotEmpty)
          OutlinedButton(onPressed: () => widget.onWapp('عايز أفعّل ${_sel.join(', ')}${_store ? ' + المتجر' : ''} لمدة $_months شهر (${(p.total / 100).toStringAsFixed(2)}\$) - ${widget.ctx.tenantCode ?? ''}'), child: Text(context.tr('اطلب التفعيل على واتساب'))),
      ]),
    );
  }
}
