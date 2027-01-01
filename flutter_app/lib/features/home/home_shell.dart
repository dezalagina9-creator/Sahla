import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:sahla/core/localization/app_localizations.dart';
import 'package:sahla/core/logic/permissions.dart';
import 'package:sahla/core/logic/subscription.dart';
import 'package:sahla/core/storage/local_store.dart';
import 'package:sahla/features/auth/domain/session_access.dart';
import 'package:sahla/features/auth/presentation/auth_controller.dart';
import 'package:sahla/features/inventory/presentation/low_stock_alert.dart';

/// وجهة ما بعد الدخول في المرحلة 1: بيأكد الجلسة والشركة والفرع والصلاحيات والاشتراك.
/// شاشات النشاط الفعلية بتتوصل هنا في المراحل 2–8 عن طريق app_router.dart.
class HomeShell extends ConsumerWidget {
  const HomeShell({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(authControllerProvider);
    if (s is! SessionSignedIn) return const SizedBox.shrink();
    final c = s.ctx;
    final banner = c.sub == null ? SubBanner.none : subBanner(c.sub!.state, c.sub!.daysLeft);

    Widget row(String k, String v) => ListTile(dense: true, title: Text(context.tr(k)), trailing: Text(v));

    return Scaffold(
      appBar: AppBar(
        title: Text(context.tr('سهلة')),
        actions: <Widget>[
          ref.watch(pendingSyncCountProvider).maybeWhen(
                data: (int n) => n == 0
                    ? const SizedBox.shrink()
                    : Padding(
                        padding: const EdgeInsetsDirectional.only(end: 4),
                        child: Chip(avatar: const Icon(Icons.sync, size: 16), label: Text('$n')),
                      ),
                orElse: () => const SizedBox.shrink(),
              ),
          IconButton(
            tooltip: context.tr('خروج'),
            onPressed: () => ref.read(authControllerProvider.notifier).signOut(),
            icon: const Icon(Icons.logout),
          ),
        ],
      ),
      body: ListView(padding: const EdgeInsets.all(16), children: <Widget>[
        if (c.canOpen('pur_orders') && !c.offline) LowStockGate(tenantId: c.profile.tenantId, prefs: ref.read(sharedPrefsProvider)),
        Wrap(spacing: 12, runSpacing: 12, children: <Widget>[
          if (c.canOpen('pos') && can(c.role, Perm.sell))
            _Tile(icon: Icons.point_of_sale, label: context.tr('الكاشير'), onTap: () => context.push('/pos')),
          if (c.canOpen('invoices'))
            _Tile(icon: Icons.receipt_long_outlined, label: context.tr('سجل الفواتير'), onTap: () => context.push('/invoices')),
          if (c.canOpen('stock'))
            _Tile(icon: Icons.inventory_2_outlined, label: context.tr('أرصدة المخزون'), onTap: () => context.push('/stock')),
          if (c.canOpen('warehouses'))
            _Tile(icon: Icons.warehouse_outlined, label: context.tr('المخازن'), onTap: () => context.push('/warehouses')),
          if (c.canOpen('stocktake'))
            _Tile(icon: Icons.fact_check_outlined, label: context.tr('الجرد'), onTap: () => context.push('/stocktake')),
          if (c.canOpen('pur_orders'))
            _Tile(icon: Icons.shopping_cart_checkout, label: context.tr('المشتريات والنواقص'), onTap: () => context.push('/purchasing')),
          if (c.canOpen('products'))
            _Tile(icon: Icons.category_outlined, label: context.tr('الأصناف'), onTap: () => context.push('/products')),
          if (c.canOpen('parties'))
            _Tile(icon: Icons.groups_outlined, label: context.tr('العملاء والموردين'), onTap: () => context.push('/parties')),
          if (c.canOpen('barcode_print'))
            _Tile(icon: Icons.qr_code_2, label: context.tr('طباعة الباركود'), onTap: () => context.push('/barcode-print')),
          if (c.canOpen('hardware'))
            _Tile(icon: Icons.print_outlined, label: context.tr('الأجهزة والطابعات'), onTap: () => context.push('/hardware')),
          if (c.allowed.any((String k) => k.startsWith('acc_')))
            _Tile(icon: Icons.account_balance_outlined, label: context.tr('المحاسبة العامة'), onTap: () => context.push('/accounting')),
          if (c.canOpen('debts'))
            _Tile(icon: Icons.handshake_outlined, label: context.tr('الديون (الآجل)'), onTap: () => context.push('/debts')),
          if (c.allowed.any((String k) => k.startsWith('rep_')))
            _Tile(icon: Icons.bar_chart_outlined, label: context.tr('التقارير'), onTap: () => context.push('/reports')),
        ]),
        const SizedBox(height: 16),
        if (c.offline) const Card(child: ListTile(leading: Icon(Icons.cloud_off), title: Text('Offline'))),
        if (banner != SubBanner.none)
          Card(
            color: Theme.of(context).colorScheme.errorContainer,
            child: ListTile(
              leading: const Icon(Icons.info_outline),
              title: Text('${banner.name}  •  ${c.sub?.daysLeft ?? '-'}'),
            ),
          ),
        Card(
          child: Column(children: <Widget>[
            row('البريد الإلكتروني', c.email),
            row('الدور', c.role.wire),
            row('الشركة', c.tenantCode ?? '—'),
            row('الفروع', c.branches.map((b) => b.name).join('، ')),
            row('العملة', c.currency),
            row('الاشتراك', c.sub?.state.name ?? '—'),
            row('صلاحية البيع', can(c.role, Perm.sell) ? '✓' : '✗'),
            row('صلاحية التقارير', can(c.role, Perm.reportsBranch) ? '✓' : '✗'),
          ]),
        ),
      ]),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: 150,
        height: 110,
        child: Card(
          elevation: 0,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: BorderSide(color: Theme.of(context).dividerColor)),
          child: InkWell(
            onTap: onTap,
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: <Widget>[
              Icon(icon, size: 30, color: Theme.of(context).colorScheme.primary),
              const SizedBox(height: 8),
              Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: Text(label, textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w600))),
            ]),
          ),
        ),
      );
}
