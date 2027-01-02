// الحضور والمرتبات (مطابق لـ src/core/attendance.ts وحساب الرواتب في Hr.tsx).
import 'package:sahla/core/logic/money.dart';

const List<String> weekdaysAr = <String>['الأحد', 'الاثنين', 'الثلاثاء', 'الأربعاء', 'الخميس', 'الجمعة', 'السبت'];

class Punch {
  const Punch(this.pin, this.ts);
  final String pin;
  final String ts; // محلي: YYYY-MM-DD HH:MM:SS
}

String _p2(int n) => n.toString().padLeft(2, '0');

/// 0 = الأحد … 6 = السبت (زي getUTCDay).
int weekdayOf(String date) {
  final List<int> p = date.split('-').map(int.parse).toList();
  return DateTime.utc(p[0], p[1], p[2]).weekday % 7;
}

String? normTs(String input) {
  final String s = input.trim().replaceFirst('T', ' ');
  RegExpMatch? m = RegExp(r'^(\d{4})[-/](\d{1,2})[-/](\d{1,2})[ ](\d{1,2}):(\d{2})(?::(\d{2}))?').firstMatch(s);
  if (m != null) return '${m[1]}-${_p2(int.parse(m[2]!))}-${_p2(int.parse(m[3]!))} ${_p2(int.parse(m[4]!))}:${m[5]}:${m[6] ?? '00'}';
  m = RegExp(r'^(\d{1,2})[-/](\d{1,2})[-/](\d{4})[ ](\d{1,2}):(\d{2})(?::(\d{2}))?').firstMatch(s);
  if (m != null) return '${m[3]}-${_p2(int.parse(m[2]!))}-${_p2(int.parse(m[1]!))} ${_p2(int.parse(m[4]!))}:${m[5]}:${m[6] ?? '00'}';
  return null;
}

/// ملف CSV/TXT من الجهاز: رقم الموظف ثم التاريخ والوقت (أو تاريخ ووقت منفصلين).
List<Punch> parseLogFile(String text) {
  final List<Punch> out = <Punch>[];
  final String clean = text.startsWith('\ufeff') ? text.substring(1) : text;
  for (final String line in clean.split(RegExp(r'\r?\n'))) {
    final List<String> c = line.split(RegExp(r'[,;\t]')).map((String x) => x.trim().replaceAll(RegExp(r'^"|"$'), '')).toList();
    if (c.length < 2) continue;
    String? ts = normTs(c[1]);
    if (ts == null && c.length > 2 && c[2].isNotEmpty) ts = normTs('${c[1]} ${c[2]}');
    ts ??= normTs(c.sublist(1).join(' ').split(RegExp(r'\s{2,}'))[0]);
    if (c[0].isNotEmpty && ts != null) out.add(Punch(c[0], ts));
  }
  return out;
}

class DayPunch {
  const DayPunch(this.date, this.inTime, this.outTime);
  final String date;
  final String inTime;
  final String? outTime;
}

int _mins(String t) => DateTime.parse('${t.replaceFirst(' ', 'T')}Z').millisecondsSinceEpoch ~/ 60000;

/// أول بصمة في اليوم = حضور، آخر بصمة (بعدها بدقيقة على الأقل) = انصراف.
List<DayPunch> dailyPunches(List<String> punches) {
  final Map<String, List<String>> by = <String, List<String>>{};
  final List<String> sorted = punches.toSet().toList()..sort();
  for (final String t in sorted) {
    by.putIfAbsent(t.substring(0, 10), () => <String>[]).add(t);
  }
  return by.entries.map((MapEntry<String, List<String>> e) {
    final String first = e.value.first, last = e.value.last;
    final int gap = _mins(last) - _mins(first);
    return DayPunch(e.key, first.substring(11, 16), e.value.length > 1 && gap >= 1 ? last.substring(11, 16) : null);
  }).toList();
}

class AbsentDay {
  const AbsentDay(this.date, this.weekday);
  final String date;
  final String weekday;
}

class MonthStats {
  const MonthStats(this.year, this.month, this.scheduledDays, this.presentDays, this.absent, this.presentDates);
  final int year, month, scheduledDays, presentDays;
  final List<AbsentDay> absent;
  final List<String> presentDates;
}

MonthStats monthStats(int year, int month, List<int> weeklyOff, List<String> holidays, Set<String> presentDays, String asOf, [String? hireDate]) {
  final int n = DateTime.utc(year, month + 1, 0).day;
  int scheduled = 0;
  final List<AbsentDay> absent = <AbsentDay>[];
  final List<String> present = <String>[];
  for (int d = 1; d <= n; d++) {
    final String date = '$year-${_p2(month)}-${_p2(d)}';
    final int wd = weekdayOf(date);
    if (hireDate != null && date.compareTo(hireDate) < 0) continue;
    if (weeklyOff.contains(wd) || holidays.contains(date)) continue;
    scheduled++;
    if (presentDays.contains(date)) {
      present.add(date);
    } else if (date.compareTo(asOf) <= 0) {
      absent.add(AbsentDay(date, weekdaysAr[wd]));
    }
  }
  return MonthStats(year, month, scheduled, present.length, absent, present);
}

