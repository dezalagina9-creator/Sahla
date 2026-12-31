import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:sahla/core/localization/app_localizations.dart';
import 'package:sahla/core/logic/accounting.dart';
import 'package:sahla/core/logic/money.dart';
import 'package:sahla/core/logic/permissions.dart';
import 'package:sahla/core/widgets/common.dart';
import 'package:sahla/features/accounting/data/finance_repository.dart';
import 'package:sahla/features/auth/domain/session_access.dart';
import 'package:sahla/features/auth/domain/session_context.dart';
import 'package:sahla/features/auth/presentation/auth_controller.dart';

const Map<String, String> _kSections = <String, String>{
  'acc_accounts': 'شجرة الحسابات',
  'acc_journals': 'القيود اليومية',
  'acc_expenses': 'سندات المصروفات',
  'acc_transfers': 'تحويلات الخزينة والبنوك',
  'acc_trial_balance': 'ميزان المراجعة',
  'acc_profit_loss': 'قائمة الدخل',
  'acc_balance_sheet': 'الميزانية العمومية',
};
const Map<String, String> _kTypes = <String, String>{
  'asset': 'أصول',
  'liability': 'التزامات',
  'equity': 'حقوق ملكية',
  'revenue': 'إيرادات',
  'expense': 'مصروفات',
};

class _DraftLine {
  String accountId = '';
  final TextEditingController debit = TextEditingController();
  final TextEditingController credit = TextEditingController();
  final TextEditingController note = TextEditingController();
  void dispose() {
    debit.dispose();
    credit.dispose();
    note.dispose();
  }

  JournalAmountLine toLine() => JournalAmountLine(
        accountId: accountId.isEmpty ? null : accountId,
        debit: parseMoneyInput(debit.text),
        credit: parseMoneyInput(credit.text),
        description: note.text,
      );
}

/// المحاسبة العامة: شجرة الحسابات، قيود، مصروفات، تحويلات، ميزان مراجعة، قائمة دخل، ميزانية.
class AccountingScreen extends ConsumerStatefulWidget {
  const AccountingScreen({super.key, this.initial});
  final String? initial;

  @override
  ConsumerState<AccountingScreen> createState() => _AccountingScreenState();
}

class _AccountingScreenState extends ConsumerState<AccountingScreen> {
  late String _section;
  String _from = '';
  String _to = todayYmd();
  String _branch = '';
  bool _busy = false;
  String? _msg;
  AccountingSnapshot? _snap;

  // قيد جديد
  String _entryDate = todayYmd();
  final TextEditingController _desc = TextEditingController();
  final List<_DraftLine> _lines = <_DraftLine>[_DraftLine(), _DraftLine()];
  // حساب جديد
  final TextEditingController _code = TextEditingController();
  final TextEditingController _name = TextEditingController();
  final TextEditingController _nameEn = TextEditingController();
  String _parentId = '';
  String _normal = 'debit';
  // مصروف
  String _expDate = todayYmd();
  String _expAccount = '';
  String _payAccount = '';
  final TextEditingController _expAmount = TextEditingController();
  final TextEditingController _expDesc = TextEditingController();
  final TextEditingController _receipt = TextEditingController();
  // تحويل
  String _trDate = todayYmd();
  String _fromAcc = '';
  String _toAcc = '';
  final TextEditingController _trAmount = TextEditingController();
  final TextEditingController _trDesc = TextEditingController();

