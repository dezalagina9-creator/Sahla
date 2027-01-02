import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:sahla/core/logic/permissions.dart';
import 'package:sahla/features/admin/presentation/account_screen.dart';
import 'package:sahla/features/admin/presentation/owner_settings_screen.dart';
import 'package:sahla/features/admin/presentation/platform_admin_screen.dart';
import 'package:sahla/features/messaging/presentation/customer_messages_screen.dart';
import 'package:sahla/features/surveillance/presentation/surveillance_screen.dart';
import 'package:sahla/core/localization/app_localizations.dart';
import 'package:sahla/features/accounting/presentation/accounting_screen.dart';
import 'package:sahla/features/accounting/presentation/debts_screen.dart';
import 'package:sahla/features/activities/presentation/driver_screen.dart';
import 'package:sahla/features/activities/presentation/maintenance_screen.dart';
import 'package:sahla/features/activities/presentation/manufacturing_screen.dart';
import 'package:sahla/features/activities/presentation/projects_screen.dart';
import 'package:sahla/features/hr/presentation/excel_import_screen.dart';
import 'package:sahla/features/hr/presentation/hr_extras_screen.dart';
import 'package:sahla/features/hr/presentation/hr_screens.dart';
import 'package:sahla/features/store/presentation/customer_store_screen.dart';
import 'package:sahla/features/store/presentation/store_admin_screens.dart';
import 'package:sahla/features/store/presentation/store_orders_screen.dart';
import 'package:sahla/features/activities/presentation/restaurant_delivery_screen.dart';
import 'package:sahla/features/activities/presentation/restaurant_menu_screen.dart';
import 'package:sahla/features/activities/presentation/restaurant_orders_screen.dart';
import 'package:sahla/features/activities/presentation/restaurant_tables_screen.dart';
import 'package:sahla/features/activities/presentation/services_screens.dart';
import 'package:sahla/features/auth/domain/session_access.dart';
import 'package:sahla/features/auth/presentation/auth_controller.dart';
import 'package:sahla/features/auth/presentation/splash_login_screen.dart';
import 'package:sahla/features/home/home_shell.dart';
import 'package:sahla/features/reports/presentation/reports_screen.dart';
import 'package:sahla/features/inventory/presentation/parties_screen.dart';
import 'package:sahla/features/inventory/presentation/products_screen.dart';
import 'package:sahla/features/inventory/presentation/purchasing_screen.dart';
import 'package:sahla/features/inventory/presentation/stock_screen.dart';
import 'package:sahla/features/inventory/presentation/stocktake_screen.dart';
import 'package:sahla/features/inventory/presentation/warehouses_screen.dart';
import 'package:sahla/features/pos/presentation/barcode_print_screen.dart';
import 'package:sahla/features/pos/presentation/hardware_screen.dart';
import 'package:sahla/features/pos/presentation/invoices_screen.dart';
import 'package:sahla/features/pos/presentation/pos_screen.dart';

/// بيخلّي GoRouter يعيد التقييم لما حالة الجلسة تتغيّر.
class _AuthRefresh extends ChangeNotifier {
  _AuthRefresh(Ref ref) {
    ref.listen<SessionState>(authControllerProvider, (SessionState? _, SessionState __) => notifyListeners());
  }
}

CustomTransitionPage<void> _fadeSlideUp(GoRouterState s, Widget child) => CustomTransitionPage<void>(
      key: s.pageKey,
      child: child,
      transitionDuration: const Duration(milliseconds: 500),
      transitionsBuilder: (BuildContext c, Animation<double> a, Animation<double> _, Widget w) {
        final curved = CurvedAnimation(parent: a, curve: Curves.easeOutCubic);
        return FadeTransition(
          opacity: curved,
          child: SlideTransition(
            position: Tween<Offset>(begin: const Offset(0, .06), end: Offset.zero).animate(curved),
            child: w,
          ),
        );
      },
    );

