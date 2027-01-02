import 'package:flutter_test/flutter_test.dart';
import 'package:sahla/core/logic/attendance.dart';

void main() {
  test('تطبيع الوقت', () {
    expect(normTs('2026-3-5T8:05'), '2026-03-05 08:05:00');
    expect(normTs('5/3/2026 17:30:10'), '2026-03-05 17:30:10');
    expect(normTs('xx'), isNull);
  });

  test('ملف البصمة', () {
    final List<Punch> p = parseLogFile('\ufeff101,2026-03-05 08:00:00\n102;5/3/2026 09:00\n101,2026-03-05,17:00:00\nbad');
    expect(p.length, 3);
    expect(p[1].ts, '2026-03-05 09:00:00');
    expect(p[2].ts, '2026-03-05 17:00:00');
  });

  test('حضور وانصراف', () {
    final List<DayPunch> d = dailyPunches(<String>['2026-03-05 08:00:00', '2026-03-05 17:00:00', '2026-03-06 08:00:00', '2026-03-05 08:00:00']);
    expect(d.length, 2);
    expect(d[0].outTime, '17:00');
    expect(d[1].outTime, isNull);
  });

  test('يوم الأسبوع والغياب', () {
    expect(weekdayOf('2026-03-06'), 5); // جمعة
    final MonthStats s = monthStats(2026, 3, <int>[5], <String>[], <String>{'2026-03-01', '2026-03-02'}, '2026-03-05');
    expect(s.scheduledDays, 27); // 31 يوم − 4 جمعات
    expect(s.presentDays, 2);
    expect(s.absent.map((AbsentDay a) => a.date).toList(), <String>['2026-03-03', '2026-03-04', '2026-03-05']);
  });

  test('الراتب', () {
    final MonthStats s = monthStats(2026, 3, <int>[5], <String>[], <String>{'2026-03-01'}, '2026-03-03');
    final Payslip p = payroll(300000, s, SalaryBasis.thirty, bonus: 5000, otherDeduction: 1000);
    expect(p.dailyRate, 10000);
    expect(p.absentDays, 2);
    expect(p.deduction, 20000);
    expect(p.net, 284000);
  });

  test('الإجازات والأقساط', () {
    final LeaveEffect e = leaveEffect(<LeaveReq>[const LeaveReq(type: 'unpaid', start: '2026-03-02', end: '2026-03-04', days: 3)], 2026, 3, <int>[5], <String>[], <String>{'2026-03-03'});
    expect(e.unpaidDays, 2); // 3 مارس حضر فيه
    expect(loanInstallment(100000, 100000, 3), 33334);
    expect(loanInstallment(100000, 20000, 3), 20000);
  });
}