enum SalaryBasis { thirty, scheduled }

class Payslip {
  const Payslip(this.salary, this.dailyRate, this.absentDays, this.deduction, this.bonus, this.otherDeduction, this.net);
  final Minor salary, dailyRate, deduction, bonus, otherDeduction, net;
  final int absentDays;
}

Payslip payroll(Minor salary, MonthStats s, SalaryBasis basis, {Minor bonus = 0, Minor otherDeduction = 0}) {
  final int base = basis == SalaryBasis.thirty ? 30 : (s.scheduledDays < 1 ? 1 : s.scheduledDays);
  final Minor daily = jsRound(salary / base);
  final Minor ded = (daily * s.absent.length) < salary ? daily * s.absent.length : salary;
  final Minor net = salary - ded + bonus - otherDeduction;
  return Payslip(salary, daily, s.absent.length, ded, bonus, otherDeduction, net < 0 ? 0 : net);
}

/// عدد أيام العمل (مش إجازة أسبوعية ولا عطلة) بين تاريخين شاملين.
int scheduledInRange(String from, String to, List<int> weekOff, List<String> holidays) {
  int count = 0;
  DateTime d = DateTime.parse('${from}T00:00:00Z');
  final DateTime end = DateTime.parse('${to}T00:00:00Z');
  while (!d.isAfter(end)) {
    final String date = d.toIso8601String().substring(0, 10);
    if (!weekOff.contains(d.weekday % 7) && !holidays.contains(date)) count++;
    d = d.add(const Duration(days: 1));
  }
  return count;
}

class LeaveReq {
  const LeaveReq({required this.type, required this.start, required this.end, required this.days});
  final String type, start, end; // type: annual/sick/unpaid/emergency
  final double days;
}

class LeaveEffect {
  const LeaveEffect(this.unpaidDays, this.coveredDates);
  final double unpaidDays;
  final Set<String> coveredDates; // كل الأيام المغطاة بإجازة (بتتحسب حضور)
}

/// أثر الإجازات المعتمدة على الشهر: الإجازة المدفوعة = حضور، وبدون أجر = خصم موزون (مطابق لـ Hr.tsx).
LeaveEffect leaveEffect(List<LeaveReq> leaves, int year, int month, List<int> weekOff, List<String> holidays, Set<String> attended) {
  final String monthStart = '$year-${_p2(month)}-01';
  final String monthEnd = DateTime.utc(year, month + 1, 0).toIso8601String().substring(0, 10);
  final Map<String, double> unpaid = <String, double>{};
  final Set<String> paid = <String>{};
  final Set<String> covered = <String>{};
  for (final LeaveReq l in leaves) {
    final String from = l.start.compareTo(monthStart) > 0 ? l.start : monthStart;
    final String to = l.end.compareTo(monthEnd) < 0 ? l.end : monthEnd;
    if (from.compareTo(to) > 0) continue;
    final int fullSched = scheduledInRange(l.start, l.end, weekOff, holidays);
    final int monthSched = scheduledInRange(from, to, weekOff, holidays);
    final double requested = l.days != 0 ? l.days : fullSched.toDouble();
    final double monthDays = fullSched > 0 ? requested * monthSched / fullSched : 0;
    final double weight = (monthDays / (monthSched < 1 ? 1 : monthSched)).clamp(0.0, 1.0).toDouble();
    DateTime d = DateTime.parse('${from}T00:00:00Z');
    final DateTime end = DateTime.parse('${to}T00:00:00Z');
    while (!d.isAfter(end)) {
      final String date = d.toIso8601String().substring(0, 10);
      final bool scheduled = !weekOff.contains(d.weekday % 7) && !holidays.contains(date);
      if (scheduled) {
        if (l.type == 'unpaid') {
          if (!attended.contains(date)) {
            final double cur = unpaid[date] ?? 0;
            unpaid[date] = weight > cur ? weight : cur;
          }
        } else {
          paid.add(date);
        }
      }
      covered.add(date);
      d = d.add(const Duration(days: 1));
    }
  }
  for (final String d in paid) {
    unpaid.remove(d);
  }
  return LeaveEffect(unpaid.values.fold<double>(0, (double a, double b) => a + b), covered);
}

/// قسط السلفة/القرض الشهري = min(المتبقي، ceil(المبلغ ÷ عدد الأقساط)).
Minor loanInstallment(Minor amount, Minor remaining, int installments) {
  final int n = installments < 1 ? 1 : installments;
  final Minor per = (amount / n).ceil();
  return remaining < per ? remaining : per;
}
