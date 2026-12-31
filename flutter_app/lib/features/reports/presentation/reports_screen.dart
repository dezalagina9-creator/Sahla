import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:sahla/core/localization/app_localizations.dart';
import 'package:sahla/core/logic/money.dart';
import 'package:sahla/core/logic/permissions.dart';
import 'package:sahla/core/widgets/common.dart';
import 'package:sahla/features/accounting/data/finance_repository.dart';
import 'package:sahla/features/auth/domain/session_access.dart';
import 'package:sahla/features/auth/presentation/auth_controller.dart';
import 'package:sahla/features/reports/data/reports_repository.dart';

const Map<ReportKind, String> _kTitles = <ReportKind, String>{
  ReportKind.sales: 'المبيعات',
  ReportKind.returns: 'المرتجعات',
  ReportKind.damage: 'الهالك',
  ReportKind.destroy: 'الإعدام',
  ReportKind.stock: 'المخزون',
  ReportKind.shifts: 'الورديات',
};

/// أعمدة الفلوس (قروش) المعروفة في التقارير — نفس الأعمدة اللي الويب بيعرضها بـ money().
const Set<String> _kMoneyCols = <String>{
  'counted_cash', 'expected_cash', 'discount', 'returns', 'returns_total', 'sales', 'tax', 'variance', 'revenue', 'total', 'amount',
};
bool _isMoney(String key) => _kMoneyCols.contains(key);

class ReportsScreen extends ConsumerStatefulWidget {
  const ReportsScreen({super.key});

  @override
  ConsumerState<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends ConsumerState<ReportsScreen> {
  ReportKind _kind = ReportKind.sales;
  String _from = ymd(DateTime.now().subtract(const Duration(days: 6)));
  String _to = todayYmd();
  List<Map<String, dynamic>> _rows = <Map<String, dynamic>>[];
  bool _busy = false;
  String? _err;

  @override
  void initState() {
    super.initState();
    final ctx = ref.read(sessionContextProvider);
    final first = ReportKind.values.where((ReportKind k) => ctx?.canOpen(k.screen) ?? false).firstOrNull;
    if (first != null) _kind = first;
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _err = null;
    });
    try {
      final r = await ref.read(reportsRepositoryProvider).run(_kind, from: _from, to: _to);
      if (mounted) setState(() => _rows = r);
    } on FinanceException catch (e) {
      if (mounted) setState(() => _err = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctx = ref.watch(sessionContextProvider);
    if (ctx == null) return const SizedBox.shrink();
    final kinds = ReportKind.values.where((ReportKind k) => ctx.canOpen(k.screen)).toList();
    final isAll = can(ctx.role, Perm.reportsAll) && ctx.hasBranches;
    final cols = _rows.isEmpty ? <String>[] : _rows.first.keys.toList();
    num colSum(String k) => _rows.fold<num>(0, (num a, Map<String, dynamic> r) => a + (r[k] is num ? r[k] as num : 0));

    return Scaffold(
      appBar: AppBar(
        title: Text(isAll ? context.tr('لوحة المدير المالي العام — كل الفروع') : context.tr('تقارير الفرع')),
        actions: <Widget>[
          IconButton(
            tooltip: context.tr('نسخ CSV'),
            onPressed: _rows.isEmpty
                ? null
                : () async {
                    await Clipboard.setData(ClipboardData(text: rowsToCsv(_rows)));
                    if (context.mounted) toast(context, context.tr('تم نسخ التقرير'));
                  },
            icon: const Icon(Icons.copy_all_outlined),
          ),
        ],
      ),
      body: kinds.isEmpty
          ? Center(child: Text(context.tr('دورك مفيش له شاشات.')))
          : ListView(padding: const EdgeInsets.all(16), children: <Widget>[
              Wrap(spacing: 8, runSpacing: 8, children: <Widget>[
                for (final k in kinds)
                  ChoiceChip(
                    label: Text(context.tr(_kTitles[k]!)),
                    selected: _kind == k,
                    onSelected: (_) {
                      setState(() => _kind = k);
                      _load();
                    },
                  ),
              ]),
              const SizedBox(height: 14),
              if (_kind.ranged)
                Wrap(spacing: 10, runSpacing: 10, children: <Widget>[
                  SizedBox(width: 190, child: DateField(label: context.tr('من'), value: _from, onChanged: (String v) { setState(() => _from = v); _load(); })),
                  SizedBox(width: 190, child: DateField(label: context.tr('إلى'), value: _to, onChanged: (String v) { setState(() => _to = v); _load(); })),
                ]),
              if (_busy) const Padding(padding: EdgeInsets.only(top: 12), child: LinearProgressIndicator()),
              if (_err != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_err!, style: const TextStyle(color: Colors.red))),
              const SizedBox(height: 14),
              SectionCard(
                title: context.tr(_kTitles[_kind]!),
                subtitle: '${_rows.length} ${context.tr('صف')}',
                child: DataGrid(
                  columns: cols,
                  rows: <List<Widget>>[
                    for (final r in _rows)
                      <Widget>[
                        for (final k in cols)
                          num2(r[k] is num && _isMoney(k) ? fmt((r[k] as num).round(), ctx.currency) : '${r[k] ?? ''}'),
                      ],
                  ],
                  footer: _rows.length > 1
                      ? <Widget>[
                          for (var i = 0; i < cols.length; i++)
                            i == 0
                                ? Text(context.tr('الإجمالي'))
                                : (_rows.first[cols[i]] is num && !cols[i].toLowerCase().endsWith('id')
                                    ? num2(_isMoney(cols[i]) ? fmt(colSum(cols[i]).round(), ctx.currency) : '${colSum(cols[i])}')
                                    : const SizedBox.shrink()),
                        ]
                      : null,
                ),
              ),
            ]),
    );
  }
}
