namespace Sahla.Domain;

/// نظام الصلاحيات (مطابق لـ permissions.dart / permissions.ts).
public enum Role { SuperAdmin, Cfo, Accountant, BranchManager, Cashier, Storekeeper, Driver }

public enum Perm { Sell, Discount, Returns, VoidSale, SeeCost, StockAdjust, StockTransfer, CloseShift, ReportsBranch, ReportsAll, ManageUsers, ManageProducts, ManagePrices, ViewAudit }

public static class RoleExtensions
{
    public static string Wire(this Role r) => r switch
    {
        Role.SuperAdmin => "super_admin",
        Role.Cfo => "cfo",
        Role.Accountant => "accountant",
        Role.BranchManager => "branch_manager",
        Role.Cashier => "cashier",
        Role.Storekeeper => "storekeeper",
        Role.Driver => "driver",
        _ => "cashier",
    };

    public static Role ParseRole(string? v) => v switch
    {
        "super_admin" => Role.SuperAdmin,
        "cfo" => Role.Cfo,
        "accountant" => Role.Accountant,
        "branch_manager" => Role.BranchManager,
        "cashier" => Role.Cashier,
        "storekeeper" => Role.Storekeeper,
        "driver" => Role.Driver,
        _ => Role.Cashier,
    };
}

public static class Permissions
{
    private static readonly Dictionary<Role, HashSet<Perm>> Matrix = new()
    {
        [Role.SuperAdmin] = new(), // مدير المنصة بيدير الشركات فقط
        [Role.Cfo] = new() { Perm.ReportsAll, Perm.ReportsBranch, Perm.SeeCost, Perm.ViewAudit, Perm.ManageUsers, Perm.ManageProducts, Perm.ManagePrices, Perm.StockAdjust, Perm.StockTransfer },
        [Role.Accountant] = new() { Perm.ReportsBranch, Perm.SeeCost, Perm.ViewAudit },
        [Role.BranchManager] = new() { Perm.Sell, Perm.Discount, Perm.Returns, Perm.VoidSale, Perm.SeeCost, Perm.StockAdjust, Perm.StockTransfer, Perm.CloseShift, Perm.ReportsBranch, Perm.ManageProducts, Perm.ManagePrices },
        [Role.Storekeeper] = new() { Perm.StockAdjust, Perm.StockTransfer, Perm.ManageProducts },
        [Role.Cashier] = new() { Perm.Sell, Perm.CloseShift },
        [Role.Driver] = new(),
    };

    public static bool Can(Role role, Perm p) => Matrix[role].Contains(p);

    /// نطاق التقارير: المدير المالي = كل الفروع، المحاسب/المدير = فرعه بس، والشركة فرع واحد = الفرع ده.
    public static IReadOnlyList<string> ReportScope(Role role, IReadOnlyList<string> my, IReadOnlyList<string> all, bool hasBranches)
    {
        if (!hasBranches) return all.Take(1).ToList();
        if (Can(role, Perm.ReportsAll)) return all;
        if (Can(role, Perm.ReportsBranch)) return my;
        return Array.Empty<string>();
    }

    /// خصم أكبر من الحد يحتاج رقم سري مشرف.
    public static bool NeedsSupervisor(Role role, double discountPct, double limit = 10) => !Can(role, Perm.ManagePrices) && discountPct > limit;
}