/// الراوتر مع حراس التوجيه: الجلسة ← الصلاحيات. (حراس النشاط/الشاشات بتتوسع في المراحل التالية.)
/// المسار ← الشاشات اللي أي واحدة منها تكفي لفتحه.
const Map<String, List<String>> _screenGuards = <String, List<String>>{
  '/accounting': <String>['acc_accounts', 'acc_journals', 'acc_expenses', 'acc_transfers', 'acc_trial_balance', 'acc_profit_loss', 'acc_balance_sheet'],
  '/debts': <String>['debts'],
  '/pos': <String>['pos'],
  '/invoices': <String>['invoices'],
  '/barcode-print': <String>['barcode_print'],
  '/hardware': <String>['hardware'],
  '/rs-orders': <String>['rs_orders'],
  '/rs-menu': <String>['rs_menu'],
  '/rs-tables': <String>['rs_tables'],
  '/rs-delivery': <String>['rs_delivery'],
  '/driver': <String>['rs_driver'],
  '/manufacturing': <String>['manufacturing', 'manufacturing_bom'],
  '/maintenance': <String>['maintenance_assets', 'maintenance_orders'],
  '/svc-bookings': <String>['svc_bookings'],
  '/svc-clients': <String>['svc_clients'],
  '/svc-services': <String>['svc_services'],
  '/projects': <String>['ct_projects'],
  '/store-orders': <String>['store_orders'],
  '/store-driver': <String>['store_driver'],
  '/store-dashboard': <String>['store_dashboard'],
  '/shipping': <String>['shipping_companies'],
  '/pay-settings': <String>['pay_settings'],
  '/employees': <String>['hr_employees'],
  '/att-devices': <String>['hr_devices'],
  '/attendance': <String>['hr_attendance'],
  '/payroll': <String>['hr_payroll'],
  '/hr-benefits': <String>['hr_benefits'],
  '/hr-leaves': <String>['hr_leaves'],
  '/import-employees': <String>['hr_employees'],
  '/import-products': <String>['products'],
  '/import-customers': <String>['parties'],
  '/import-suppliers': <String>['parties'],
  '/import-balances': <String>['parties'],
  '/owner-settings': <String>['owner_settings'],
  '/messages': <String>['customer_messages'],
  '/surveillance': <String>['surveillance'],
  '/warehouses': <String>['warehouses'],
  '/stock': <String>['stock'],
  '/stocktake': <String>['stocktake'],
  '/purchasing': <String>['pur_orders'],
  '/products': <String>['products'],
  '/parties': <String>['parties'],
  '/reports': <String>['rep_sales', 'rep_returns', 'rep_damage', 'rep_stock', 'rep_shifts'],
};

