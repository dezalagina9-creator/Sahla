// طابور المزامنة (Outbox). كل عملية ليها UUID ثابت → لو اتبعتت مرتين السيرفر يتجاهل التكرار (idempotent).
// مطابق لـ src/core/sync.ts.
import 'dart:math' as math;

enum OutboxOp { insert, upsert }

class OutboxItem {
  const OutboxItem({
    required this.id,
    required this.table,
    required this.op,
    required this.payload,
    required this.createdAt,
    this.tries = 0,
    this.lastError,
  });

  final String id;
  final String table;
  final OutboxOp op;
  final Map<String, dynamic> payload;
  final int createdAt;
  final int tries;
  final String? lastError;

  OutboxItem failed(String error) => OutboxItem(
        id: id,
        table: table,
        op: op,
        payload: payload,
        createdAt: createdAt,
        tries: tries + 1,
        lastError: error,
      );
}

List<OutboxItem> enqueue(List<OutboxItem> q, OutboxItem item) =>
    q.any((OutboxItem x) => x.id == item.id) ? q : <OutboxItem>[...q, item];

class FlushResult {
  const FlushResult(this.rest, this.sent, [this.failed]);
  final List<OutboxItem> rest;
  final int sent;
  final String? failed;
}

/// بيبعت بالترتيب. لو فشل واحد بيوقف (عشان الترتيب يفضل سليم: الفاتورة قبل بنودها)، ويعدّ المحاولة.
Future<FlushResult> flush(List<OutboxItem> q, Future<void> Function(OutboxItem) send) async {
  final rest = List<OutboxItem>.of(q);
  var sent = 0;
  while (rest.isNotEmpty) {
    final it = rest.first;
    try {
      await send(it);
      rest.removeAt(0);
      sent++;
    } catch (e) {
      final msg = e.toString().replaceFirst('Exception: ', '');
      rest[0] = it.failed(msg);
      return FlushResult(rest, sent, msg);
    }
  }
  return FlushResult(rest, sent);
}

/// انتظار قبل إعادة المحاولة: 1ث، 2ث، 4ث… بحد أقصى 60ث.
int backoffMs(int tries) => math.min(60000, 1000 * (1 << math.min(tries, 6)));

/// بيانات رئيسية (منتجات/أسعار): آخر تعديل يكسب (LWW). (updatedAt للأحدث أو المساوي يكسب الريموت لأنه بييجي تاني.)
List<T> mergeLww<T>(List<T> local, List<T> remote, {required String Function(T) idOf, required int Function(T) updatedAtOf}) {
  final m = <String, T>{};
  for (final r in <T>[...local, ...remote]) {
    final c = m[idOf(r)];
    if (c == null || updatedAtOf(r) >= updatedAtOf(c)) m[idOf(r)] = r;
  }
  return m.values.toList();
}

/// مفتاح فاتورة غير قابل للتكرار بين الأجهزة: جهاز-وردية-تسلسل.
String invoiceNo(String device, int shiftSeq, int seq) =>
    '$device-${shiftSeq.toString().padLeft(4, '0')}-${seq.toString().padLeft(5, '0')}';
