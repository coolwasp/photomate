import 'dart:convert';

import 'package:path/path.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

/// 一键增量备份扫描进度（断点续扫 + 已扫资产跳过）
class IncrementalScanStore {
  IncrementalScanStore._();
  static final IncrementalScanStore instance = IncrementalScanStore._();

  Database? _db;

  static String albumKey({
    required String albumId,
    required bool includePhotos,
    required bool includeVideos,
  }) =>
      '$albumId|p=${includePhotos ? 1 : 0}|v=${includeVideos ? 1 : 0}';

  Future<Database> get db async {
    if (_db != null) return _db!;
    final dir = await getApplicationDocumentsDirectory();
    _db = await openDatabase(
      join(dir.path, 'photomate_incremental_scan.db'),
      version: 1,
      onCreate: (d, _) async {
        await d.execute('''
          CREATE TABLE scan_checkpoint (
            album_key TEXT PRIMARY KEY NOT NULL,
            album_id TEXT NOT NULL,
            next_start_index INTEGER NOT NULL,
            checked INTEGER NOT NULL,
            total_snapshot INTEGER NOT NULL,
            status TEXT NOT NULL,
            updated_at INTEGER NOT NULL
          )
        ''');
        await d.execute('''
          CREATE TABLE scan_pending (
            album_key TEXT NOT NULL,
            asset_id TEXT NOT NULL,
            PRIMARY KEY (album_key, asset_id)
          )
        ''');
        await d.execute('''
          CREATE TABLE scan_seen (
            album_key TEXT NOT NULL,
            asset_id TEXT NOT NULL,
            hash TEXT,
            updated_at INTEGER NOT NULL,
            PRIMARY KEY (album_key, asset_id)
          )
        ''');
        await d.execute(
          'CREATE INDEX idx_scan_seen_key ON scan_seen(album_key)',
        );
        await d.execute(
          'CREATE INDEX idx_scan_pending_key ON scan_pending(album_key)',
        );
      },
    );
    return _db!;
  }

  Future<IncrementalScanCheckpoint?> loadCheckpoint(String albumKey) async {
    final d = await db;
    final rows = await d.query(
      'scan_checkpoint',
      where: 'album_key = ?',
      whereArgs: [albumKey],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final row = rows.first;
    final pending = await loadPendingIds(albumKey);
    return IncrementalScanCheckpoint(
      albumKey: albumKey,
      albumId: row['album_id'] as String,
      nextStartIndex: row['next_start_index'] as int,
      checked: row['checked'] as int,
      totalSnapshot: row['total_snapshot'] as int,
      status: row['status'] as String,
      pendingIds: pending,
      updatedAt: row['updated_at'] as int,
    );
  }

  Future<List<String>> loadPendingIds(String albumKey) async {
    final d = await db;
    final rows = await d.query(
      'scan_pending',
      columns: ['asset_id'],
      where: 'album_key = ?',
      whereArgs: [albumKey],
    );
    return rows.map((r) => r['asset_id'] as String).toList();
  }

  Future<Map<String, String?>> loadSeenHashes(String albumKey) async {
    final d = await db;
    final rows = await d.query(
      'scan_seen',
      columns: ['asset_id', 'hash'],
      where: 'album_key = ?',
      whereArgs: [albumKey],
    );
    final map = <String, String?>{};
    for (final r in rows) {
      map[r['asset_id'] as String] = r['hash'] as String?;
    }
    return map;
  }

  Future<void> saveCheckpointMeta({
    required String albumKey,
    required String albumId,
    required int nextStartIndex,
    required int checked,
    required int totalSnapshot,
    required String status,
  }) async {
    final d = await db;
    await d.insert(
      'scan_checkpoint',
      {
        'album_key': albumKey,
        'album_id': albumId,
        'next_start_index': nextStartIndex,
        'checked': checked,
        'total_snapshot': totalSnapshot,
        'status': status,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> replacePendingIds({
    required String albumKey,
    required Iterable<String> pendingIds,
  }) async {
    final d = await db;
    await d.transaction((txn) async {
      await txn.delete(
        'scan_pending',
        where: 'album_key = ?',
        whereArgs: [albumKey],
      );
      final batch = txn.batch();
      for (final id in pendingIds) {
        batch.insert(
          'scan_pending',
          {'album_key': albumKey, 'asset_id': id},
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      await batch.commit(noResult: true);
    });
  }

  Future<void> saveCheckpoint({
    required String albumKey,
    required String albumId,
    required int nextStartIndex,
    required int checked,
    required int totalSnapshot,
    required String status,
    required Iterable<String> pendingIds,
  }) async {
    await saveCheckpointMeta(
      albumKey: albumKey,
      albumId: albumId,
      nextStartIndex: nextStartIndex,
      checked: checked,
      totalSnapshot: totalSnapshot,
      status: status,
    );
    await replacePendingIds(albumKey: albumKey, pendingIds: pendingIds);
  }

  Future<void> markSeen({
    required String albumKey,
    required String assetId,
    String? hash,
  }) async {
    final d = await db;
    await d.insert(
      'scan_seen',
      {
        'album_key': albumKey,
        'asset_id': assetId,
        'hash': hash,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> markSeenBatch({
    required String albumKey,
    required List<({String id, String? hash})> items,
  }) async {
    if (items.isEmpty) return;
    final d = await db;
    final now = DateTime.now().millisecondsSinceEpoch;
    final batch = d.batch();
    for (final item in items) {
      batch.insert(
        'scan_seen',
        {
          'album_key': albumKey,
          'asset_id': item.id,
          'hash': item.hash,
          'updated_at': now,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  Future<void> clearAlbum(String albumKey) async {
    final d = await db;
    await d.transaction((txn) async {
      await txn.delete(
        'scan_checkpoint',
        where: 'album_key = ?',
        whereArgs: [albumKey],
      );
      await txn.delete(
        'scan_pending',
        where: 'album_key = ?',
        whereArgs: [albumKey],
      );
      await txn.delete(
        'scan_seen',
        where: 'album_key = ?',
        whereArgs: [albumKey],
      );
    });
  }

  /// 电脑端索引世代变化：清 checkpoint/pending，保留 seen 哈希以加速重扫
  Future<void> invalidateAfterIndexEpochChange() async {
    final d = await db;
    await d.transaction((txn) async {
      await txn.delete('scan_checkpoint');
      await txn.delete('scan_pending');
    });
  }

  /// 调试/兼容：导出精简 JSON（不落盘大列表时用）
  static String encodePending(List<String> ids) => jsonEncode(ids);
}

class IncrementalScanCheckpoint {
  const IncrementalScanCheckpoint({
    required this.albumKey,
    required this.albumId,
    required this.nextStartIndex,
    required this.checked,
    required this.totalSnapshot,
    required this.status,
    required this.pendingIds,
    required this.updatedAt,
  });

  final String albumKey;
  final String albumId;
  final int nextStartIndex;
  final int checked;
  final int totalSnapshot;
  final String status; // scanning | completed
  final List<String> pendingIds;
  final int updatedAt;

  bool get isScanning => status == 'scanning';
  bool get isCompleted => status == 'completed';
}
