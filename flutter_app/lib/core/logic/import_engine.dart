// استيراد إكسل/CSV: منطق نقي — المطابقة بأسماء الأعمدة والتحقق قبل الحفظ (مطابق لـ src/core/import.ts وimportSchemas.ts).

enum FieldType { text, number, integer, phone, code, date, enumeration, boolean }

class EnumOption {
  const EnumOption(this.value, this.labels);
  final String value;
  final List<String> labels;
}

class ImportField {
  const ImportField(this.key, this.header, this.type, {this.aliases = const <String>[], this.required = false, this.example = '', this.options = const <EnumOption>[], this.min, this.unique = false});
  final String key, header;
  final FieldType type;
  final List<String> aliases;
  final bool required, unique;
  final Object example;
  final List<EnumOption> options;
  final num? min;
  List<String> get names => <String>[header, ...aliases, key];
}

class ImportSchema {
  const ImportSchema(this.id, this.title, this.fields);
  final String id, title;
  final List<ImportField> fields;
}

class ParsedRow {
  ParsedRow(this.line, this.values, this.errors);
  final int line;
  final Map<String, Object?> values;
  final List<String> errors;
}

class ImportResult {
  const ImportResult(this.rows, this.missingColumns, this.ignoredColumns);
  final List<ParsedRow> rows;
  final List<String> missingColumns, ignoredColumns;
  int get total => rows.length;
  int get invalid => rows.where((ParsedRow r) => r.errors.isNotEmpty).length;
  int get valid => total - invalid;
  List<Map<String, Object?>> get validRows => rows.where((ParsedRow r) => r.errors.isEmpty).map((ParsedRow r) => r.values).toList();
}

const String _ar = '٠١٢٣٤٥٦٧٨٩', _fa = '۰۱۲۳۴۵۶۷۸۹';

String westernDigits(String s) {
  final StringBuffer b = StringBuffer();
  for (final int r in s.runes) {
    final String ch = String.fromCharCode(r);
    final int a = _ar.indexOf(ch), f = _fa.indexOf(ch);
    b.write(a >= 0 ? '$a' : (f >= 0 ? '$f' : ch));
  }
  return b.toString();
}