final Provider<GoRouter> routerProvider = Provider<GoRouter>((Ref ref) {
  final refresh = _AuthRefresh(ref);
  ref.onDispose(refresh.dispose);

  return GoRouter(
    initialLocation: '/',
    refreshListenable: refresh,
    redirect: (BuildContext context, GoRouterState state) {
      final s = ref.read(authControllerProvider);
      final loc = state.matchedLocation;
      if (s is SessionBooting) return loc == '/boot' ? null : '/boot';
      final signedIn = s is SessionSignedIn;
      if (!signedIn) return (loc == '/' || loc == '/discover') ? null : '/';
      // مسجّل دخول: ما يفضلش على شاشة الدخول/التحميل
      if (loc == '/' || loc == '/boot') return '/home';
      // حارس الشاشات: لازم الصلاحية + المديول مفعّل
      if (s is SessionSignedIn) {
        final need = _screenGuards[loc];
        if (need != null && !need.any(s.ctx.canOpen)) return '/home';
        if (loc == '/platform' && s.ctx.profile.role != Role.superAdmin) return '/home';
      }
      return null;
    },
    routes: <RouteBase>[
      GoRoute(path: '/boot', builder: (BuildContext c, GoRouterState s) => const _BootScreen()),
      GoRoute(path: '/', builder: (BuildContext c, GoRouterState s) => const SplashLoginScreen()),
      GoRoute(
        path: '/home',
        pageBuilder: (BuildContext c, GoRouterState s) => _fadeSlideUp(s, const HomeShell()),
      ),
      GoRoute(path: '/accounting', builder: (BuildContext c, GoRouterState s) => AccountingScreen(initial: s.uri.queryParameters['s'])),
      GoRoute(path: '/debts', builder: (BuildContext c, GoRouterState s) => const DebtsScreen()),
      GoRoute(path: '/reports', builder: (BuildContext c, GoRouterState s) => const ReportsScreen()),
      GoRoute(path: '/pos', builder: (BuildContext c, GoRouterState s) => const PosScreen()),
      GoRoute(path: '/invoices', builder: (BuildContext c, GoRouterState s) => const InvoicesScreen()),
      GoRoute(path: '/barcode-print', builder: (BuildContext c, GoRouterState s) => const BarcodePrintScreen()),
      GoRoute(path: '/hardware', builder: (BuildContext c, GoRouterState s) => const HardwareScreen()),
      GoRoute(path: '/rs-orders', builder: (BuildContext c, GoRouterState s) => const RestaurantOrdersScreen()),
      GoRoute(path: '/rs-menu', builder: (BuildContext c, GoRouterState s) => const RestaurantMenuScreen()),
      GoRoute(path: '/rs-tables', builder: (BuildContext c, GoRouterState s) => const RestaurantTablesScreen()),
      GoRoute(path: '/rs-delivery', builder: (BuildContext c, GoRouterState s) => const RestaurantDeliveryScreen()),
      GoRoute(path: '/driver', builder: (BuildContext c, GoRouterState s) => const DriverScreen()),
      GoRoute(path: '/manufacturing', builder: (BuildContext c, GoRouterState s) => ManufacturingScreen(initialBoms: s.uri.queryParameters['s'] == 'bom')),
      GoRoute(path: '/maintenance', builder: (BuildContext c, GoRouterState s) => MaintenanceScreen(initialAssets: s.uri.queryParameters['s'] == 'assets')),
      GoRoute(path: '/svc-bookings', builder: (BuildContext c, GoRouterState s) => const SvcBookingsScreen()),
      GoRoute(path: '/svc-clients', builder: (BuildContext c, GoRouterState s) => const SvcClientsScreen()),
      GoRoute(path: '/svc-services', builder: (BuildContext c, GoRouterState s) => const SvcServicesScreen()),
      GoRoute(path: '/projects', builder: (BuildContext c, GoRouterState s) => const ProjectsScreen()),
      GoRoute(path: '/store-orders', builder: (BuildContext c, GoRouterState s) => const StoreOrdersScreen()),
      GoRoute(path: '/store-driver', builder: (BuildContext c, GoRouterState s) => const StoreOrdersScreen(driverMode: true)),
      GoRoute(path: '/store-dashboard', builder: (BuildContext c, GoRouterState s) => const StoreDashboardScreen()),
      GoRoute(path: '/shipping', builder: (BuildContext c, GoRouterState s) => const ShippingCompaniesScreen()),
      GoRoute(path: '/pay-settings', builder: (BuildContext c, GoRouterState s) => const PaymentSettingsScreen()),
      GoRoute(path: '/employees', builder: (BuildContext c, GoRouterState s) => const EmployeesScreen()),
      GoRoute(path: '/att-devices', builder: (BuildContext c, GoRouterState s) => const AttDevicesScreen()),
      GoRoute(path: '/attendance', builder: (BuildContext c, GoRouterState s) => const AttendanceScreen()),
      GoRoute(path: '/payroll', builder: (BuildContext c, GoRouterState s) => const PayrollScreen()),
      GoRoute(path: '/hr-benefits', builder: (BuildContext c, GoRouterState s) => const HrExtrasScreen(benefits: true)),
      GoRoute(path: '/hr-leaves', builder: (BuildContext c, GoRouterState s) => const HrExtrasScreen(benefits: false)),
      GoRoute(path: '/import-employees', builder: (BuildContext c, GoRouterState s) => const ExcelImportScreen(schemaId: 'employees')),
      GoRoute(path: '/import-products', builder: (BuildContext c, GoRouterState s) => const ExcelImportScreen(schemaId: 'products')),
      GoRoute(path: '/import-customers', builder: (BuildContext c, GoRouterState s) => const ExcelImportScreen(schemaId: 'customers')),
      GoRoute(path: '/import-suppliers', builder: (BuildContext c, GoRouterState s) => const ExcelImportScreen(schemaId: 'suppliers')),
      GoRoute(path: '/import-balances', builder: (BuildContext c, GoRouterState s) => const ExcelImportScreen(schemaId: 'opening_balances')),
      GoRoute(path: '/account', builder: (BuildContext c, GoRouterState s) => const AccountScreen()),
      GoRoute(path: '/owner-settings', builder: (BuildContext c, GoRouterState s) => const OwnerSettingsScreen()),
      GoRoute(path: '/messages', builder: (BuildContext c, GoRouterState s) => const CustomerMessagesScreen()),
      GoRoute(path: '/surveillance', builder: (BuildContext c, GoRouterState s) => const SurveillanceScreen()),
      GoRoute(path: '/platform', builder: (BuildContext c, GoRouterState s) => const PlatformAdminScreen()),
      GoRoute(path: '/shop', builder: (BuildContext c, GoRouterState s) => const ShopEntryScreen()),
      GoRoute(path: '/warehouses', builder: (BuildContext c, GoRouterState s) => const WarehousesScreen()),
      GoRoute(path: '/stock', builder: (BuildContext c, GoRouterState s) => const StockScreen()),
      GoRoute(path: '/stocktake', builder: (BuildContext c, GoRouterState s) => const StocktakeScreen()),
      GoRoute(path: '/purchasing', builder: (BuildContext c, GoRouterState s) => const PurchasingScreen()),
      GoRoute(path: '/products', builder: (BuildContext c, GoRouterState s) => const ProductsScreen()),
      GoRoute(path: '/parties', builder: (BuildContext c, GoRouterState s) => const PartiesScreen()),
      GoRoute(path: '/discover', builder: (BuildContext c, GoRouterState s) => const _DiscoverPlaceholder()),
    ],
  );
});

class _BootScreen extends StatelessWidget {
  const _BootScreen();
  @override
  Widget build(BuildContext context) =>
      const Scaffold(body: Center(child: CircularProgressIndicator()));
}

/// دليل المتاجر العام بيتبني كامل في المرحلة 6 (المتجر الإلكتروني) — الصفحة دي بتوضّح كده بدل ما الزر يبقى ميت.
class _DiscoverPlaceholder extends StatelessWidget {
  const _DiscoverPlaceholder();
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(context.isArabic ? 'استكشاف المتاجر' : 'Explore stores')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              context.isArabic
                  ? 'دليل المتاجر العام هيتفعّل في مرحلة المتجر الإلكتروني (المرحلة 6).'
                  : 'The public store directory arrives with the e-commerce phase (phase 6).',
              textAlign: TextAlign.center,
            ),
          ),
        ),
      );
}
