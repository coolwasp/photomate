import 'dart:async';

import 'package:path/path.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

/// v2 上传断点：batch_task + file_chunk 位图
class V2UploadStore {
  V2UploadStore._();
  static final V2UploadStore instance = V2UploadStore._();

  Database? _db;

  Future<Database> get db async {
    if (_db != null) return _db!;
    final dir = await getApplicationDocumentsDirectory();
    _db = await openDatabase(
      join(dir.path, 'photomate_v2_upload.db'),
      version: 1,
      onCreate: (d, v) async {
        await d.execute('''
          CREATE TABLE batch_task (
            batch_id TEXT PRIMARY KEY,
            total_files INTEGER NOT NULL,
            total_bytes INTEGER NOT NULL,
            status TEXT NOT NULL,
            device_ip TEXT,
            created_at INTEGER NOT NULL
          )
        ''');
        await d.execute('''
          CREATE TABLE file_chunk (
            batch_id TEXT NOT NULL,
            file_id TEXT NOT NULL,
            chunk_index INTEGER NOT NULL,
            PRIMARY KEY (batch_id, file_id, chunk_index)
          )
        ''');
        await d.execute(
          'CREATE INDEX idx_file_chunk ON file_chunk(batch_id, file_id)',
        );
      },
    );
    return _db!;
  }

  Future<void> saveBatch({
    required String batchId,
    required int totalFiles,
    required int totalBytes,
    required String status,
    String? deviceIp,
  }) async {
    final d = await db;
    await d.insert(
      'batch_task',
      {
        'batch_id': batchId,
        'total_files': totalFiles,
        'total_bytes': totalBytes,
        'status': status,
        'device_ip': deviceIp,
        'created_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> updateBatchStatus(String batchId, String status) async {
    final d = await db;
    await d.update(
      'batch_task',
      {'status': status},
      where: 'batch_id = ?',
      whereArgs: [batchId],
    );
  }

  Future<void> markChunk(String batchId, String fileId, int chunkIndex) async {
    final d = await db;
    await d.insert(
      'file_chunk',
      {
        'batch_id': batchId,
        'file_id': fileId,
        'chunk_index': chunkIndex,
      },
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
  }

  Future<bool> hasChunk(String batchId, String fileId, int chunkIndex) async {
    final d = await db;
    final rows = await d.query(
      'file_chunk',
      columns: ['chunk_index'],
      where: 'batch_id = ? AND file_id = ? AND chunk_index = ?',
      whereArgs: [batchId, fileId, chunkIndex],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  Future<List<int>> missingChunks(
    String batchId,
    String fileId,
    int chunkCount,
  ) async {
    final d = await db;
    final rows = await d.query(
      'file_chunk',
      columns: ['chunk_index'],
      where: 'batch_id = ? AND file_id = ?',
      whereArgs: [batchId, fileId],
    );
    final done = rows.map((r) => r['chunk_index'] as int).toSet();
    final missing = <int>[];
    for (var i = 0; i < chunkCount; i++) {
      if (!done.contains(i)) missing.add(i);
    }
    return missing;
  }

  /// 清除某文件在本批次的本地分片断点（电脑未确认秒传时用于强制重传）
  Future<void> clearFileChunks(String batchId, String fileId) async {
    final d = await db;
    await d.delete(
      'file_chunk',
      where: 'batch_id = ? AND file_id = ?',
      whereArgs: [batchId, fileId],
    );
  }

  /// 电脑索引世代变化后清空全部分片断点，避免「本地已传完、电脑无文件」
  Future<void> clearAllFileChunks() async {
    final d = await db;
    await d.delete('file_chunk');
  }

  Future<void> clearBatch(String batchId) async {
    final d = await db;
    await d.delete('file_chunk', where: 'batch_id = ?', whereArgs: [batchId]);
    await d.delete('batch_task', where: 'batch_id = ?', whereArgs: [batchId]);
  }

  Future<Map<String, dynamic>?> activeBatch() async {
    final d = await db;
    final rows = await d.query(
      'batch_task',
      where: "status IN ('running','paused')",
      orderBy: 'created_at DESC',
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first;
  }
}
