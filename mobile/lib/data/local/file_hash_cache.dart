import 'package:path/path.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../../domain/entities/media_entity.dart';

/// 本地文件 SHA256 缓存（按 assetId + size + modifiedAt 校验）
class FileHashCache {
  FileHashCache._();
  static final FileHashCache instance = FileHashCache._();

  Database? _db;

  Future<Database> get db async {
    if (_db != null) return _db!;
    final dir = await getApplicationDocumentsDirectory();
    _db = await openDatabase(
      join(dir.path, 'photomate_file_hash_cache.db'),
      version: 1,
      onCreate: (d, _) async {
        await d.execute('''
          CREATE TABLE file_hash (
            asset_id TEXT NOT NULL,
            sha256 TEXT NOT NULL,
            size INTEGER NOT NULL,
            modified_at INTEGER NOT NULL,
            updated_at INTEGER NOT NULL,
            PRIMARY KEY (asset_id, size, modified_at)
          )
        ''');
        await d.execute(
          'CREATE INDEX idx_file_hash_asset ON file_hash(asset_id)',
        );
      },
    );
    return _db!;
  }

  int _modifiedKey(MediaItem item) =>
      item.modifiedAt?.millisecondsSinceEpoch ??
      item.createdAt?.millisecondsSinceEpoch ??
      0;

  Future<String?> lookup(MediaItem item) async {
    if (item.size <= 0) return null;
    final d = await db;
    final rows = await d.query(
      'file_hash',
      columns: ['sha256'],
      where: 'asset_id = ? AND size = ? AND modified_at = ?',
      whereArgs: [item.id, item.size, _modifiedKey(item)],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first['sha256'] as String?;
  }

  Future<void> save(MediaItem item) async {
    final hash = item.hash;
    if (hash == null || hash.isEmpty || item.size <= 0) return;
    final d = await db;
    final now = DateTime.now().millisecondsSinceEpoch;
    await d.insert(
      'file_hash',
      {
        'asset_id': item.id,
        'sha256': hash,
        'size': item.size,
        'modified_at': _modifiedKey(item),
        'updated_at': now,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> saveAll(Iterable<MediaItem> items) async {
    for (final item in items) {
      await save(item);
    }
  }
}
