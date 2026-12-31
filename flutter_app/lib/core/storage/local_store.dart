import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import 'package:sahla/core/logic/sync.dart';
import 'package:sahla/core/storage/app_database.dart';

/// واجهة التخزين المحلي (مطابقة لـ src/ui/store.ts و db.ts): معرّف الجهاز، تسلسل الفواتير، الوردية، كاش العملاء، الطابور.
class LocalStore {
  LocalStore(this.db);
  final AppDatabase db;

  Future<T?> _get<T>(String k) async {
    final raw = await db.kvGet(k);
    if (raw == null) return null;
    try {
      return jsonDecode(raw) as T;
    } catch (_) {
      return null;
    }
  }

  Future<void> _set(String k, Object? v) => db.kvSet(k, jsonEncode(v));

  /// معرّف جهاز ثابت (D + 4 خانات) بيدخل في رقم كل فاتورة.
  Future<String> deviceId() async {
    var d = await _get<String>('device');
    if (d == null) {
      d = 'D${const Uuid().v4().substring(0, 4).toUpperCase()}';
      await _set('device', d);
    }
    return d;
  }

  Future<int> nextSeq(String shiftId) async {
    final k = 'seq:$shiftId';
    final n = ((await _get<int>(k)) ?? 0) + 1;
    await _set(k, n);
    return n;
  }

  Future<Map<String, dynamic>?> getShift() async {
    final m = await _get<Map<dynamic, dynamic>>('shift');
    return m?.cast<String, dynamic>();
  }

  Future<void> setShift(Map<String, dynamic>? shift) => shift == null ? db.kvRemove('shift') : _set('shift', shift);

  /// عملاء الكاشير (اسم + حد ائتمان + رصيد) عشان البيع الآجل يشتغل أوفلاين.
  Future<List<Map<String, dynamic>>> customers() async {
    final l = await _get<List<dynamic>>('customers');
    return (l ?? <dynamic>[]).map((dynamic e) => (e as Map<dynamic, dynamic>).cast<String, dynamic>()).toList();
  }

  Future<void> saveCustomers(List<Map<String, dynamic>> l) => _set('customers', l);

  /// قيمة JSON عامة بمفتاح (للفواتير المحلية `inv:`/`rcpt:` وإعدادات الأجهزة).
  Future<Map<String, dynamic>?> getMap(String k) async {
    final m = await _get<Map<dynamic, dynamic>>(k);
    return m?.cast<String, dynamic>();
  }

  Future<void> setMap(String k, Map<String, dynamic> v) => _set(k, v);

  Future<List<MapEntry<String, Map<String, dynamic>>>> mapsByPrefix(String prefix) async {
    final rows = await db.kvPrefix(prefix);
    final out = <MapEntry<String, Map<String, dynamic>>>[];
    for (final r in rows) {
      try {
        out.add(MapEntry<String, Map<String, dynamic>>(r.k, (jsonDecode(r.v) as Map<dynamic, dynamic>).cast<String, dynamic>()));
      } catch (_) {}
    }
    return out;
  }

  /// عدد الورديات اللي اتفتحت على الجهاز (لرقم الوردية في الفاتورة).
  Future<int> shiftCount() async => (await db.kvPrefix('seq:')).length;

  // ------------------------------------------------------------ outbox
  Future<int> pendingCount() async => (await db.outboxItems()).length;

  Future<void> addOutbox({
    required String id,
    required String table,
    required Map<String, dynamic> payload,
    OutboxOp op = OutboxOp.insert,
  }) =>
      db.addOutbox(OutboxItem(
        id: id,
        table: table,
        op: op,
        payload: payload,
        createdAt: DateTime.now().millisecondsSinceEpoch,
      ));
}

final Provider<AppDatabase> appDatabaseProvider = Provider<AppDatabase>((Ref ref) {
  final db = AppDatabase();
  ref.onDispose(db.close);
  return db;
});

final Provider<LocalStore> localStoreProvider =
    Provider<LocalStore>((Ref ref) => LocalStore(ref.watch(appDatabaseProvider)));

/// عدد العمليات اللي مستنية المزامنة (للشارة في الواجهة).
final StreamProvider<int> pendingSyncCountProvider =
    StreamProvider<int>((Ref ref) => ref.watch(appDatabaseProvider).watchOutboxCount());
