import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:sahla/core/localization/app_localizations.dart';
import 'package:sahla/core/logic/permissions.dart';
import 'package:sahla/core/logic/subscription.dart';
import 'package:sahla/features/auth/presentation/auth_controller.dart';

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
          IconButton(
            tooltip: context.tr('خروج'),
            onPressed: () => ref.read(authControllerProvider.notifier).signOut(),
            icon: const Icon(Icons.logout),
          ),
        ],
      ),
      body: ListView(padding: const EdgeInsets.all(16), children: <Widget>[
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
