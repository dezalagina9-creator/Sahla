// ملف مولّد تلقائيًا من src/core/screens.ts — لا تعدّله يدويًا.
// أعد توليده بـ: ESBUILD=<path> node flutter_app/tools/gen_screens.mjs
import 'package:sahla/core/logic/permissions.dart';

class ScreenDef {
  const ScreenDef(this.key, this.name);
  final String key;
  final String name;
}

class ModuleDef {
  const ModuleDef(this.key, this.name, this.screens);
  final String key;
  final String name;
  final List<ScreenDef> screens;
}

class OptModule {
  const OptModule(this.key, this.ar, this.en, this.descAr, this.descEn);
  final String key;
  final String ar;
  final String en;
  final String descAr;
  final String descEn;
}

const List<ModuleDef> kModules = <ModuleDef>[
  ModuleDef('sales', 'المبيعات', <ScreenDef>[ScreenDef('pos', 'الكاشير'), ScreenDef('invoices', 'فواتير الوردية')]),
  ModuleDef('inventory', 'المخازن', <ScreenDef>[ScreenDef('stock', 'أرصدة المخزون'), ScreenDef('warehouses', 'المخازن ومواقعها'), ScreenDef('stocktake', 'الجرد والهالك'), ScreenDef('barcode_print', 'طباعة الباركود'), ScreenDef('products', 'الأصناف'), ScreenDef('parties', 'العملاء والموردين')]),
  ModuleDef('purchasing', 'المشتريات', <ScreenDef>[ScreenDef('pur_orders', 'المشتريات والنواقص')]),
  ModuleDef('manufacturing', 'التصنيع', <ScreenDef>[ScreenDef('manufacturing_bom', 'قوائم المواد (BOM)'), ScreenDef('manufacturing', 'أوامر الإنتاج')]),
  ModuleDef('maintenance', 'الصيانة', <ScreenDef>[ScreenDef('maintenance_assets', 'الأصول والمعدات'), ScreenDef('maintenance_orders', 'أوامر الصيانة')]),
  ModuleDef('messaging', 'المراسلات', <ScreenDef>[ScreenDef('customer_messages', 'رسائل العملاء')]),
  ModuleDef('reports', 'التقارير', <ScreenDef>[ScreenDef('dashboard', 'لوحة المؤشرات'), ScreenDef('rep_sales', 'تقرير المبيعات'), ScreenDef('rep_returns', 'تقرير المرتجعات'), ScreenDef('rep_damage', 'تقرير الهالك'), ScreenDef('rep_stock', 'تقرير المخزون'), ScreenDef('rep_shifts', 'تقرير الورديات')]),
  ModuleDef('hr', 'الموظفين والحضور', <ScreenDef>[ScreenDef('hr_employees', 'الموظفين'), ScreenDef('hr_devices', 'أجهزة البصمة'), ScreenDef('hr_attendance', 'سجل الحضور والانصراف'), ScreenDef('hr_payroll', 'الرواتب'), ScreenDef('hr_benefits', 'السلف والمكافآت والخصومات'), ScreenDef('hr_leaves', 'الإجازات')]),
  ModuleDef('store', 'المتجر والطلبات', <ScreenDef>[ScreenDef('store_dashboard', 'لوحة المتجر'), ScreenDef('shipping_companies', 'شركات الشحن'), ScreenDef('store_orders', 'طلبات المتجر'), ScreenDef('store_driver', 'توصيل المتجر'), ScreenDef('store_builder', 'محرك المتاجر التفاعلية')]),
  ModuleDef('restaurant', 'المطعم', <ScreenDef>[ScreenDef('rs_orders', 'الطلبات والمطبخ'), ScreenDef('rs_menu', 'المنيو'), ScreenDef('rs_tables', 'الطاولات و QR'), ScreenDef('rs_delivery', 'التوصيل والخريطة'), ScreenDef('rs_driver', 'شاشة الطيار')]),
  ModuleDef('contracting', 'المقاولات', <ScreenDef>[ScreenDef('ct_projects', 'المشاريع والتكاليف')]),
  ModuleDef('finance', 'الديون', <ScreenDef>[ScreenDef('debts', 'الديون (الآجل)')]),
  ModuleDef('accounting', 'المحاسبة العامة', <ScreenDef>[ScreenDef('acc_accounts', 'شجرة الحسابات'), ScreenDef('acc_journals', 'القيود اليومية'), ScreenDef('acc_expenses', 'سندات المصروفات'), ScreenDef('acc_transfers', 'تحويلات الخزينة والبنوك'), ScreenDef('acc_trial_balance', 'ميزان المراجعة'), ScreenDef('acc_profit_loss', 'قائمة الدخل'), ScreenDef('acc_balance_sheet', 'الميزانية العمومية')]),
  ModuleDef('services', 'الحجوزات والخدمات', <ScreenDef>[ScreenDef('svc_bookings', 'الحجوزات'), ScreenDef('svc_clients', 'العملاء / المرضى'), ScreenDef('svc_services', 'الخدمات والأسعار')]),
  ModuleDef('surveillance', 'الرقابة الذكية', <ScreenDef>[ScreenDef('surveillance', 'الكاميرات والتنبيهات')]),
  ModuleDef('settings', 'الإعدادات', <ScreenDef>[ScreenDef('hardware', 'الأجهزة والطابعات'), ScreenDef('devices', 'ربط الأجهزة'), ScreenDef('owner_settings', 'إعدادات النشاط'), ScreenDef('public_profile', 'ملف النشاط العام'), ScreenDef('store_designer', 'متجري'), ScreenDef('pay_settings', 'إعدادات استقبال المدفوعات')]),
];