/// توحيد النص العربي للمقارنة.
String normalizeText(Object? v) {
  String s = westernDigits('${v ?? ''}').toLowerCase();
  s = s.replaceAll(RegExp('[\u064B-\u065F\u0670\u0640]'), '').replaceAll(RegExp('[أإآٱ]'), 'ا').replaceAll('ة', 'ه').replaceAll('ى', 'ي').replaceAll('ئ', 'ي').replaceAll('ؤ', 'و');
  s = s.replaceAll(RegExp(r'''[()\[\]{}*:؛؟?!.,،_\-/\\|"'`~]'''), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  return s;
}

bool _isEmpty(Object? c) => c == null || (c is String && c.trim().isEmpty);
final RegExp _sci = RegExp(r'^[+-]?\d+(\.\d+)?e[+-]?\d+$', caseSensitive: false);
String _bigNum(num n) => n == n.truncateToDouble() ? BigInt.from(n).toString() : '$n';

double? parseNumber(Object? c) {
  if (c is num) return c.isFinite ? c.toDouble() : null;
  if (c is! String) return null;
  String s = westernDigits(c).replaceAll(RegExp('[٬\\s\u00A0]'), '').replaceAll('٫', '.');
  if (s.isEmpty) return null;
  if (RegExp(r'^\d{1,3}(,\d{3})+(\.\d+)?$').hasMatch(s)) {
    s = s.replaceAll(',', '');
  } else if (RegExp(r'^\d+,\d{1,2}$').hasMatch(s)) {
    s = s.replaceFirst(',', '.');
  }
  return RegExp(r'^[+-]?\d+(\.\d+)?$').hasMatch(s) ? double.parse(s) : null;
}

String excelSerialToIso(num n) => DateTime.fromMillisecondsSinceEpoch(((n - 25569) * 86400000).round(), isUtc: true).toIso8601String().substring(0, 10);

String? parseDate(Object? c) {
  if (c is num) return c > 20000 && c < 80000 ? excelSerialToIso(c) : null;
  if (c is! String) return null;
  final String s = westernDigits(c.trim());
  int y, mo, d;
  RegExpMatch? m = RegExp(r'^(\d{4})[-/.](\d{1,2})[-/.](\d{1,2})$').firstMatch(s);
  if (m != null) {
    y = int.parse(m[1]!);
    mo = int.parse(m[2]!);
    d = int.parse(m[3]!);
  } else {
    m = RegExp(r'^(\d{1,2})[-/.](\d{1,2})[-/.](\d{4})$').firstMatch(s);
    if (m == null) return null;
    d = int.parse(m[1]!);
    mo = int.parse(m[2]!);
    y = int.parse(m[3]!);
  }
  final DateTime dt = DateTime.utc(y, mo, d);
  return dt.year == y && dt.month == mo && dt.day == d ? dt.toIso8601String().substring(0, 10) : null;
}

/// '' لو فاضي، null لو غلط.
String? normPhoneCell(Object? c) {
  if (_isEmpty(c)) return '';
  final bool isNum = c is num;
  String s = isNum ? _bigNum(c) : westernDigits('$c').trim();
  if (_sci.hasMatch(s)) return null;
  s = s.replaceAll(RegExp(r'[\s\-().]'), '');
  if (!RegExp(r'^\+?\d{6,15}$').hasMatch(s)) return null;
  if (isNum && RegExp(r'^1\d{9}$').hasMatch(s)) s = '0$s';
  return s;
}

bool? _parseBool(Object? c) {
  if (c is bool) return c;
  if (c is num) return c == 1 ? true : (c == 0 ? false : null);
  final String s = normalizeText(c);
  if (<String>['نعم', 'ايوه', 'اه', 'yes', 'y', 'true', '1'].contains(s)) return true;
  if (<String>['لا', 'no', 'n', 'false', '0'].contains(s)) return false;
  return null;
}

class _Cell {
  const _Cell({this.v, this.err});
  final Object? v;
  final String? err;
}

_Cell _parseCell(Object? c, ImportField f) {
  if (_isEmpty(c)) {
    const Set<FieldType> textual = <FieldType>{FieldType.text, FieldType.code, FieldType.phone, FieldType.enumeration, FieldType.date};
    return _Cell(v: textual.contains(f.type) ? '' : null);
  }
  switch (f.type) {
    case FieldType.text:
      return _Cell(v: '$c'.trim());
    case FieldType.code:
      final String s = c is num ? _bigNum(c) : westernDigits('$c').trim();
      return _sci.hasMatch(s) ? _Cell(err: '«${f.header}» جه بصيغة علمية ($s). صيّغ العمود كنص في الإكسل') : _Cell(v: s);
    case FieldType.phone:
      final String? p = normPhoneCell(c);
      return p == null ? _Cell(err: '«${f.header}» مش رقم تليفون صحيح') : _Cell(v: p);
    case FieldType.number:
    case FieldType.integer:
      final double? n = parseNumber(c);
      if (n == null) return _Cell(err: '«${f.header}» لازم يكون رقم');
      if (f.type == FieldType.integer && n != n.truncateToDouble()) return _Cell(err: '«${f.header}» لازم يكون رقم صحيح');
      if (f.min != null && n < f.min!) return _Cell(err: '«${f.header}» لازم يكون ${f.min} أو أكتر');
      return _Cell(v: n);
    case FieldType.date:
      final String? d = parseDate(c);
      return d == null ? _Cell(err: '«${f.header}» تاريخ غير صحيح (اكتبه مثل 2026-12-31)') : _Cell(v: d);
    case FieldType.boolean:
      final bool? b = _parseBool(c);
      return b == null ? _Cell(err: '«${f.header}» اكتب نعم أو لا') : _Cell(v: b);
    case FieldType.enumeration:
      final String s = normalizeText(c);
      for (final EnumOption o in f.options) {
        if (normalizeText(o.value) == s || o.labels.any((String l) => normalizeText(l) == s)) return _Cell(v: o.value);
      }
      return _Cell(err: '«${f.header}» قيمة غير معروفة (المسموح: ${f.options.map((EnumOption x) => x.labels.first).join('، ')})');
  }
}

/// مطابقة صف العناوين بالحقول بالاسم (مش بالترتيب).
({Map<String, int> map, List<ImportField> missing, List<String> ignored}) mapHeaders(List<Object?> headerRow, ImportSchema schema) {
  final List<String> norm = headerRow.map(normalizeText).toList();
  final Map<String, int> map = <String, int>{};
  final Set<int> used = <int>{};
  for (final ImportField f in schema.fields) {
    final List<String> names = f.names.map(normalizeText).toList();
    final int i = List<int>.generate(norm.length, (int k) => k).firstWhere((int k) => norm[k].isNotEmpty && !used.contains(k) && names.contains(norm[k]), orElse: () => -1);
    if (i >= 0) {
      map[f.key] = i;
      used.add(i);
    }
  }
  final List<ImportField> missing = schema.fields.where((ImportField f) => f.required && !map.containsKey(f.key)).toList();
  final List<String> ignored = <String>[for (int i = 0; i < headerRow.length; i++) if ('${headerRow[i] ?? ''}'.trim().isNotEmpty && !used.contains(i)) '${headerRow[i]}'.trim()];
  return (map: map, missing: missing, ignored: ignored);
}

List<List<Object>> templateRows(ImportSchema s) => <List<Object>>[s.fields.map((ImportField f) => f.header).toList(), s.fields.map((ImportField f) => f.example).toList()];

/// data = صفوف (أول صف فيه بيانات = العناوين). existing = قيم موجودة فعلاً للحقول unique.
ImportResult validateImport(List<List<Object?>> data, ImportSchema schema, [Map<String, Set<String>> existing = const <String, Set<String>>{}]) {
  final int h = data.indexWhere((List<Object?> r) => r.any((Object? c) => !_isEmpty(c)));
  if (h < 0) return const ImportResult(<ParsedRow>[], <String>[], <String>[]);
  final ({Map<String, int> map, List<ImportField> missing, List<String> ignored}) mh = mapHeaders(data[h], schema);
  if (mh.missing.isNotEmpty) return ImportResult(const <ParsedRow>[], mh.missing.map((ImportField f) => f.header).toList(), mh.ignored);
  final List<String> exNorm = schema.fields.map((ImportField f) => normalizeText(f.example)).toList();
  final Map<String, Map<String, int>> seen = <String, Map<String, int>>{};
  final List<ParsedRow> rows = <ParsedRow>[];
  for (int i = h + 1; i < data.length; i++) {
    final List<Object?> raw = data[i];
    if (raw.every(_isEmpty)) continue;
    final List<Object?> cells = schema.fields.map((ImportField f) => mh.map.containsKey(f.key) && mh.map[f.key]! < raw.length ? raw[mh.map[f.key]!] : null).toList();
    bool sameAsExample = i == h + 1;
    for (int k = 0; k < cells.length && sameAsExample; k++) {
      if (normalizeText(cells[k]) != exNorm[k]) sameAsExample = false;
    }
    if (sameAsExample) continue; // صف المثال في النموذج
    final Map<String, Object?> values = <String, Object?>{};
    final List<String> errors = <String>[];
    for (int k = 0; k < schema.fields.length; k++) {
      final ImportField f = schema.fields[k];
      final _Cell r = _parseCell(cells[k], f);
      if (r.err != null) {
        errors.add(r.err!);
        continue;
      }
      values[f.key] = r.v;
      if (f.required && (r.v == '' || r.v == null)) errors.add('«${f.header}» مطلوب');
      if (f.unique && r.v is String && r.v != '') {
        final String key = normalizeText(r.v);
        final Map<String, int> m = seen.putIfAbsent(f.key, () => <String, int>{});
        if (m.containsKey(key)) {
          errors.add('«${f.header}» مكرر في الملف (سطر ${m[key]})');
        } else {
          m[key] = i + 1;
        }
        if (existing[f.key]?.contains('${r.v}') ?? false) errors.add('«${f.header}» موجود قبل كده في البرنامج');
      }
    }
    rows.add(ParsedRow(i + 1, values, errors));
  }
  return ImportResult(rows, const <String>[], mh.ignored);
}

List<List<T>> chunk<T>(List<T> a, int n) => <List<T>>[for (int i = 0; i < a.length; i += n) a.sublist(i, i + n > a.length ? a.length : i + n)];

// ------------------------------------------------------------------ النماذج الجاهزة
const ImportSchema productsSchema = ImportSchema('products', 'الأصناف والمخزن', <ImportField>[
  ImportField('name', 'الصنف', FieldType.text, aliases: <String>['اسم الصنف', 'المنتج', 'product', 'name', 'item'], required: true, example: 'لبن كامل الدسم 1 لتر'),
  ImportField('barcode', 'الباركود', FieldType.code, aliases: <String>['كود الصنف', 'barcode', 'ean'], required: true, unique: true, example: '6221031000014'),
  ImportField('sku', 'كود داخلي', FieldType.code, aliases: <String>['sku', 'الكود'], unique: true, example: 'MLK-001'),
  ImportField('cost', 'سعر الشراء', FieldType.number, aliases: <String>['التكلفة', 'cost'], min: 0, example: 38.5),
  ImportField('price', 'سعر البيع', FieldType.number, aliases: <String>['السعر', 'price'], required: true, min: 0, example: 45),
  ImportField('tax', 'الضريبة %', FieldType.number, aliases: <String>['نسبة الضريبة', 'tax'], min: 0, example: 14),
  ImportField('unit', 'الوحدة', FieldType.text, aliases: <String>['unit'], example: 'عبوة'),
  ImportField('qty', 'الكمية الافتتاحية', FieldType.number, aliases: <String>['الكمية', 'رصيد اول المدة', 'qty', 'quantity'], min: 0, example: 120),
]);

const ImportSchema employeesSchema = ImportSchema('employees', 'الموظفين', <ImportField>[
  ImportField('name', 'الاسم', FieldType.text, aliases: <String>['اسم الموظف', 'name'], required: true, example: 'أحمد محمد علي'),
  ImportField('code', 'كود الموظف', FieldType.code, aliases: <String>['الكود', 'code'], unique: true, example: 'E001'),
  ImportField('job_title', 'الوظيفة', FieldType.text, aliases: <String>['المسمى الوظيفي', 'job'], example: 'كاشير'),
  ImportField('phone', 'التليفون', FieldType.phone, aliases: <String>['الموبايل', 'رقم التليفون', 'رقم الموبايل', 'phone', 'mobile'], example: '01001234567'),
  ImportField('salary', 'الراتب', FieldType.number, aliases: <String>['المرتب', 'salary'], required: true, min: 0, example: 6500),
  ImportField('fingerprint_pin', 'رقم البصمة', FieldType.code, aliases: <String>['رقم الموظف على الجهاز', 'pin'], unique: true, example: '101'),
  ImportField('hire_date', 'تاريخ التعيين', FieldType.date, aliases: <String>['hire date'], example: '2026-01-15'),
]);

ImportSchema _party(bool customers) => ImportSchema(customers ? 'customers' : 'suppliers', customers ? 'العملاء' : 'الموردين', <ImportField>[
      ImportField('name', customers ? 'اسم العميل' : 'اسم المورد', FieldType.text, aliases: const <String>['الاسم', 'name'], required: true, example: customers ? 'سارة إبراهيم' : 'شركة النور للتوريدات'),
      const ImportField('phone', 'التليفون', FieldType.phone, aliases: <String>['الموبايل', 'رقم التليفون', 'phone', 'mobile'], unique: true, example: '01112345678'),
      const ImportField('address', 'العنوان', FieldType.text, aliases: <String>['address'], example: '15 شارع التحرير، القاهرة'),
      const ImportField('opening_balance', 'الرصيد الافتتاحي', FieldType.number, aliases: <String>['رصيد اول المدة', 'opening balance'], example: 0),
      const ImportField('notes', 'ملاحظات', FieldType.text, aliases: <String>['notes'], example: ''),
    ]);

final ImportSchema customersSchema = _party(true);
final ImportSchema suppliersSchema = _party(false);

const ImportSchema openingBalancesSchema = ImportSchema('opening_balances', 'الأرصدة الافتتاحية', <ImportField>[
  ImportField('kind', 'النوع', FieldType.enumeration, aliases: <String>['type'], required: true, options: <EnumOption>[EnumOption('customer', <String>['عميل', 'customer']), EnumOption('supplier', <String>['مورد', 'supplier'])], example: 'عميل'),
  ImportField('name', 'الاسم', FieldType.text, aliases: <String>['اسم العميل', 'اسم المورد', 'name'], example: 'سارة إبراهيم'),
  ImportField('phone', 'التليفون', FieldType.phone, aliases: <String>['الموبايل', 'phone'], example: '01112345678'),
  ImportField('balance', 'الرصيد الافتتاحي', FieldType.number, aliases: <String>['الرصيد', 'balance'], required: true, example: 1500),
]);

/// CSV بسيط: بيحدد الفاصل (, أو ; أو Tab) من أول سطر وبيدعم علامات التنصيص.
List<List<Object?>> parseCsv(String text) {
  final String t = text.startsWith('\ufeff') ? text.substring(1) : text;
  final String firstLine = t.split(RegExp(r'\r?\n')).firstWhere((String l) => l.trim().isNotEmpty, orElse: () => '');
  String sep = ',';
  int best = -1;
  for (final String s in <String>[',', ';', '\t']) {
    final int n = s.allMatches(firstLine).length;
    if (n > best) {
      best = n;
      sep = s;
    }
  }
  final List<List<Object?>> rows = <List<Object?>>[];
  List<Object?> row = <Object?>[];
  final StringBuffer cur = StringBuffer();
  bool q = false;
  for (int i = 0; i < t.length; i++) {
    final String c = t[i];
    if (q) {
      if (c == '"') {
        if (i + 1 < t.length && t[i + 1] == '"') {
          cur.write('"');
          i++;
        } else {
          q = false;
        }
      } else {
        cur.write(c);
      }
    } else if (c == '"') {
      q = true;
    } else if (c == sep) {
      row.add(cur.toString());
      cur.clear();
    } else if (c == '\n' || c == '\r') {
      if (c == '\r' && i + 1 < t.length && t[i + 1] == '\n') i++;
      row.add(cur.toString());
      cur.clear();
      rows.add(row);
      row = <Object?>[];
    } else {
      cur.write(c);
    }
  }
  if (cur.isNotEmpty || row.isNotEmpty) {
    row.add(cur.toString());
    rows.add(row);
  }
  return rows;
}

/// نموذج CSV للتنزيل/النسخ (عناوين + صف مثال).
String _csvCell(Object c) {
  final String t = c.toString().replaceAll('"', '""');
  return '"$t"';
}

String templateCsv(ImportSchema s) => templateRows(s).map((List<Object> r) => r.map(_csvCell).join(',')).join('\n');
