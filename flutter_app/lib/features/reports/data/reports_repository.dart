import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:sahla/core/network/supabase_service.dart';
import 'package:sahla/features/accounting/data/finance_repository.dart';

enum ReportKind {
  sales('cx_sales_report', 'rep_sales', true),
  returns('cx_returns_report', 'rep_returns', true),
  damage('cx_damage_report', 'rep_damage', true),
  destroy('cx_destroy_report', 'rep_damage', true),
  stock('cx_stock_report', 'rep_stock', false),
  shifts('cx_shifts_report', 'rep_shifts', true);

  const ReportKind(this.rpc, this.screen, this.ranged);
  final String rpc;
  final String screen;
  final bool ranged;
}

/// تقارير التشغيل (مبيعات/مرتجعات/هالك/إعدام/مخزون/ورديات). النطاق بيتحدد من السيرفر حسب صلاحيات المستخدم (RLS).
class ReportsRepository {
  ReportsRepository([SupabaseClient? client]) : _client = client;
  final SupabaseClient? _client;
  SupabaseClient get _s => _client ?? SupabaseService.client;

  /// from/to بصيغة yyyy-MM-dd؛ النهاية شاملة (بنضيف يوم زي الويب).
  Future<List<Map<String, dynamic>>> run(ReportKind kind, {required String from, required String to}) async {
    try {
      final params = kind.ranged
          ? <String, dynamic>{
              'p_from': '${from}T00:00:00',
              'p_to': '${_nextDay(to)}T00:00:00',
            }
          : null;
      final r = await _s.rpc<dynamic>(kind.rpc, params: params);
      return ((r as List<dynamic>?) ?? <dynamic>[]).map((dynamic e) => (e as Map<dynamic, dynamic>).cast<String, dynamic>()).toList();
    } on PostgrestException catch (e) {
      throw FinanceException(e.message);
    }
  }

  static String _nextDay(String ymd) {
    final d = DateTime.parse(ymd).add(const Duration(days: 1));
    return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }
}

/// CSV بترميز UTF-8 مع BOM عشان Excel يقرأ العربي صح.
String rowsToCsv(List<Map<String, dynamic>> rows) {
  if (rows.isEmpty) return '';
  final h = rows.first.keys.toList();
  String cell(Object? v) => '"${'${v ?? ''}'.replaceAll('"', '""')}"';
  return '\u{FEFF}${<String>[h.join(','), ...rows.map((Map<String, dynamic> r) => h.map((String k) => cell(r[k])).join(','))].join('\n')}';
}

final Provider<ReportsRepository> reportsRepositoryProvider =
    Provider<ReportsRepository>((Ref ref) => ReportsRepository());
