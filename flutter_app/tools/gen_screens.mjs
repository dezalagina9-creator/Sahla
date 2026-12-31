// يولّد lib/core/logic/screens.dart من src/core/screens.ts (المديولات والشاشات والصلاحيات الافتراضية).
// التشغيل من جذر المستودع:  ESBUILD=<path> node flutter_app/tools/gen_screens.mjs
import { writeFileSync } from 'node:fs';
import { execFileSync } from 'node:child_process';

const root = new URL('../../', import.meta.url).pathname;
const out = execFileSync(process.env.ESBUILD || 'esbuild', [root + 'src/core/screens.ts', '--bundle', '--format=cjs', '--log-level=error'], { encoding: 'utf8' });
const m = { exports: {} };
new Function('module', 'exports', out)(m, m.exports);
const S = m.exports;
const q = (s) => "'" + String(s).replace(/\\/g, '\\\\').replace(/'/g, "\\'").replace(/\$/g, '\\$') + "'";
const list = (a) => '<String>[' + a.map(q).join(', ') + ']';
const roles = ['super_admin', 'cfo', 'accountant', 'branch_manager', 'cashier', 'driver', 'storekeeper'];
const dart = `// ملف مولّد تلقائيًا من src/core/screens.ts — لا تعدّله يدويًا.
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
${S.MODULES.map((x) => `  ModuleDef(${q(x.key)}, ${q(x.name)}, <ScreenDef>[${x.screens.map((s) => `ScreenDef(${q(s.key)}, ${q(s.name)})`).join(', ')}]),`).join('\n')}
];

const List<OptModule> kOptionalModules = <OptModule>[
${S.OPTIONAL_MODULES.map((o) => `  OptModule(${q(o.key)}, ${q(o.ar)}, ${q(o.en)}, ${q(o.descAr)}, ${q(o.descEn)}),`).join('\n')}
];

final List<String> kAllScreens = <String>[for (final m in kModules) for (final s in m.screens) s.key];

const Map<String, List<String>> _defaults = <String, List<String>>{
${roles.map((r) => `  ${q(r)}: ${list(S.defaultScreens(r))},`).join('\n')}
};

const List<String> kRestaurantScreens = ${list(S.RESTAURANT_SCREENS)};
const List<String> kContractingScreens = ${list(S.CONTRACTING_SCREENS)};
const List<String> kManufacturingScreens = ${list(S.MANUFACTURING_SCREENS)};
const List<String> kManufacturingBiz = ${list(S.MANUFACTURING_BIZ)};
const List<String> kServiceScreens = ${list(S.SERVICE_SCREENS)};
const List<String> kServiceBiz = ${list(S.SERVICE_BIZ)};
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
`;
writeFileSync(root + 'flutter_app/lib/core/logic/screens.dart', dart);
console.log('modules', S.MODULES.length, 'screens', S.ALL_SCREENS.length);
