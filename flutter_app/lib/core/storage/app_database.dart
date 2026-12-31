import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3_flutter_libs/sqlite3_flutter_libs.dart';

import 'package:sahla/core/logic/sync.dart';

part 'app_database.g.dart';

/// قيم بسيطة (معرّف الجهاز، الوردية، عدّادات الفواتير، كاش العملاء…) — بديل مخزن `kv` في IndexedDB.
@DataClassName('KvRow')
class KvEntries extends Table {
  TextColumn get k => text()();
  TextColumn get v => text()();

  @override
  Set<Column<Object>> get primaryKey => <Column<Object>>{k};
}

/// طابور الإرسال (Outbox) — بديل مخزن `outbox`.
@DataClassName('OutboxRow')
class OutboxEntries extends Table {
  TextColumn get id => text()();
  TextColumn get target => text()();
  TextColumn get op => text()();
  TextColumn get payload => text()();
  IntColumn get createdAt => integer()();
  IntColumn get tries => integer().withDefault(const Constant<int>(0))();
  TextColumn get lastError => text().nullable()();

  @override
  Set<Column<Object>> get primaryKey => <Column<Object>>{id};
}

/// كاش المنتجات للعمل بدون إنترنت — بديل مخزن `products` (الصف JSON كامل).
@DataClassName('ProductRow')
class LocalProducts extends Table {
  TextColumn get id => text()();
  TextColumn get json => text()();
  IntColumn get updatedAt => integer().withDefault(const Constant<int>(0))();

  @override
  Set<Column<Object>> get primaryKey => <Column<Object>>{id};
}

@DriftDatabase(tables: <Type>[KvEntries, OutboxEntries, LocalProducts])
class AppDatabase extends _$AppDatabase {
  AppDatabase([QueryExecutor? executor]) : super(executor ?? _openOnDisk());

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (Migrator m) => m.createAll(),
        beforeOpen: (OpeningDetails d) async {
          await customStatement('PRAGMA foreign_keys = ON');
          await customStatement('PRAGMA journal_mode = WAL');
        },
      );

  // ---------------------------------------------------------------- kv
  Future<String?> kvGet(String key) =>
      (select(kvEntries)..where(($KvEntriesTable t) => t.k.equals(key))).map((KvRow r) => r.v).getSingleOrNull();

  Future<void> kvSet(String key, String value) =>
      into(kvEntries).insertOnConflictUpdate(KvEntriesCompanion.insert(k: key, v: value));

  Future<void> kvRemove(String key) =>
      (delete(kvEntries)..where(($KvEntriesTable t) => t.k.equals(key))).go();

  /// كل القيم اللي مفتاحها يبدأ بـ prefix (مثلاً `inv:` و`rcpt:` لفواتير الجهاز).
  Future<List<({String k, String v})>> kvPrefix(String prefix) async {
    final rows = await (select(kvEntries)..where(($KvEntriesTable t) => t.k.like('$prefix%'))).get();
    return rows.map((KvRow r) => (k: r.k, v: r.v)).toList();
  }

  // ---------------------------------------------------------------- outbox
  OutboxItem _toItem(OutboxRow r) => OutboxItem(
        id: r.id,
        table: r.target,
        op: r.op == 'upsert' ? OutboxOp.upsert : OutboxOp.insert,
        payload: (jsonDecode(r.payload) as Map<dynamic, dynamic>).cast<String, dynamic>(),
        createdAt: r.createdAt,
        tries: r.tries,
        lastError: r.lastError,
      );

  /// الطابور بترتيب الإنشاء (الفاتورة قبل بنودها).
  Future<List<OutboxItem>> outboxItems() async {
    final rows = await (select(outboxEntries)
          ..orderBy(<OrderClauseGenerator<$OutboxEntriesTable>>[($OutboxEntriesTable t) => OrderingTerm.asc(t.createdAt)]))
        .get();
    return rows.map(_toItem).toList();
  }

  /// بيضيف لو مش موجود (idempotent بالـ id) — زي addOutbox في الويب.
  Future<void> addOutbox(OutboxItem it) => into(outboxEntries).insert(
        OutboxEntriesCompanion.insert(
          id: it.id,
          target: it.table,
          op: it.op.name,
          payload: jsonEncode(it.payload),
          createdAt: it.createdAt,
        ),
        mode: InsertMode.insertOrIgnore,
      );

  Future<void> updateOutbox(OutboxItem it) =>
      (update(outboxEntries)..where(($OutboxEntriesTable t) => t.id.equals(it.id))).write(
        OutboxEntriesCompanion(tries: Value<int>(it.tries), lastError: Value<String?>(it.lastError)),
      );

  Future<void> deleteOutbox(String id) =>
      (delete(outboxEntries)..where(($OutboxEntriesTable t) => t.id.equals(id))).go();

  Stream<int> watchOutboxCount() {
    final c = countAll();
    return (selectOnly(outboxEntries)..addColumns(<Expression<Object>>[c])).map((TypedResult r) => r.read(c) ?? 0).watchSingle();
  }

  // ---------------------------------------------------------------- products cache
  Future<void> putProducts(Iterable<({String id, String json, int updatedAt})> items) => batch((Batch b) {
        b.insertAllOnConflictUpdate(
          localProducts,
          items.map((({String id, String json, int updatedAt}) x) =>
              LocalProductsCompanion.insert(id: x.id, json: x.json, updatedAt: Value<int>(x.updatedAt))),
        );
      });

  Future<List<Map<String, dynamic>>> allProducts() async {
    final rows = await select(localProducts).get();
    return rows.map((ProductRow r) => (jsonDecode(r.json) as Map<dynamic, dynamic>).cast<String, dynamic>()).toList();
  }

  Future<void> clearProducts() => delete(localProducts).go();
}

LazyDatabase _openOnDisk() => LazyDatabase(() async {
      final dir = await getApplicationSupportDirectory();
      final file = File(p.join(dir.path, 'sahla.sqlite'));
      await applyWorkaroundToOpenSqlite3OnOldAndroidVersions();
      return NativeDatabase.createInBackground(file);
    });
