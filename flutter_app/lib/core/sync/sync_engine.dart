import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:sahla/core/logic/sync.dart';
import 'package:sahla/core/network/supabase_service.dart';
import 'package:sahla/core/storage/app_database.dart';
import 'package:sahla/core/storage/local_store.dart';

class SyncReport {
  const SyncReport({required this.sent, required this.left, this.error});
  final int sent;
  final int left;
  final String? error;
}

/// محرك المزامنة: بيبعت الطابور بالترتيب لما النت يرجع، وبيعيد المحاولة بتأخير متصاعد.
/// كل عملية ليها UUID ثابت والسيرفر بيتجاهل التكرار، فالإرسال مرتين آمن.
class SyncEngine {
  SyncEngine(this._db, [SupabaseClient? client]) : _client = client;

  final AppDatabase _db;
  final SupabaseClient? _client;
  SupabaseClient get _s => _client ?? SupabaseService.client;

  StreamSubscription<List<ConnectivityResult>>? _net;
  Timer? _retry;
  bool _running = false;

  /// بيشغّل المراقبة: مزامنة فورية، وعند رجوع الاتصال، وكل دقيقة كحد أقصى لو في عمليات عالقة.
  void start() {
    unawaited(syncNow());
    _net = Connectivity().onConnectivityChanged.listen((List<ConnectivityResult> r) {
      if (!r.contains(ConnectivityResult.none)) unawaited(syncNow());
    });
  }

  void stop() {
    _retry?.cancel();
    unawaited(_net?.cancel());
  }

  Future<void> _send(OutboxItem it) async {
    try {
      switch (it.table) {
        case 'sale':
          await _s.rpc<dynamic>('cx_post_sale', params: <String, dynamic>{'p': it.payload});
        case 'customer':
          await _s.from('customers').upsert(it.payload, onConflict: 'id', ignoreDuplicates: true);
        case 'shift_open':
          await _s.from('shifts').upsert(it.payload, onConflict: 'id', ignoreDuplicates: true);
        case 'shift_close':
          final rest = Map<String, dynamic>.of(it.payload);
          final id = rest.remove('id');
          await _s.from('shifts').update(rest).eq('id', id as Object);
        default:
          // جدول مجهول: ما نبعتش ونرمي خطأ واضح بدل ما نحذف بيانات
          throw Exception('unknown outbox table: ${it.table}');
      }
    } on PostgrestException catch (e) {
      throw Exception(e.message);
    }
  }

  Future<SyncReport> syncNow() async {
    if (_running) return SyncReport(sent: 0, left: await _db.outboxItems().then((List<OutboxItem> l) => l.length));
    _running = true;
    try {
      final q = await _db.outboxItems();
      final r = await flush(q, _send);
      for (final it in q.take(r.sent)) {
        await _db.deleteOutbox(it.id);
      }
      if (r.failed != null && r.rest.isNotEmpty) {
        await _db.updateOutbox(r.rest.first);
        _retry?.cancel();
        _retry = Timer(Duration(milliseconds: backoffMs(r.rest.first.tries)), () => unawaited(syncNow()));
      }
      return SyncReport(sent: r.sent, left: r.rest.length, error: r.failed);
    } finally {
      _running = false;
    }
  }
}

final Provider<SyncEngine> syncEngineProvider = Provider<SyncEngine>((Ref ref) {
  final e = SyncEngine(ref.watch(appDatabaseProvider));
  ref.onDispose(e.stop);
  return e;
});
