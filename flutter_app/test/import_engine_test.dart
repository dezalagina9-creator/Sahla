import 'package:flutter_test/flutter_test.dart';
import 'package:sahla/core/logic/import_engine.dart';

void main() {
  test('تطبيع النص العربي', () {
    expect(normalizeText('  أَحمد  مُحمّد '), normalizeText('احمد محمد'));
    expect(normalizeText('٠١٠'), '010');
    expect(normalizeText('مدرسة'), normalizeText('مدرسه'));
  });

  test('الأرقام والتواريخ والتليفونات', () {
    expect(parseNumber('١٬٢٣٤٫٥'), 1234.5);
    expect(parseNumber('1,234.5'), 1234.5);
    expect(parseNumber('12,5'), 12.5);
    expect(parseNumber('abc'), isNull);
    expect(parseDate('31/12/2026'), '2026-12-31');
    expect(parseDate('2026-02-30'), isNull);
    expect(parseDate(46000), excelSerialToIso(46000));
    expect(excelSerialToIso(25569), '1970-01-01');
    expect(normPhoneCell(1001234567), '01001234567'); // إكسل أكل الصفر
    expect(normPhoneCell('+20 100 123 4567'), '+201001234567');
    expect(normPhoneCell('1.2e+10'), isNull);
    expect(normPhoneCell(''), '');
  });

  test('مطابقة الأعمدة بالاسم وصف المثال', () {
    final List<List<Object?>> d = <List<Object?>>[
      <Object?>['المرتب', 'اسم الموظف', 'عمود زيادة'],
      <Object?>[6500, 'أحمد محمد علي', 'x'], // مش المثال الكامل
      <Object?>[5000, 'سارة', 'y'],
    ];
    final ImportResult r = validateImport(d, employeesSchema);
    expect(r.missingColumns, isEmpty);
    expect(r.ignoredColumns, <String>['عمود زيادة']);
    expect(r.total, 2);
    expect(r.valid, 2);
    expect(r.rows[0].values['salary'], 6500);
  });

  test('أعمدة ناقصة وأخطاء وتكرار', () {
    expect(validateImport(<List<Object?>>[<Object?>['الاسم']], employeesSchema).missingColumns, <String>['الراتب']);
    final ImportResult r = validateImport(<List<Object?>>[
      <Object?>['الاسم', 'الراتب', 'رقم البصمة'],
      <Object?>['أ', 'abc', '101'],
      <Object?>['ب', 100, '101'],
      <Object?>['ج', 100, '102'],
    ], employeesSchema, <String, Set<String>>{'fingerprint_pin': <String>{'102'}});
    expect(r.rows[0].errors.length, 1);
    expect(r.rows[1].errors.length, 1); // بصمة مكررة في الملف
    expect(r.rows[2].errors.length, 1); // موجودة قبل كده
    expect(r.valid, 0);
  });

  test('تقسيم على دفعات', () {
    expect(chunk<int>(<int>[1, 2, 3, 4, 5], 2), <List<int>>[<int>[1, 2], <int>[3, 4], <int>[5]]);
  });

  test('تعداد النوع', () {
    final ImportResult r = validateImport(<List<Object?>>[
      <Object?>['النوع', 'الرصيد'],
      <Object?>['مورد', '١٥٠٠'],
      <Object?>['غلط', 5],
    ], openingBalancesSchema);
    expect(r.rows[0].values['kind'], 'supplier');
    expect(r.rows[0].values['balance'], 1500);
    expect(r.rows[1].errors.length, 1);
  });

  test('CSV', () {
    final List<List<Object?>> r = parseCsv('الاسم;الراتب\n"أحمد; علي";5000\n"س ""ب""";1\n');
    expect(r.length, 3);
    expect(r[1][0], 'أحمد; علي');
    expect(r[2][0], 'س "ب"');
    expect(parseCsv('a,b\r\nc,d').length, 2);
    expect(templateCsv(employeesSchema).split('\n').length, 2);
  });
}