  @override
  void initState() {
    super.initState();
    final ctx = ref.read(sessionContextProvider);
    final visible = _kSections.keys.where((String k) => ctx?.canOpen(k) ?? false).toList();
    _section = widget.initial != null && visible.contains(widget.initial)
        ? widget.initial!
        : (visible.isEmpty ? 'acc_accounts' : visible.first);
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    for (final l in _lines) {
      l.dispose();
    }
    for (final c in <TextEditingController>[_desc, _code, _name, _nameEn, _expAmount, _expDesc, _receipt, _trAmount, _trDesc]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _busy = true);
    try {
      final s = await ref.read(financeRepositoryProvider).load(section: _section, from: _from, to: _to, branchId: _branch);
      if (!mounted) return;
      setState(() {
        _snap = s;
        _msg = null;
        final cash = s.accounts.where((Account a) => a.code == '1110').map((Account a) => a.id).firstOrNull;
        final bank = s.accounts.where((Account a) => a.code == '1120').map((Account a) => a.id).firstOrNull;
        if (_payAccount.isEmpty && cash != null) _payAccount = cash;
        if (_fromAcc.isEmpty && cash != null) _fromAcc = cash;
        if (_toAcc.isEmpty && bank != null) _toAcc = bank;
      });
    } on FinanceException catch (e) {
      if (mounted) setState(() => _msg = e.message);
    } catch (_) {
      if (mounted) setState(() => _msg = context.tr('حصلت مشكلة في الاتصال. جرّب تاني.'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _run(Future<String?> Function() action) async {
    setState(() {
      _busy = true;
      _msg = null;
    });
    try {
      final ok = await action();
      if (!mounted) return;
      await _load();
      if (mounted && ok != null) setState(() => _msg = ok);
    } on FinanceException catch (e) {
      if (mounted) setState(() => _msg = context.tr(e.message));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctx = ref.watch(sessionContextProvider);
    if (ctx == null) return const SizedBox.shrink();
    final canPost = ctx.role == Role.cfo || ctx.role == Role.accountant;
    final visible = _kSections.keys.where(ctx.canOpen).toList();
    final snap = _snap;
    final cur = ctx.currency;

    return Scaffold(
      appBar: AppBar(title: Text(context.tr('المحاسبة العامة'))),
      body: visible.isEmpty
          ? Center(child: Text(context.tr('دورك مفيش له شاشات.')))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(padding: const EdgeInsets.all(16), children: <Widget>[
                Wrap(spacing: 8, runSpacing: 8, children: <Widget>[
                  for (final k in visible)
                    ChoiceChip(
                      label: Text(context.tr(_kSections[k]!)),
                      selected: _section == k,
                      onSelected: (_) {
                        setState(() => _section = k);
                        _load();
                      },
                    ),
                ]),
                const SizedBox(height: 14),
                _filters(ctx),
                if (_busy) const Padding(padding: EdgeInsets.only(top: 10), child: LinearProgressIndicator()),
                if (_msg != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Material(
                      color: Theme.of(context).colorScheme.secondaryContainer,
                      borderRadius: BorderRadius.circular(12),
                      child: Padding(padding: const EdgeInsets.all(12), child: Text(_msg!)),
                    ),
                  ),
                const SizedBox(height: 14),
                if (snap != null) ..._body(ctx, snap, canPost, cur),
              ]),
            ),
    );
  }

  Widget _filters(SessionContext ctx) {
    final showFrom = <String>['acc_profit_loss', 'acc_journals', 'acc_expenses', 'acc_transfers'].contains(_section);
    return Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: <Widget>[
      if (showFrom)
        SizedBox(
          width: 190,
          child: DateField(
            label: context.tr('من'),
            value: _from,
            allowEmpty: true,
            onChanged: (String v) {
              setState(() => _from = v);
              _load();
            },
          ),
        ),
      if (_section != 'acc_accounts')
        SizedBox(
          width: 190,
          child: DateField(
            label: context.tr('إلى'),
            value: _to,
            onChanged: (String v) {
              setState(() => _to = v);
              _load();
            },
          ),
        ),
      if (ctx.branches.length > 1)
        SizedBox(
          width: 220,
          child: DropdownButtonFormField<String>(
            value: _branch,
            decoration: InputDecoration(labelText: context.tr('الفرع')),
            items: <DropdownMenuItem<String>>[
              DropdownMenuItem<String>(value: '', child: Text(context.tr('كل الفروع المتاحة'))),
              for (final b in ctx.branches) DropdownMenuItem<String>(value: b.id, child: Text(b.name)),
            ],
            onChanged: (String? v) {
              setState(() => _branch = v ?? '');
              _load();
            },
          ),
        ),
      OutlinedButton.icon(
        onPressed: _busy ? null : _load,
        icon: const Icon(Icons.refresh),
        label: Text(context.tr('تحديث')),
      ),
    ]);
  }

  List<Widget> _body(SessionContext ctx, AccountingSnapshot s, bool canPost, String cur) {
    String m(int v) => fmt(v, cur);
    final leaf = s.accounts.where((Account a) => !a.isGroup && a.isActive && a.allowManualEntry).toList();
    final groups = s.accounts.where((Account a) => a.isGroup && a.isActive).toList();
    final cashParent = s.accounts.where((Account a) => a.code == '1100').map((Account a) => a.id).firstOrNull;
    final pay = leaf
        .where((Account a) =>
            a.accountType == 'asset' &&
            a.normalBalance == 'debit' &&
            (a.code == '1110' || a.code == '1120' || a.parentId == cashParent))
        .toList();
    final expAccs = leaf.where((Account a) => a.accountType == 'expense').toList();
    String nameOf(String? id) => s.accounts.where((Account a) => a.id == id).map((Account a) => a.name).firstOrNull ?? '—';

    switch (_section) {
      case 'acc_accounts':
        return <Widget>[
          SectionCard(
            title: context.tr('شجرة الحسابات'),
            subtitle: context.tr('الشجرة الافتراضية تُنشأ لكل شركة عند فتح المحاسبة، ويمكن إضافة حسابات فرعية تحت المجموعات.'),
            child: DataGrid(
              columns: <String>[context.tr('الكود'), context.tr('اسم الحساب'), context.tr('التصنيف'), context.tr('طبيعته'), context.tr('الحالة')],
              rows: <List<Widget>>[
                for (final a in s.accounts)
                  <Widget>[
                    num2(a.code),
                    Padding(
                      padding: EdgeInsetsDirectional.only(start: _depth(s.accounts, a) * 16.0),
                      child: Text('${a.isGroup ? '▸ ' : ''}${a.name}', style: TextStyle(fontWeight: a.isGroup ? FontWeight.w700 : FontWeight.w400)),
                    ),
                    Text(context.tr(_kTypes[a.accountType] ?? a.accountType)),
                    Text(a.normalBalance == 'debit' ? context.tr('مدين') : context.tr('دائن')),
                    Text(a.isActive ? context.tr('نشط') : context.tr('موقوف')),
                  ],
              ],
            ),
          ),
          if (canPost)
            SectionCard(
              title: context.tr('إضافة حساب فرعي'),
              child: Column(children: <Widget>[
                TextField(controller: _code, textDirection: TextDirection.ltr, decoration: InputDecoration(labelText: context.tr('كود الحساب'))),
                const SizedBox(height: 10),
                TextField(controller: _name, decoration: InputDecoration(labelText: context.tr('اسم الحساب'))),
                const SizedBox(height: 10),
                TextField(controller: _nameEn, decoration: InputDecoration(labelText: context.tr('الاسم بالإنجليزية (اختياري)'))),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  value: _parentId.isEmpty ? null : _parentId,
                  isExpanded: true,
                  decoration: InputDecoration(labelText: context.tr('الحساب الأب')),
                  items: <DropdownMenuItem<String>>[
                    for (final g in groups) DropdownMenuItem<String>(value: g.id, child: Text('${g.code} · ${g.name}')),
                  ],
                  onChanged: (String? v) => setState(() {
                    _parentId = v ?? '';
                    _normal = groups.where((Account g) => g.id == v).map((Account g) => g.normalBalance).firstOrNull ?? 'debit';
                  }),
                ),
                const SizedBox(height: 14),
                FilledButton(
                  onPressed: _busy
                      ? null
                      : () => _run(() async {
                            final parent = groups.where((Account g) => g.id == _parentId).firstOrNull;
                            if (parent == null) throw const FinanceException('أكمل كود واسم الحساب واختار الحساب الأب');
                            await ref.read(financeRepositoryProvider).createAccount(
                                code: _code.text, name: _name.text, nameEn: _nameEn.text, parent: parent, normalBalance: _normal);
                            _code.clear();
                            _name.clear();
                            _nameEn.clear();
                            return context.tr('تم إضافة الحساب');
                          }),
                  child: Text(context.tr('إضافة الحساب')),
                ),
              ]),
            ),
        ];

      case 'acc_journals':
        final totals = journalTotals(_lines.map((_DraftLine l) => l.toLine()).toList());
        return <Widget>[
          if (canPost)
            SectionCard(
              title: context.tr('الأرصدة الافتتاحية'),
              subtitle: context.tr('نفّذ هذا الترحيل مرة واحدة بعد إدخال أرصدة العملاء والموردين الافتتاحية. أي تعديل لاحق يُسجل بقيد تسوية.'),
              child: OutlinedButton(
                onPressed: _busy
                    ? null
                    : () => _run(() async {
                          final dup = await ref.read(financeRepositoryProvider).postOpeningBalances();
                          return dup ? context.tr('القيد مسجل بالفعل') : context.tr('تم ترحيل الأرصدة الافتتاحية');
                        }),
                child: Text(context.tr('ترحيل الأرصدة الافتتاحية')),
              ),
            ),
          if (canPost)
            SectionCard(
              title: context.tr('قيد يومية جديد'),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
                DateField(label: context.tr('التاريخ'), value: _entryDate, onChanged: (String v) => setState(() => _entryDate = v)),
                const SizedBox(height: 10),
                TextField(controller: _desc, decoration: InputDecoration(labelText: context.tr('شرح القيد'))),
                const SizedBox(height: 10),
                for (var i = 0; i < _lines.length; i++) _lineEditor(i, leaf),
                const SizedBox(height: 8),
                Wrap(spacing: 12, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: <Widget>[
                  OutlinedButton.icon(
                    onPressed: _lines.length >= 100 ? null : () => setState(() => _lines.add(_DraftLine())),
                    icon: const Icon(Icons.add),
                    label: Text(context.tr('إضافة سطر')),
                  ),
                  Text('${context.tr('المدين')}: ${m(totals.debit)}', style: const TextStyle(fontWeight: FontWeight.w700)),
                  Text('${context.tr('الدائن')}: ${m(totals.credit)}', style: const TextStyle(fontWeight: FontWeight.w700)),
                  Text(
                    totals.difference == 0 ? context.tr('متوازن') : '${context.tr('الفرق')}: ${m(totals.difference.abs())}',
                    style: TextStyle(color: totals.difference == 0 ? Colors.green.shade700 : Colors.red.shade700, fontWeight: FontWeight.w700),
                  ),
                ]),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: _busy
                      ? null
                      : () => _run(() async {
                            final dup = await ref.read(financeRepositoryProvider).postJournal(
                                  entryDate: _entryDate,
                                  description: _desc.text,
                                  lines: _lines.map((_DraftLine l) => l.toLine()).toList(),
                                  branchId: _branch,
                                );
                            if (!dup) {
                              _desc.clear();
                              for (final l in _lines) {
                                l.dispose();
                              }
                              _lines
                                ..clear()
                                ..addAll(<_DraftLine>[_DraftLine(), _DraftLine()]);
                            }
                            return dup ? context.tr('القيد مسجل بالفعل') : context.tr('تم ترحيل القيد بنجاح');
                          }),
                  child: Text(context.tr('ترحيل القيد')),
                ),
              ]),
            ),
          SectionCard(
            title: context.tr('آخر القيود المرحلة'),
            child: DataGrid(
              columns: <String>[context.tr('رقم القيد'), context.tr('التاريخ'), context.tr('البيان'), context.tr('مدين'), context.tr('دائن'), context.tr('الحالة')],
              rows: <List<Widget>>[
                for (final j in s.journals)
                  <Widget>[
                    num2('${j['entry_no'] ?? ''}'),
                    num2('${j['entry_date'] ?? ''}'),
                    ConstrainedBox(constraints: const BoxConstraints(maxWidth: 260), child: Text('${j['description'] ?? ''}', overflow: TextOverflow.ellipsis)),
                    num2(m((j['total_debit'] as num? ?? 0).toInt())),
                    num2(m((j['total_credit'] as num? ?? 0).toInt())),
                    Text('${j['status'] ?? ''}'),
                  ],
              ],
            ),
          ),
        ];

      case 'acc_expenses':
        return <Widget>[
          if (canPost)
            SectionCard(
              title: context.tr('سند مصروف جديد'),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
                DateField(label: context.tr('التاريخ'), value: _expDate, onChanged: (String v) => setState(() => _expDate = v)),
                const SizedBox(height: 10),
                _accountDropdown(context.tr('حساب المصروف'), _expAccount, expAccs, (String v) => setState(() => _expAccount = v)),
                const SizedBox(height: 10),
                _accountDropdown(context.tr('حساب السداد'), _payAccount, pay, (String v) => setState(() => _payAccount = v)),
                const SizedBox(height: 10),
                TextField(controller: _expAmount, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: context.tr('المبلغ'))),
                const SizedBox(height: 10),
                TextField(controller: _expDesc, decoration: InputDecoration(labelText: context.tr('البيان'))),
                const SizedBox(height: 10),
                TextField(controller: _receipt, textDirection: TextDirection.ltr, decoration: InputDecoration(labelText: context.tr('رابط الإيصال (اختياري)'))),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: _busy
                      ? null
                      : () => _run(() async {
                            final no = await ref.read(financeRepositoryProvider).recordExpense(
                                  date: _expDate,
                                  expenseAccountId: _expAccount,
                                  paymentAccountId: _payAccount,
                                  amount: parseMoneyInput(_expAmount.text),
                                  description: _expDesc.text,
                                  receiptUrl: _receipt.text,
                                  branchId: _branch,
                                );
                            _expAmount.clear();
                            _expDesc.clear();
                            _receipt.clear();
                            return '${context.tr('تم تسجيل المصروف')} $no';
                          }),
                  child: Text(context.tr('تسجيل المصروف')),
                ),
              ]),
            ),
          SectionCard(
            title: context.tr('سندات المصروفات'),
            child: DataGrid(
              columns: <String>[context.tr('الرقم'), context.tr('التاريخ'), context.tr('البيان'), context.tr('حساب المصروف'), context.tr('السداد'), context.tr('المبلغ')],
              rows: <List<Widget>>[
                for (final e in s.expenses)
                  <Widget>[
                    num2('${e['expense_no'] ?? ''}'),
                    num2('${e['expense_date'] ?? ''}'),
                    ConstrainedBox(constraints: const BoxConstraints(maxWidth: 220), child: Text('${e['description'] ?? ''}', overflow: TextOverflow.ellipsis)),
                    Text(nameOf(e['expense_account_id'] as String?)),
                    Text(nameOf(e['payment_account_id'] as String?)),
                    num2(m((e['amount'] as num? ?? 0).toInt())),
                  ],
              ],
              footer: <Widget>[
                Text(context.tr('الإجمالي')),
                const SizedBox.shrink(),
                const SizedBox.shrink(),
                const SizedBox.shrink(),
                const SizedBox.shrink(),
                num2(m(s.expenses.fold<int>(0, (int a, Map<String, dynamic> e) => a + (e['amount'] as num? ?? 0).toInt()))),
              ],
            ),
          ),
        ];

      case 'acc_transfers':
        return <Widget>[
          if (canPost)
            SectionCard(
              title: context.tr('تحويل بين الخزينة والبنوك'),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[
                DateField(label: context.tr('التاريخ'), value: _trDate, onChanged: (String v) => setState(() => _trDate = v)),
                const SizedBox(height: 10),
                _accountDropdown(context.tr('من حساب'), _fromAcc, pay, (String v) => setState(() => _fromAcc = v)),
                const SizedBox(height: 10),
                _accountDropdown(context.tr('إلى حساب'), _toAcc, pay, (String v) => setState(() => _toAcc = v)),
                const SizedBox(height: 10),
                TextField(controller: _trAmount, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: context.tr('المبلغ'))),
                const SizedBox(height: 10),
                TextField(controller: _trDesc, decoration: InputDecoration(labelText: context.tr('البيان'))),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: _busy
                      ? null
                      : () => _run(() async {
                            final no = await ref.read(financeRepositoryProvider).recordTransfer(
                                  date: _trDate,
                                  fromAccountId: _fromAcc,
                                  toAccountId: _toAcc,
                                  amount: parseMoneyInput(_trAmount.text),
                                  description: _trDesc.text,
                                  branchId: _branch,
                                );
                            _trAmount.clear();
                            _trDesc.clear();
                            return '${context.tr('تم تسجيل التحويل')} $no';
                          }),
                  child: Text(context.tr('تسجيل التحويل')),
                ),
              ]),
            ),
          SectionCard(
            title: context.tr('التحويلات'),
            child: DataGrid(
              columns: <String>[context.tr('الرقم'), context.tr('التاريخ'), context.tr('من'), context.tr('إلى'), context.tr('البيان'), context.tr('المبلغ')],
              rows: <List<Widget>>[
                for (final t in s.transfers)
                  <Widget>[
                    num2('${t['transfer_no'] ?? ''}'),
                    num2('${t['transfer_date'] ?? ''}'),
                    Text(nameOf(t['from_account_id'] as String?)),
                    Text(nameOf(t['to_account_id'] as String?)),
                    ConstrainedBox(constraints: const BoxConstraints(maxWidth: 200), child: Text('${t['description'] ?? ''}', overflow: TextOverflow.ellipsis)),
                    num2(m((t['amount'] as num? ?? 0).toInt())),
                  ],
              ],
            ),
          ),
        ];

      case 'acc_trial_balance':
        final b = s.balances;
        int sum(int Function(TrialBalanceRow) f) => b.fold<int>(0, (int a, TrialBalanceRow r) => a + f(r));
        return <Widget>[
          SectionCard(
            title: context.tr('ميزان المراجعة'),
            subtitle: context.tr('الأرصدة المعروضة ناتجة عن القيود المرحلة فقط.'),
            child: DataGrid(
              columns: <String>[context.tr('الكود'), context.tr('الحساب'), context.tr('مدين'), context.tr('دائن'), context.tr('رصيد مدين'), context.tr('رصيد دائن')],
              rows: <List<Widget>>[
                for (final r in b) <Widget>[num2(r.code), Text(r.name), num2(m(r.debit)), num2(m(r.credit)), num2(m(r.debitBalance)), num2(m(r.creditBalance))],
              ],
              footer: <Widget>[
                const SizedBox.shrink(),
                Text(context.tr('الإجمالي')),
                num2(m(sum((TrialBalanceRow r) => r.debit))),
                num2(m(sum((TrialBalanceRow r) => r.credit))),
                num2(m(sum((TrialBalanceRow r) => r.debitBalance))),
                num2(m(sum((TrialBalanceRow r) => r.creditBalance))),
              ],
            ),
          ),
        ];

      case 'acc_profit_loss':
        final f = financialStatements(s.balances);
        return <Widget>[
          SectionCard(
            title: context.tr('قائمة الدخل'),
            subtitle: '${context.tr('الفترة')}: ${_from.isEmpty ? context.tr('من البداية') : _from} — $_to',
            child: Column(children: <Widget>[
              _kv(context.tr('الإيرادات'), m(f.revenue)),
              _kv(context.tr('المصروفات'), m(f.expense)),
              const Divider(),
              _kv(context.tr('صافي الربح / الخسارة'), m(f.netIncome), bold: true, color: f.netIncome >= 0 ? Colors.green.shade700 : Colors.red.shade700),
            ]),
          ),
          if (s.dailyCosts.isNotEmpty)
            SectionCard(
              title: context.tr('تقرير التكلفة اليومي'),
              child: DataGrid(
                columns: s.dailyCosts.first.keys.toList(),
                rows: <List<Widget>>[
                  for (final r in s.dailyCosts) <Widget>[for (final v in r.values) Text('${v ?? ''}')],
                ],
              ),
            ),
        ];

      case 'acc_balance_sheet':
        final f = financialStatements(s.balances);
        return <Widget>[
          SectionCard(
            title: context.tr('الميزانية العمومية'),
            subtitle: '${context.tr('كما في')} $_to — ${context.tr('مع نتيجة الأعمال المتراكمة حتى التاريخ المحدد.')}',
            child: Column(children: <Widget>[
              _kv(context.tr('الأصول'), m(f.assets), bold: true),
              const Divider(),
              _kv(context.tr('الالتزامات'), m(f.liabilities)),
              _kv(context.tr('حقوق الملكية'), m(f.equity)),
              _kv(context.tr('نتيجة الأعمال المتراكمة'), m(f.netIncome)),
              _kv(context.tr('إجمالي الالتزامات وحقوق الملكية'), m(f.liabilities + f.equity + f.netIncome), bold: true),
              const SizedBox(height: 8),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: Text(
                  f.isBalanced ? context.tr('الميزانية متوازنة') : '${context.tr('الفرق')}: ${m(f.balanceCheck.abs())}',
                  style: TextStyle(color: f.isBalanced ? Colors.green.shade700 : Colors.red.shade700, fontWeight: FontWeight.w700),
                ),
              ),
            ]),
          ),
        ];
    }
    return const <Widget>[];
  }

  Widget _kv(String k, String v, {bool bold = false, Color? color}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(children: <Widget>[
          Expanded(child: Text(k, style: TextStyle(fontWeight: bold ? FontWeight.w700 : FontWeight.w400))),
          Text(v, textDirection: TextDirection.ltr, style: TextStyle(fontWeight: bold ? FontWeight.w700 : FontWeight.w500, color: color)),
        ]),
      );

  Widget _accountDropdown(String label, String value, List<Account> items, ValueChanged<String> onChanged) =>
      DropdownButtonFormField<String>(
        value: items.any((Account a) => a.id == value) ? value : null,
        isExpanded: true,
        decoration: InputDecoration(labelText: label),
        items: <DropdownMenuItem<String>>[
          for (final a in items) DropdownMenuItem<String>(value: a.id, child: Text('${a.code} · ${a.name}', overflow: TextOverflow.ellipsis)),
        ],
        onChanged: (String? v) => onChanged(v ?? ''),
      );

  Widget _lineEditor(int i, List<Account> leaf) {
    final l = _lines[i];
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: <Widget>[
        SizedBox(
          width: 260,
          child: DropdownButtonFormField<String>(
            value: leaf.any((Account a) => a.id == l.accountId) ? l.accountId : null,
            isExpanded: true,
            decoration: InputDecoration(labelText: context.tr('اختار الحساب')),
            items: <DropdownMenuItem<String>>[
              for (final a in leaf) DropdownMenuItem<String>(value: a.id, child: Text('${a.code} · ${a.name}', overflow: TextOverflow.ellipsis)),
            ],
            onChanged: (String? v) => setState(() => l.accountId = v ?? ''),
          ),
        ),
        SizedBox(
          width: 120,
          child: TextField(
            controller: l.debit,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(labelText: context.tr('مدين')),
            onChanged: (String v) => setState(() {
              if (v.isNotEmpty) l.credit.clear();
            }),
          ),
        ),
        SizedBox(
          width: 120,
          child: TextField(
            controller: l.credit,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(labelText: context.tr('دائن')),
            onChanged: (String v) => setState(() {
              if (v.isNotEmpty) l.debit.clear();
            }),
          ),
        ),
        SizedBox(width: 180, child: TextField(controller: l.note, decoration: InputDecoration(labelText: context.tr('بيان السطر')))),
        IconButton(
          tooltip: context.tr('حذف'),
          onPressed: _lines.length <= 2
              ? null
              : () => setState(() {
                    _lines.removeAt(i).dispose();
                  }),
          icon: const Icon(Icons.delete_outline),
        ),
      ]),
    );
  }

  int _depth(List<Account> all, Account a) {
    var d = 0;
    var parent = a.parentId;
    final seen = <String>{};
    while (parent != null && seen.add(parent)) {
      final p = all.where((Account x) => x.id == parent).firstOrNull;
      if (p == null) break;
      d++;
      parent = p.parentId;
    }
    return d;
  }
}
