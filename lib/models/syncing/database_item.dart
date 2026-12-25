import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:fladder/models/items/chapters_model.dart';
import 'package:fladder/models/items/images_models.dart';
import 'package:fladder/models/items/item_shared_models.dart';
import 'package:fladder/models/items/media_segments_model.dart';
import 'package:fladder/models/items/media_streams_model.dart';
import 'package:fladder/models/items/trick_play_model.dart';
import 'package:fladder/models/syncing/sync_item.dart';
import 'package:fladder/providers/user_provider.dart';

part 'database_item.g.dart';

const _databseName = 'syncedDatabase';

@TableIndex(name: 'database_id', columns: {#userId, #id})
class DatabaseItems extends Table {
  TextColumn get userId => text().withLength(min: 1)();
  TextColumn get id => text().withLength(min: 1)();
  BoolColumn get syncing => boolean().withDefault(const Constant(false))();
  TextColumn get sortName => text().nullable()();
  TextColumn get parentId => text().nullable()();
  TextColumn get path => text().nullable()();
  IntColumn get fileSize => integer().nullable()();
  TextColumn get videoFileName => text().nullable()();
  TextColumn get trickPlayModel => text().nullable()();
  TextColumn get mediaSegments => text().nullable()();
  TextColumn get images => text().nullable()();
  TextColumn get chapters => text().nullable()();
  TextColumn get subtitles => text().nullable()();
  BoolColumn get unSyncedData => boolean().withDefault(const Constant(false))();
  TextColumn get userData => text().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {userId, id};
}

@DriftDatabase(tables: [DatabaseItems])
class AppDatabase extends _$AppDatabase {
  AppDatabase(this.ref, [QueryExecutor? executor]) : super(executor ?? _openConnection());

  final Ref ref;

  String get userId => ref.read(userProvider.select((value) => value?.id ?? ""));

  @override
  int get schemaVersion => 1;

  /// Not by deleting the file: it is open, which Windows refuses and Android answers by losing later downloads.
  Future<void> clearDatabase() => delete(databaseItems).go();

  Future<List<SyncedItem>> getNestedChildrenRecursive(String rootId) async {
    final currentUserId = userId;
    final allChildren = <SyncedItem>[];
    var currentLevelIds = {rootId};

    while (currentLevelIds.isNotEmpty) {
      final nextLevel = await managers.databaseItems
          .filter((f) => f.parentId.isIn(currentLevelIds) & f.userId.equals(currentUserId))
          .get();

      if (nextLevel.isEmpty) break;

      final syncedItems = nextLevel.map(databaseConverter).toList();
      allChildren.addAll(syncedItems);
      currentLevelIds = syncedItems.map((e) => e.id).toSet();
    }

    return allChildren;
  }

  /// Whether any profile has a download with this id. Unlike [getItem] this doesn't depend on who is signed in,
  /// so it is safe at startup before the user has loaded.
  Future<bool> hasItemForAnyUser(String id) async =>
      (await (select(databaseItems)..where((tbl) => tbl.id.equals(id))).get()).isNotEmpty;

  Selectable<SyncedItem> getItem(String id) =>
      (select(databaseItems)..where((tbl) => tbl.id.equals(id) & tbl.userId.equals(userId))).map(databaseConverter);

  /// The row is compared before it is read: any write to the table asks every open watcher again.
  Stream<SyncedItem?> watchItem(String id) =>
      (select(databaseItems)..where((tbl) => tbl.id.equals(id) & tbl.userId.equals(userId)))
          .watchSingleOrNull()
          .distinct()
          .map((row) => row == null ? null : databaseConverter(row));

  /// Items watched offline whose state the server doesn't have yet. Asked for after every write, so without their
  /// [SyncedItem.itemModel], which has to be read from their files.
  Selectable<SyncedItem> get getUnsyncedItems =>
      (select(databaseItems)..where((tbl) => tbl.userId.equals(userId) & tbl.unSyncedData.equals(true)))
          .map(_itemFromRow);

  /// The media file of every item (id -> path), without reading the items' own files.
  Future<Map<String, String>> getMediaPaths() async {
    final query = selectOnly(databaseItems)
      ..addColumns([databaseItems.id, databaseItems.path, databaseItems.videoFileName])
      ..where(databaseItems.userId.equals(userId));
    final paths = <String, String>{};
    for (final row in await query.get()) {
      final path = row.read(databaseItems.path);
      final name = row.read(databaseItems.videoFileName) ?? '';
      if (path != null && name.isNotEmpty) paths[row.read(databaseItems.id)!] = p.join(path, name);
    }
    return paths;
  }

  Selectable<SyncedItem> getParent(String id) =>
      (select(databaseItems)..where((tbl) => tbl.parentId.equals(id) & tbl.userId.equals(userId)))
          .map(databaseConverter);

  Selectable<SyncedItem> get getParentItems =>
      ((select(databaseItems)..where((tbl) => (tbl.parentId.isNull() & tbl.userId.equals(userId))))
            ..orderBy([(t) => OrderingTerm(expression: t.sortName)]))
          .map(databaseConverter);

  Selectable<SyncedItem> get getAllItems => ((select(databaseItems)..where((tbl) => tbl.userId.equals(userId)))
        ..orderBy([(t) => OrderingTerm(expression: t.sortName)]))
      .map(databaseConverter);

  /// Only the shows, movies and albums themselves: reading every episode as well is slow with many downloads.
  Selectable<SyncedItem> get getRootItems =>
      ((select(databaseItems)..where((tbl) => tbl.userId.equals(userId) & tbl.parentId.isNull()))
            ..orderBy([(t) => OrderingTerm(expression: t.sortName)]))
          .map(databaseConverter);

  /// The folder of every item (id -> path), without reading the items' own files.
  Future<Map<String, String>> getFolders() async {
    final query = selectOnly(databaseItems)
      ..addColumns([databaseItems.id, databaseItems.path])
      ..where(databaseItems.userId.equals(userId));
    return {for (final row in await query.get()) row.read(databaseItems.id)!: row.read(databaseItems.path) ?? ''};
  }

  Selectable<SyncedItem> getChildren(String parentId) =>
      ((select(databaseItems)..where((tbl) => (tbl.parentId.equals(parentId) & tbl.userId.equals(userId))))
            ..orderBy([(t) => OrderingTerm(expression: t.sortName)]))
          .map(databaseConverter);

  /// Work begun under another account is dropped: saved under this one, removing it here would delete their files.
  Future<int> insertItem(SyncedItem item) async {
    if (item.userId != userId) return 0;
    // Only whether it is there: reading the item itself would parse its files too.
    final exists = selectOnly(databaseItems)
      ..addColumns([databaseItems.id])
      ..where(databaseItems.id.equals(item.id) & databaseItems.userId.equals(userId));
    if (await exists.getSingleOrNull() != null) {
      return (update(databaseItems)..where((tbl) => tbl.id.equals(item.id) & tbl.userId.equals(userId)))
          .write(toDataBaseItem(item));
    } else {
      return into(databaseItems).insert(toDataBaseItem(item));
    }
  }

  /// Clears "syncing" left behind by a download that was interrupted (app closed, request failed);
  /// otherwise those items show "Syncing item details" forever.
  Future<int> clearStuckSyncing() => (update(databaseItems)..where((tbl) => tbl.syncing.equals(true)))
      .write(const DatabaseItemsCompanion(syncing: Value(false)));

  Future<void> insertMultipleEntries(List<SyncedItem> items) async {
    await batch((batch) {
      batch.insertAll(
        databaseItems,
        items.where((item) => item.userId == userId).map(toDataBaseItem),
        mode: InsertMode.insertOrReplace,
      );
    });
  }

  Future<void> deleteAllItems(List<SyncedItem> items) => deleteIds(items.map((e) => e.id));

  Future<void> deleteIds(Iterable<String> ids) async {
    await batch((batch) {
      batch.deleteWhere(databaseItems, (tbl) => tbl.id.isIn(ids) & tbl.userId.equals(userId));
    });
  }

  DatabaseItemsCompanion toDataBaseItem(SyncedItem item) {
    return DatabaseItemsCompanion(
      id: Value(item.id),
      parentId: Value(item.parentId),
      syncing: Value(item.syncing),
      userId: Value(userId),
      path: Value(item.path),
      fileSize: Value(item.fileSize),
      sortName: Value(item.sortName),
      videoFileName: Value(item.videoFileName),
      trickPlayModel: Value(item.fTrickPlayModel != null ? jsonEncode(item.fTrickPlayModel?.toJson()) : null),
      mediaSegments: Value(item.mediaSegments != null ? jsonEncode(item.mediaSegments?.toJson()) : null),
      images: Value(item.fImages != null ? jsonEncode(item.fImages?.toJson()) : null),
      chapters: Value(jsonEncode(item.fChapters.map((e) => e.toJson()).toList())),
      subtitles: Value(jsonEncode(item.subtitles.map((e) => e.toJson()).toList())),
      userData: Value(item.userData != null ? jsonEncode(item.userData?.toJson()) : null),
      unSyncedData: Value(item.unSyncedData),
    );
  }

  SyncedItem databaseConverter(DatabaseItem dataItem) {
    final syncedItem = _itemFromRow(dataItem);
    return syncedItem.copyWith(
      itemModel: syncedItem.createItemModel(ref),
    );
  }

  SyncedItem _itemFromRow(DatabaseItem dataItem) {
    return SyncedItem(
      id: dataItem.id,
      userId: dataItem.userId,
      parentId: dataItem.parentId,
      sortName: dataItem.sortName,
      syncing: dataItem.syncing,
      path: dataItem.path,
      fileSize: dataItem.fileSize,
      videoFileName: dataItem.videoFileName,
      fTrickPlayModel:
          dataItem.trickPlayModel != null ? TrickPlayModel.fromJson(jsonDecode(dataItem.trickPlayModel!)) : null,
      mediaSegments:
          dataItem.mediaSegments != null ? MediaSegmentsModel.fromJson(jsonDecode(dataItem.mediaSegments!)) : null,
      fImages: dataItem.images != null ? ImagesData.fromJson(jsonDecode(dataItem.images!)) : null,
      fChapters: (dataItem.chapters != null && dataItem.chapters!.isNotEmpty)
          ? (jsonDecode(dataItem.chapters!) as List).map((e) => Chapter.fromJson(e)).toList()
          : [],
      subtitles: (dataItem.subtitles != null && dataItem.subtitles!.isNotEmpty)
          ? (jsonDecode(dataItem.subtitles!) as List).map((e) => SubStreamModel.fromJson(e)).toList()
          : [],
      userData: dataItem.userData != null ? UserData.fromJson(jsonDecode(dataItem.userData!)) : null,
      unSyncedData: dataItem.unSyncedData,
    );
  }

  static QueryExecutor _openConnection() {
    return driftDatabase(
      name: _databseName,
      native: const DriftNativeOptions(
        databaseDirectory: getApplicationSupportDirectory,
      ),
      web: DriftWebOptions(
        sqlite3Wasm: Uri.parse('sqlite3.wasm'),
        driftWorker: Uri.parse('drift_worker.dart.js'),
      ),
    );
  }
}