const List<OptModule> kOptionalModules = <OptModule>[
  OptModule('store', 'المتجر والطلبات', 'Store & orders', 'متجر عام، سلة، طلبات، توصيل، QR وتأكيد استلام', 'Public storefront, cart, orders, delivery, QR and receipt confirmation'),
  OptModule('inventory', 'المخازن والجرد', 'Warehouses & stocktake', 'أرصدة المخازن، أرفف وخانات، جرد بالباركود، هالك وإعدام', 'Stock levels, shelves, barcode stocktake, damage & write-off'),
  OptModule('purchasing', 'المشتريات والنواقص', 'Purchasing & shortages', 'أوامر شراء، موردين، وتنبيه يومي بالنواقص', 'Purchase orders, suppliers and a daily low-stock alert'),
  OptModule('manufacturing', 'التصنيع', 'Manufacturing', 'قوائم المواد، أوامر الإنتاج، صرف الخامات، تكلفة المنتج التام', 'Bills of materials, production orders, material issue and finished-goods costing'),
  OptModule('maintenance', 'الصيانة', 'Maintenance', 'سجل الأصول، أوامر الصيانة، قطع الغيار، وتكاليف الصيانة في الحسابات', 'Asset register, work orders, spare parts and maintenance costs in accounting'),
  OptModule('messaging', 'مراسلات العملاء', 'Customer messaging', 'محادثات داخل التطبيق بين العملاء والنشاط مع سجل كامل للرسائل', 'In-app customer and business conversations with a complete message history'),
  OptModule('finance', 'الديون (الآجل)', 'Debts (credit)', 'الفلوس اللي بره عند العملاء والديون اللي علينا للموردين', 'Customer receivables and supplier payables'),
  OptModule('accounting', 'المحاسبة العامة', 'General accounting', 'شجرة حسابات، قيود مزدوجة، ميزان مراجعة، قائمة دخل وميزانية', 'Chart of accounts, double-entry journals, trial balance, income statement and balance sheet'),
  OptModule('reports', 'التقارير', 'Reports', 'مبيعات ومرتجعات ومخزون وورديات', 'Sales, returns, stock and shifts'),
  OptModule('hr', 'الموظفين والحضور', 'HR & attendance', 'موظفين وبصمة وحضور ورواتب وسلف وإجازات وخصومات', 'Employees, fingerprint, attendance, payroll, advances, leave and deductions'),
  OptModule('surveillance', 'الرقابة الذكية', 'Smart surveillance', 'إدارة الكاميرات والتنبيهات والتحليلات الأمنية', 'Camera management, alerts and security analytics'),
];

final List<String> kAllScreens = <String>[for (final m in kModules) for (final s in m.screens) s.key];

