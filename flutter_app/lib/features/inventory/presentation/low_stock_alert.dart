// تنبيه النواقص: مرة واحدة في اليوم (مطابق لـ LowStockAlert.tsx). بيتجاهل الأوفلاين.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:sahla/core/localization/app_localizations.dart';
import 'package:sahla/features/inventory/data/inventory_repository.dart';

class LowStockGate extends ConsumerStatefulWidget {
  const LowStockGate({super.key, required this.tenantId, required this.prefs});
  final String tenantId;
  final dynamic prefs; // SharedPreferences
  @override
  ConsumerState<LowStockGate> createState() => _LowStockGateState();
}

class _LowStockGateState extends ConsumerState<LowStockGate> {
  String get _key => 'nv_lowstock_day_${widget.tenantId}';
  String get _today => DateTime.now().toIso8601String().substring(0, 10);

  @override
  void initState() {
    super.initState();
    unawaited(_check());
  }

  Future<void> _check() async {
    try {
      if (widget.prefs.getString(_key) == _today) return;
      final List<LowRow> rows = await ref.read(inventoryRepositoryProvider).lowStock(null);
      if (rows.isEmpty || !mounted) return;
      await showDialog<void>(
        context: context,
        builder: (BuildContext dc) => AlertDialog(
          title: Text('⚠ ${dc.tr('تنبيه النواقص')} (${rows.length})'),
          content: SizedBox(
            width: 420,
            child: ListView(shrinkWrap: true, children: <Widget>[
              Text(dc.tr('الأصناف دي وصلت لحد التنبيه أو أقل. التنبيه ده بيظهر مرة واحدة في اليوم.')),
              for (final LowRow r in rows.take(30)) ListTile(dense: true, title: Text(r.name), trailing: Text('${r.qty}', style: TextStyle(color: r.qty <= 0 ? Colors.red : Colors.amber.shade800, fontWeight: FontWeight.w700))),
              if (rows.length > 30) Text('+${rows.length - 30}'),
            ]),
          ),
          actions: <Widget>[
            TextButton(onPressed: () => Navigator.pop(dc), child: Text(dc.tr('تمام، فهمت'))),
            FilledButton(
              onPressed: () {
                Navigator.pop(dc);
                context.push('/purchasing');
              },
              child: Text(dc.tr('افتح المشتريات')),
            ),
          ],
        ),
      );
      await widget.prefs.setString(_key, _today);
    } catch (_) {
      // أوفلاين أو من غير صلاحية: مفيش تنبيه.
    }
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
