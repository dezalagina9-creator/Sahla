// نظام الصلاحيات (مطابق لـ src/core/permissions.ts).

enum Role {
  superAdmin('super_admin'),
  cfo('cfo'),
  accountant('accountant'),
  branchManager('branch_manager'),
  cashier('cashier'),
  storekeeper('storekeeper'),
  driver('driver');

  const Role(this.wire);
  final String wire;

  static Role parse(String? v) =>
      Role.values.firstWhere((r) => r.wire == v, orElse: () => Role.cashier);
}

enum Perm {
  sell,
  discount,
  returns, // 'return' كلمة محجوزة في Dart
  voidSale, // 'void'
  seeCost,
  stockAdjust,
  stockTransfer,
  closeShift,
  reportsBranch,
  reportsAll,
  manageUsers,
  manageProducts,
  managePrices,
  viewAudit,
}

const Map<Role, Set<Perm>> _matrix = <Role, Set<Perm>>{
  Role.superAdmin: <Perm>{}, // مدير المنصة بيدير الشركات فقط، مش بيشوف بيانات تشغيل المحلات
  Role.cfo: <Perm>{
    Perm.reportsAll,
    Perm.reportsBranch,
    Perm.seeCost,
    Perm.viewAudit,
    Perm.manageUsers,
    Perm.manageProducts,
    Perm.managePrices,
    Perm.stockAdjust,
    Perm.stockTransfer,
  },
  Role.accountant: <Perm>{Perm.reportsBranch, Perm.seeCost, Perm.viewAudit},
  Role.branchManager: <Perm>{
    Perm.sell,
    Perm.discount,
    Perm.returns,
    Perm.voidSale,
    Perm.seeCost,
    Perm.stockAdjust,
    Perm.stockTransfer,
    Perm.closeShift,
    Perm.reportsBranch,
    Perm.manageProducts,
    Perm.managePrices,
  },
  Role.storekeeper: <Perm>{Perm.stockAdjust, Perm.stockTransfer, Perm.manageProducts},
  Role.cashier: <Perm>{Perm.sell, Perm.closeShift},
  Role.driver: <Perm>{},
};

bool can(Role role, Perm p) => _matrix[role]!.contains(p);

/// نطاق التقارير: المدير المالي العام = كل الفروع، المحاسب/المدير = فرعه بس. لو الشركة فرع واحد = الفرع ده.
List<String> reportScope(Role role, List<String> myBranches, List<String> allBranches, bool hasBranches) {
  if (!hasBranches) return allBranches.take(1).toList();
  if (can(role, Perm.reportsAll)) return allBranches;
  if (can(role, Perm.reportsBranch)) return myBranches;
  return <String>[];
}

/// خصم أكبر من الحد يحتاج رقم سري مشرف.
bool needsSupervisor(Role role, double discountPct, {double limit = 10}) =>
    !can(role, Perm.managePrices) && discountPct > limit;
