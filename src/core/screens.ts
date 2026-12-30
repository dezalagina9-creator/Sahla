import type { Role } from './types';
export interface ScreenDef { key: string; name: string }
export interface ModuleDef { key: string; name: string; screens: ScreenDef[] }
/** المديولات والشاشات (كل مديول فيه شاشات قليلة). السوبر أدمن بيحدد لكل موظف الشاشات المسموحة */
export const MODULES: ModuleDef[] = [
  { key: 'sales', name: 'المبيعات', screens: [{ key: 'pos', name: 'الكاشير' }, { key: 'invoices', name: 'فواتير الوردية' }] },
  { key: 'inventory', name: 'المخازن', screens: [{ key: 'stock', name: 'أرصدة المخزون' }, { key: 'warehouses', name: 'المخازن ومواقعها' }, { key: 'stocktake', name: 'الجرد والهالك' }, { key: 'barcode_print', name: 'طباعة الباركود' }, { key: 'products', name: 'الأصناف' }, { key: 'parties', name: 'العملاء والموردين' }] },
  { key: 'purchasing', name: 'المشتريات', screens: [{ key: 'pur_orders', name: 'المشتريات والنواقص' }] },
  { key: 'manufacturing', name: 'التصنيع', screens: [{ key: 'manufacturing_bom', name: 'قوائم المواد (BOM)' }, { key: 'manufacturing', name: 'أوامر الإنتاج' }] },
  { key: 'maintenance', name: 'الصيانة', screens: [{ key: 'maintenance_assets', name: 'الأصول والمعدات' }, { key: 'maintenance_orders', name: 'أوامر الصيانة' }] },
  { key: 'messaging', name: 'المراسلات', screens: [{ key: 'customer_messages', name: 'رسائل العملاء' }] },
  { key: 'reports', name: 'التقارير', screens: [{ key: 'dashboard', name: 'لوحة المؤشرات' }, { key: 'rep_sales', name: 'تقرير المبيعات' }, { key: 'rep_returns', name: 'تقرير المرتجعات' }, { key: 'rep_damage', name: 'تقرير الهالك' }, { key: 'rep_stock', name: 'تقرير المخزون' }, { key: 'rep_shifts', name: 'تقرير الورديات' }] },
  { key: 'hr', name: 'الموظفين والحضور', screens: [{ key: 'hr_employees', name: 'الموظفين' }, { key: 'hr_devices', name: 'أجهزة البصمة' }, { key: 'hr_attendance', name: 'سجل الحضور والانصراف' }, { key: 'hr_payroll', name: 'الرواتب' }, { key: 'hr_benefits', name: 'السلف والمكافآت والخصومات' }, { key: 'hr_leaves', name: 'الإجازات' }] },
  { key: 'store', name: 'المتجر والطلبات', screens: [{ key: 'store_dashboard', name: 'لوحة المتجر' }, { key: 'shipping_companies', name: 'شركات الشحن' }, { key: 'store_orders', name: 'طلبات المتجر' }, { key: 'store_driver', name: 'توصيل المتجر' }, { key: 'store_builder', name: 'محرك المتاجر التفاعلية' }] },
  { key: 'restaurant', name: 'المطعم', screens: [{ key: 'rs_orders', name: 'الطلبات والمطبخ' }, { key: 'rs_menu', name: 'المنيو' }, { key: 'rs_tables', name: 'الطاولات و QR' }, { key: 'rs_delivery', name: 'التوصيل والخريطة' }, { key: 'rs_driver', name: 'شاشة الطيار' }] },
  { key: 'contracting', name: 'المقاولات', screens: [{ key: 'ct_projects', name: 'المشاريع والتكاليف' }] },
  { key: 'finance', name: 'الديون', screens: [{ key: 'debts', name: 'الديون (الآجل)' }] },
  { key: 'accounting', name: 'المحاسبة العامة', screens: [{ key: 'acc_accounts', name: 'شجرة الحسابات' }, { key: 'acc_journals', name: 'القيود اليومية' }, { key: 'acc_expenses', name: 'سندات المصروفات' }, { key: 'acc_transfers', name: 'تحويلات الخزينة والبنوك' }, { key: 'acc_trial_balance', name: 'ميزان المراجعة' }, { key: 'acc_profit_loss', name: 'قائمة الدخل' }, { key: 'acc_balance_sheet', name: 'الميزانية العمومية' }] },
  { key: 'services', name: 'الحجوزات والخدمات', screens: [{ key: 'svc_bookings', name: 'الحجوزات' }, { key: 'svc_clients', name: 'العملاء / المرضى' }, { key: 'svc_services', name: 'الخدمات والأسعار' }] },
  { key: 'surveillance', name: 'الرقابة الذكية', screens: [{ key: 'surveillance', name: 'الكاميرات والتنبيهات' }] },
  { key: 'settings', name: 'الإعدادات', screens: [{ key: 'hardware', name: 'الأجهزة والطابعات' }, { key: 'devices', name: 'ربط الأجهزة' }, { key: 'owner_settings', name: 'إعدادات النشاط' }, { key: 'public_profile', name: 'ملف النشاط العام' }, { key: 'store_designer', name: 'متجري' }, { key: 'pay_settings', name: 'إعدادات استقبال المدفوعات' }] },
];
export const ALL_SCREENS: string[] = MODULES.flatMap((m) => m.screens.map((s) => s.key));
const pick = (...mods: string[]) => MODULES.filter((m) => mods.includes(m.key)).flatMap((m) => m.screens.map((s) => s.key));
const DEFAULTS: Record<Role, string[]> = {
  super_admin: [],
  cfo: ALL_SCREENS.filter((x) => x !== 'rs_driver' && x !== 'store_driver'),
  accountant: [...pick('reports', 'finance', 'accounting'), 'ct_projects', 'hr_attendance', 'hr_payroll', 'stock', 'hardware'],
  branch_manager: ALL_SCREENS.filter((x) => x !== 'rs_driver' && x !== 'store_driver' && x !== 'owner_settings' && x !== 'public_profile' && x !== 'store_designer' && x !== 'pay_settings'),
  cashier: ['pos', 'invoices', 'rs_orders', 'store_orders', 'svc_bookings', 'svc_clients', 'hardware'],
  driver: ['rs_driver', 'store_driver'],
  storekeeper: ['stock', 'warehouses', 'stocktake', 'pur_orders', 'barcode_print', 'products', 'hardware'],
};
export const defaultScreens = (role: Role): string[] => DEFAULTS[role].slice();
/** screens=null يعني الافتراضي حسب الدور */
export const allowedScreens = (role: Role, screens: string[] | null | undefined): string[] => (screens ? screens.filter((s) => ALL_SCREENS.includes(s)) : defaultScreens(role));
export const hasScreen = (role: Role, screens: string[] | null | undefined, s: string): boolean => allowedScreens(role, screens).includes(s);
/** شاشات المطعم تظهر بس لو نوع الشركة مطعم */
export const RESTAURANT_SCREENS: string[] = ['rs_orders', 'rs_menu', 'rs_tables', 'rs_delivery', 'rs_driver', 'pay_settings'];
export const CONTRACTING_SCREENS: string[] = ['ct_projects'];
export const MANUFACTURING_SCREENS: string[] = ['manufacturing', 'manufacturing_bom'];
export const MANUFACTURING_BIZ: string[] = ['small_factory', 'factory', 'manufacturing'];
/** شاشات الحجوزات تظهر للمستشفيات/العيادات والسياحة والخدمات */
export const SERVICE_SCREENS: string[] = ['svc_bookings', 'svc_clients', 'svc_services'];
export const SERVICE_BIZ: string[] = ['health', 'tourism', 'service'];
/** engines: المحركات اللي السوبر أدمن فعّلها للشركة. لو undefined (اختبارات قديمة) بنعتمد على نوع النشاط بس. المحرك غير المفعّل مش بيظهر لأي حد. */
/** مديولات اختيارية بيحددها صاحب النشاط (null = كلها شغالة). المبيعات والإعدادات والأصناف والعملاء دايمًا شغالين. */
export interface OptModule { key: string; ar: string; en: string; descAr: string; descEn: string }
export const OPTIONAL_MODULES: OptModule[] = [
  { key: 'store', ar: 'المتجر والطلبات', en: 'Store & orders', descAr: 'متجر عام، سلة، طلبات، توصيل، QR وتأكيد استلام', descEn: 'Public storefront, cart, orders, delivery, QR and receipt confirmation' },
  { key: 'inventory', ar: 'المخازن والجرد', en: 'Warehouses & stocktake', descAr: 'أرصدة المخازن، أرفف وخانات، جرد بالباركود، هالك وإعدام', descEn: 'Stock levels, shelves, barcode stocktake, damage & write-off' },
  { key: 'purchasing', ar: 'المشتريات والنواقص', en: 'Purchasing & shortages', descAr: 'أوامر شراء، موردين، وتنبيه يومي بالنواقص', descEn: 'Purchase orders, suppliers and a daily low-stock alert' },
  { key: 'manufacturing', ar: 'التصنيع', en: 'Manufacturing', descAr: 'قوائم المواد، أوامر الإنتاج، صرف الخامات، تكلفة المنتج التام', descEn: 'Bills of materials, production orders, material issue and finished-goods costing' },
  { key: 'maintenance', ar: 'الصيانة', en: 'Maintenance', descAr: 'سجل الأصول، أوامر الصيانة، قطع الغيار، وتكاليف الصيانة في الحسابات', descEn: 'Asset register, work orders, spare parts and maintenance costs in accounting' },
  { key: 'messaging', ar: 'مراسلات العملاء', en: 'Customer messaging', descAr: 'محادثات داخل التطبيق بين العملاء والنشاط مع سجل كامل للرسائل', descEn: 'In-app customer and business conversations with a complete message history' },
  { key: 'finance', ar: 'الديون (الآجل)', en: 'Debts (credit)', descAr: 'الفلوس اللي بره عند العملاء والديون اللي علينا للموردين', descEn: 'Customer receivables and supplier payables' },
  { key: 'accounting', ar: 'المحاسبة العامة', en: 'General accounting', descAr: 'شجرة حسابات، قيود مزدوجة، ميزان مراجعة، قائمة دخل وميزانية', descEn: 'Chart of accounts, double-entry journals, trial balance, income statement and balance sheet' },
  { key: 'reports', ar: 'التقارير', en: 'Reports', descAr: 'مبيعات ومرتجعات ومخزون وورديات', descEn: 'Sales, returns, stock and shifts' },
  { key: 'hr', ar: 'الموظفين والحضور', en: 'HR & attendance', descAr: 'موظفين وبصمة وحضور ورواتب وسلف وإجازات وخصومات', descEn: 'Employees, fingerprint, attendance, payroll, advances, leave and deductions' },
  { key: 'surveillance', ar: 'الرقابة الذكية', en: 'Smart surveillance', descAr: 'إدارة الكاميرات والتنبيهات والتحليلات الأمنية', descEn: 'Camera management, alerts and security analytics' },
];
const ALWAYS_ON = new Set(['products', 'parties', 'pos', 'invoices', 'hardware', 'devices']);
const MODULE_OF: Record<string, string> = Object.fromEntries(MODULES.flatMap((m) => m.screens.map((s) => [s.key, m.key])));
export const moduleEnabled = (screen: string, modules: string[] | null | undefined): boolean => { if (!modules || ALWAYS_ON.has(screen)) return true; const m = MODULE_OF[screen]; return !m || !OPTIONAL_MODULES.some((o) => o.key === m) || modules.includes(m); };
export const screensForBusiness = (list: string[], businessType: string | null | undefined, engines?: string[], modules?: string[] | null): string[] => list.filter((x) => {
  if (!moduleEnabled(x, modules)) return false;
  if (RESTAURANT_SCREENS.includes(x)) return businessType === 'restaurant' && (!engines || engines.includes('restaurant'));
  if (SERVICE_SCREENS.includes(x)) return SERVICE_BIZ.includes(businessType || '');
  if (CONTRACTING_SCREENS.includes(x)) return businessType === 'contracting' && (!engines || engines.includes('contracting'));
  if (MANUFACTURING_SCREENS.includes(x)) return MANUFACTURING_BIZ.includes(businessType || '') && (!engines || engines.includes('manufacturing'));
  return true;
});
