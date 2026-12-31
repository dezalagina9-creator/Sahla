import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:sahla/core/localization/app_localizations.dart';
import 'package:sahla/core/logic/money.dart';
import 'package:sahla/core/theme/app_theme.dart';
import 'package:sahla/core/widgets/common.dart';
import 'package:sahla/features/accounting/data/debts_repository.dart';
import 'package:sahla/features/accounting/data/finance_repository.dart';
import 'package:sahla/features/auth/presentation/auth_controller.dart';

/// الديون (الآجل): العملاء (ليك فلوس عندهم) والموردين (عليك فلوس ليهم).
class DebtsScreen extends ConsumerStatefulWidget {
  const DebtsScreen({super.key});

  @override
  ConsumerState<DebtsScreen> createState() => _DebtsScreenState();
}

class _DebtsScreenState extends ConsumerState<DebtsScreen> {
  PartyKind _kind = PartyKind.customer;
  final TextEditingController _q = TextEditingController();
  final TextEditingController _amt = TextEditingController();
  final TextEditingController _note = TextEditingController();
  final List<PartyBalance> _rows = <PartyBalance>[];
  List<Account> _payAccounts = <Account>[];
  String _payAccountId = '';
  DebtTotals? _tot;
  PartyBalance? _sel;
  List<LedgerEntry> _led = <LedgerEntry>[];
  bool _more = false;
  bool _busy = false;
  String? _msg;
  int _gen = 0; // يتجاهل ردود البحث القديمة

