// ملخص مشروع المقاولات (مطابق لـ src/core/projects.ts).
import 'package:sahla/core/logic/money.dart';

enum EntryKind { material, labor, other, income }

class Entry {
  const Entry(this.kind, this.amount);
  final EntryKind kind;
  final Minor amount;
}

class ProjectSummary {
  const ProjectSummary({required this.material, required this.labor, required this.other, required this.cost, required this.income, required this.profit, required this.budgetLeft, required this.usedPct, required this.overBudget});
  final Minor material, labor, other, cost, income, profit, budgetLeft;
  final int usedPct;
  final bool overBudget;
}

Minor entryAmount(double qty, Minor unitPrice) => jsRound(qty * unitPrice);

ProjectSummary projectSummary(Minor budget, List<Entry> entries) {
  int sum(EntryKind k) => entries.where((Entry e) => e.kind == k).fold<int>(0, (int a, Entry e) => a + e.amount);
  final int material = sum(EntryKind.material), labor = sum(EntryKind.labor), other = sum(EntryKind.other), income = sum(EntryKind.income), cost = material + labor + other;
  return ProjectSummary(
    material: material,
    labor: labor,
    other: other,
    cost: cost,
    income: income,
    profit: income - cost,
    budgetLeft: budget - cost,
    usedPct: budget > 0 ? jsRound(cost / budget * 100) : 0,
    overBudget: budget > 0 && cost > budget,
  );
}