const Map<String, List<String>> _defaults = <String, List<String>>{
  'super_admin': <String>[],
  'cfo': <String>['pos', 'invoices', 'stock', 'warehouses', 'stocktake', 'barcode_print', 'products', 'parties', 'pur_orders', 'manufacturing_bom', 'manufacturing', 'maintenance_assets', 'maintenance_orders', 'customer_messages', 'dashboard', 'rep_sales', 'rep_returns', 'rep_damage', 'rep_stock', 'rep_shifts', 'hr_employees', 'hr_devices', 'hr_attendance', 'hr_payroll', 'hr_benefits', 'hr_leaves', 'store_dashboard', 'shipping_companies', 'store_orders', 'store_builder', 'rs_orders', 'rs_menu', 'rs_tables', 'rs_delivery', 'ct_projects', 'debts', 'acc_accounts', 'acc_journals', 'acc_expenses', 'acc_transfers', 'acc_trial_balance', 'acc_profit_loss', 'acc_balance_sheet', 'svc_bookings', 'svc_clients', 'svc_services', 'surveillance', 'hardware', 'devices', 'owner_settings', 'public_profile', 'store_designer', 'pay_settings'],
  'accountant': <String>['dashboard', 'rep_sales', 'rep_returns', 'rep_damage', 'rep_stock', 'rep_shifts', 'debts', 'acc_accounts', 'acc_journals', 'acc_expenses', 'acc_transfers', 'acc_trial_balance', 'acc_profit_loss', 'acc_balance_sheet', 'ct_projects', 'hr_attendance', 'hr_payroll', 'stock', 'hardware'],
  'branch_manager': <String>['pos', 'invoices', 'stock', 'warehouses', 'stocktake', 'barcode_print', 'products', 'parties', 'pur_orders', 'manufacturing_bom', 'manufacturing', 'maintenance_assets', 'maintenance_orders', 'customer_messages', 'dashboard', 'rep_sales', 'rep_returns', 'rep_damage', 'rep_stock', 'rep_shifts', 'hr_employees', 'hr_devices', 'hr_attendance', 'hr_payroll', 'hr_benefits', 'hr_leaves', 'store_dashboard', 'shipping_companies', 'store_orders', 'store_builder', 'rs_orders', 'rs_menu', 'rs_tables', 'rs_delivery', 'ct_projects', 'debts', 'acc_accounts', 'acc_journals', 'acc_expenses', 'acc_transfers', 'acc_trial_balance', 'acc_profit_loss', 'acc_balance_sheet', 'svc_bookings', 'svc_clients', 'svc_services', 'surveillance', 'hardware', 'devices'],
  'cashier': <String>['pos', 'invoices', 'rs_orders', 'store_orders', 'svc_bookings', 'svc_clients', 'hardware'],
  'driver': <String>['rs_driver', 'store_driver'],
  'storekeeper': <String>['stock', 'warehouses', 'stocktake', 'pur_orders', 'barcode_print', 'products', 'hardware'],
};

const List<String> kRestaurantScreens = <String>['rs_orders', 'rs_menu', 'rs_tables', 'rs_delivery', 'rs_driver', 'pay_settings'];
const List<String> kContractingScreens = <String>['ct_projects'];
const List<String> kManufacturingScreens = <String>['manufacturing', 'manufacturing_bom'];
const List<String> kManufacturingBiz = <String>['small_factory', 'factory', 'manufacturing'];
const List<String> kServiceScreens = <String>['svc_bookings', 'svc_clients', 'svc_services'];
const List<String> kServiceBiz = <String>['health', 'tourism', 'service'];
const Set<String> _alwaysOn = <String>{'products', 'parties', 'pos', 'invoices', 'hardware', 'devices'};
final Map<String, String> _moduleOf = <String, String>{for (final m in kModules) for (final s in m.screens) s.key: m.key};

List<String> defaultScreens(Role role) => List<String>.of(_defaults[role.wire] ?? const <String>[]);

/// screens == null يعني الافتراضي حسب الدور.
List<String> allowedScreens(Role role, List<String>? screens) =>
    screens != null ? screens.where(kAllScreens.contains).toList() : defaultScreens(role);

bool hasScreen(Role role, List<String>? screens, String s) => allowedScreens(role, screens).contains(s);

/// المديولات الاختيارية بيحددها صاحب النشاط (null = كلها شغالة).
bool moduleEnabled(String screen, List<String>? modules) {
  if (modules == null || _alwaysOn.contains(screen)) return true;
  final m = _moduleOf[screen];
  return m == null || !kOptionalModules.any((OptModule o) => o.key == m) || modules.contains(m);
}

List<String> screensForBusiness(List<String> list, String? businessType, {List<String>? engines, List<String>? modules}) =>
    list.where((String x) {
      if (!moduleEnabled(x, modules)) return false;
      if (kRestaurantScreens.contains(x)) return businessType == 'restaurant' && (engines == null || engines.contains('restaurant'));
      if (kServiceScreens.contains(x)) return kServiceBiz.contains(businessType ?? '');
      if (kContractingScreens.contains(x)) return businessType == 'contracting' && (engines == null || engines.contains('contracting'));
      if (kManufacturingScreens.contains(x)) {
        return kManufacturingBiz.contains(businessType ?? '') && (engines == null || engines.contains('manufacturing'));
      }
      return true;
    }).toList();