  bool get _cust => _kind == PartyKind.customer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await Future.wait<void>(<Future<void>>[_totals(), _load(0, true), _loadPay()]);
    });
  }

  @override
  void dispose() {
    _q.dispose();
    _amt.dispose();
    _note.dispose();
    super.dispose();
  }

  DebtsRepository get _repo => ref.read(debtsRepositoryProvider);

  Future<void> _totals() async {
    try {
      final t = await _repo.totals();
      if (mounted) setState(() => _tot = t);
    } on FinanceException catch (e) {
      if (mounted) setState(() => _msg = e.message);
    }
  }

  Future<void> _loadPay() async {
    try {
      final a = await _repo.paymentAccounts();
      if (!mounted) return;
      setState(() {
        _payAccounts = a;
        _payAccountId = a.where((Account x) => x.code == '1110').map((Account x) => x.id).firstOrNull ?? (a.isEmpty ? '' : a.first.id);
      });
    } on FinanceException {
      /* القائمة اختيارية */
    }
  }

  Future<void> _load(int offset, bool reset) async {
    final gen = ++_gen;
    setState(() => _busy = true);
    try {
      final d = await _repo.balances(_kind, q: _q.text, offset: offset);
      if (!mounted || gen != _gen) return;
      setState(() {
        if (reset) _rows.clear();
        _rows.addAll(d);
        _more = d.length == DebtsRepository.pageSize;
      });
    } on FinanceException catch (e) {
      if (mounted) setState(() => _msg = e.message);
    } finally {
      if (mounted && gen == _gen) setState(() => _busy = false);
    }
  }

  Future<void> _open(PartyBalance r) async {
    setState(() {
      _sel = r;
      _msg = null;
      _amt.clear();
      _note.clear();
    });
    try {
      final l = await _repo.ledger(_kind, r.id);
      if (mounted) setState(() => _led = l);
    } on FinanceException catch (e) {
      if (mounted) setState(() => _msg = e.message);
    }
  }

  Future<void> _add(String kind) async {
    final sel = _sel;
    if (sel == null) return;
    final m = parseMoneyInput(_amt.text);
    if (m <= 0) {
      setState(() => _msg = context.tr('اكتب مبلغ صح'));
      return;
    }
    try {
      await _repo.record(party: _kind, partyId: sel.id, kind: kind, amount: m, note: _note.text, paymentAccountId: _payAccountId);
      final nr = sel.withBalance(sel.balance + (kind == 'credit' ? m : -m));
      if (!mounted) return;
      setState(() {
        final i = _rows.indexWhere((PartyBalance x) => x.id == nr.id);
        if (i >= 0) _rows[i] = nr;
      });
      await _totals();
      await _open(nr);
    } on FinanceException catch (e) {
      if (mounted) setState(() => _msg = e.message);
    }
  }

  String _label(int b) {
    if (b > 0) return _cust ? context.tr('ليك عنده') : context.tr('عليك له');
    if (b < 0) return _cust ? context.tr('ليه عندك (دفع زيادة)') : context.tr('ليك عنده (دفعت زيادة)');
    return context.tr('مفيش رصيد');
  }

  @override
  Widget build(BuildContext context) {
    final cur = ref.watch(sessionContextProvider)?.currency ?? 'EGP';
    final sel = _sel;
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('الديون (الآجل)'))),
      body: ListView(padding: const EdgeInsets.all(16), children: <Widget>[
        if (_tot != null)
          Row(children: <Widget>[
            Expanded(child: _stat(context.tr('الفلوس اللي بره عند العملاء'), fmt(_tot!.receivable, cur), SahlaColors.green)),
            const SizedBox(width: 10),
            Expanded(child: _stat(context.tr('الديون اللي علينا للموردين'), fmt(_tot!.payable, cur), SahlaColors.warn)),
          ]),
        const SizedBox(height: 14),
        SegmentedButton<PartyKind>(
          segments: <ButtonSegment<PartyKind>>[
            ButtonSegment<PartyKind>(value: PartyKind.customer, label: Text(context.tr('العملاء (ليك)'))),
            ButtonSegment<PartyKind>(value: PartyKind.supplier, label: Text(context.tr('الموردين (عليك)'))),
          ],
          selected: <PartyKind>{_kind},
          onSelectionChanged: (Set<PartyKind> s) {
            setState(() {
              _kind = s.first;
              _sel = null;
            });
            _load(0, true);
          },
        ),
        const SizedBox(height: 8),
        Text(context.tr('كل حركة آجل أو تحصيل أو سداد تُرحّل تلقائياً إلى دفتر الأستاذ.'),
            style: TextStyle(color: Theme.of(context).colorScheme.onSurface.withValues(alpha: .6), fontSize: 13)),
        const SizedBox(height: 10),
        TextField(
          controller: _q,
          decoration: InputDecoration(labelText: context.tr('بحث بالاسم'), prefixIcon: const Icon(Icons.search)),
          onChanged: (_) => Future<void>.delayed(const Duration(milliseconds: 300), () {
            if (mounted) _load(0, true);
          }),
        ),
        const SizedBox(height: 10),
        if (_msg != null) Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(_msg!, style: const TextStyle(color: SahlaColors.danger))),
        for (final r in _rows)
          Card(
            elevation: 0,
            margin: const EdgeInsets.only(bottom: 8),
            color: sel?.id == r.id ? Theme.of(context).colorScheme.primary.withValues(alpha: .08) : null,
            child: ListTile(
              onTap: () => _open(r),
              title: Text(r.name, style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(r.phone ?? ''),
              trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: <Widget>[
                Text(fmt(r.balance.abs(), cur), textDirection: TextDirection.ltr, style: const TextStyle(fontWeight: FontWeight.w700)),
                Text(_label(r.balance), style: TextStyle(fontSize: 12, color: r.balance > 0 ? SahlaColors.warn : SahlaColors.green)),
              ]),
            ),
          ),
        if (_rows.isEmpty && !_busy) Text(_cust ? context.tr('مفيش عملاء لسه.') : context.tr('مفيش موردين لسه.')),
        if (_busy) const Padding(padding: EdgeInsets.all(8), child: Center(child: CircularProgressIndicator())),
        if (_more && !_busy) OutlinedButton(onPressed: () => _load(_rows.length, false), child: Text(context.tr('عرض المزيد'))),
        if (sel != null) ...<Widget>[
          const SizedBox(height: 14),
          SectionCard(
            title: '${sel.name}: ${fmt(sel.balance.abs(), cur)} (${_label(sel.balance)})',
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
              TextField(controller: _amt, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: context.tr('المبلغ'))),
              const SizedBox(height: 10),
              TextField(controller: _note, decoration: InputDecoration(labelText: context.tr('ملاحظة (رقم فاتورة…)'))),
              if (_payAccounts.isNotEmpty) ...<Widget>[
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  value: _payAccountId.isEmpty ? null : _payAccountId,
                  isExpanded: true,
                  decoration: InputDecoration(labelText: context.tr('حساب الدفع (للتحصيل/السداد)')),
                  items: <DropdownMenuItem<String>>[
                    for (final a in _payAccounts) DropdownMenuItem<String>(value: a.id, child: Text('${a.code} · ${a.name}')),
                  ],
                  onChanged: (String? v) => setState(() => _payAccountId = v ?? ''),
                ),
              ],
              const SizedBox(height: 12),
              Row(children: <Widget>[
                Expanded(child: FilledButton(onPressed: () => _add('credit'), child: Text(_cust ? context.tr('بيع آجل جديد') : context.tr('شراء آجل جديد')))),
                const SizedBox(width: 10),
                Expanded(child: OutlinedButton(onPressed: () => _add('payment'), child: Text(_cust ? context.tr('تحصيل دفعة') : context.tr('سداد دفعة')))),
              ]),
              const Divider(height: 28),
              for (final l in _led)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text('${ymd(l.createdAt)} · ${(l.note ?? '').contains('إشعار خصم مرتجع مشتريات') ? context.tr('إشعار خصم') : l.kind == 'credit' ? context.tr('آجل') : context.tr('دفعة')}'),
                  subtitle: l.note == null ? null : Text(l.note!),
                  trailing: Text('${l.delta > 0 ? '+' : ''}${fmt(l.delta, cur)}', textDirection: TextDirection.ltr),
                ),
            ]),
          ),
        ],
      ]),
    );
  }

  Widget _stat(String label, String value, Color c) => Card(
        elevation: 0,
        color: c.withValues(alpha: .1),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[
            Text(label, style: const TextStyle(fontSize: 12.5)),
            const SizedBox(height: 6),
            Text(value, textDirection: TextDirection.ltr, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18, color: c)),
          ]),
        ),
      );
}
