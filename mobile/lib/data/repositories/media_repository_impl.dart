import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:photomate_protocol/photomate_protocol.dart';
import 'package:photo_manager/photo_manager.dart';

import '../../core/utils/album_catalog.dart';
import '../../core/utils/media_date_utils.dart';
import '../../domain/entities/album_page_result.dart';
import '../../domain/entities/media_album.dart';
import '../../domain/entities/media_entity.dart';
import '../../domain/repositories/device_repository.dart';
import '../local/file_hash_cache.dart';
import '../local/incremental_scan_store.dart';
import '../local/transfer_state_store.dart';

/// 相册媒体读取：按文件夹分页流式加载，传输前再解析原文件
class MediaRepositoryImpl implements MediaRepository {
  static const _pageSize = 60;

  static const _albumTypes = [
    RequestType.common,
    RequestType.image,
    RequestType.video,
  ];

  @override
  Future<bool> requestPermissions() async {
    final result = await PhotoManager.requestPermissionExtend(
      requestOption: const PermissionRequestOption(
        androidPermission: AndroidPermission(
          type: RequestType.common,
          mediaLocation: true,
        ),
      ),
    );
    return result.isAuth || result.hasAccess;
  }

  Future<AssetPathEntity?> _findAlbumPath(String albumId, RequestType type) async {
    final paths = await PhotoManager.getAssetPathList(
      type: type,
      hasAll: true,
    );
    for (final path in paths) {
      if (path.id == albumId) return path;
    }
    return null;
  }

  Future<AssetPathEntity?> _resolveAlbum(
    String albumId, {
    required bool includePhotos,
    required bool includeVideos,
  }) async {
    AssetPathEntity? album;

    if (includePhotos && includeVideos) {
      album = await _findAlbumPath(albumId, RequestType.common);
      album ??= await _findAlbumPath(albumId, RequestType.image);
    } else if (includeVideos) {
      album = await _findAlbumPath(albumId, RequestType.video);
      album ??= await _findAlbumPath(albumId, RequestType.common);
    } else {
      album = await _findAlbumPath(albumId, RequestType.image);
      album ??= await _findAlbumPath(albumId, RequestType.common);
    }

    if (album == null) {
      for (final type in _albumTypes) {
        album = await _findAlbumPath(albumId, type);
        if (album != null) break;
      }
    }

    if (album == null) return null;

    final refreshed = await album.fetchPathProperties(
      filterOptionGroup: MediaDateUtils.dateDescFilter(
        includePhotos: includePhotos,
        includeVideos: includeVideos,
      ),
    );
    return refreshed ?? album;
  }

  bool _isVideoAsset(AssetEntity asset) {
    if (asset.type == AssetType.video) return true;
    if (asset.type == AssetType.audio) return true;
    final mime = asset.mimeType?.toLowerCase();
    if (mime != null && mime.startsWith('video/')) return true;
    final title = asset.title?.toLowerCase() ?? '';
    return title.endsWith('.mp4') ||
        title.endsWith('.mov') ||
        title.endsWith('.mkv') ||
        title.endsWith('.avi');
  }

  @override
  Future<List<MediaAlbum>> loadAlbums() async {
    final map = <String, MediaAlbum>{};

    for (final type in _albumTypes) {
      final paths = await PhotoManager.getAssetPathList(
        type: type,
        hasAll: true,
      );

      for (final path in paths) {
        final count = await path.assetCountAsync;
        if (count <= 0) continue;

        final existing = map[path.id];
        if (existing != null && existing.assetCount >= count) continue;

        map[path.id] = MediaAlbum(
          id: path.id,
          systemName: path.name,
          assetCount: count,
          isAll: path.isAll,
          lastModified: path.lastModified,
          category: AlbumCatalog.classify(
            systemName: path.name,
            isAll: path.isAll,
          ),
        );
      }
    }

    return AlbumCatalog.sortFlat(map.values.toList());
  }

  @override
  Future<AlbumPageResult> loadAlbumPage({
    required String albumId,
    int startIndex = 0,
    int pageSize = _pageSize,
    bool includePhotos = true,
    bool includeVideos = true,
  }) async {
    final album = await _resolveAlbum(
      albumId,
      includePhotos: includePhotos,
      includeVideos: includeVideos,
    );
    if (album == null) {
      return AlbumPageResult(
        items: [],
        totalCount: 0,
        hasMore: false,
      );
    }

    final totalCount = await album.assetCountAsync;
    if (startIndex >= totalCount) {
      return AlbumPageResult(
        items: [],
        totalCount: totalCount,
        hasMore: false,
        nextStartIndex: startIndex,
      );
    }

    final needsClientFilter = !(includePhotos && includeVideos);
    final items = <MediaItem>[];
    var scanIndex = startIndex;

    while (items.length < pageSize && scanIndex < totalCount) {
      final end = scanIndex + pageSize;
      final rangeEnd = end > totalCount ? totalCount : end;
      final assets = await album.getAssetListRange(
        start: scanIndex,
        end: rangeEnd,
      );
      scanIndex = rangeEnd;

      if (assets.isEmpty) break;

      for (final asset in assets) {
        final isVideo = _isVideoAsset(asset);
        if (!includePhotos && !isVideo) continue;
        if (!includeVideos && isVideo) continue;
        items.add(_assetToMediaItemLight(asset));
        if (items.length >= pageSize) break;
      }

      if (!needsClientFilter && assets.length < pageSize) break;
    }

    final sorted = MediaDateUtils.sortByDateDesc(items);

    return AlbumPageResult(
      items: sorted,
      totalCount: totalCount,
      hasMore: scanIndex < totalCount,
      nextStartIndex: scanIndex,
    );
  }

  @override
  Future<List<MediaItem>> loadEntireAlbum({
    required String albumId,
    bool includePhotos = true,
    bool includeVideos = true,
    void Function(int loaded, int total)? onProgress,
  }) async {
    final album = await _resolveAlbum(
      albumId,
      includePhotos: includePhotos,
      includeVideos: includeVideos,
    );
    if (album == null) return [];

    final totalCount = await album.assetCountAsync;
    final all = <MediaItem>[];
    var startIndex = 0;

    while (startIndex < totalCount) {
      final result = await loadAlbumPage(
        albumId: albumId,
        startIndex: startIndex,
        pageSize: _pageSize,
        includePhotos: includePhotos,
        includeVideos: includeVideos,
      );
      all.addAll(result.items);
      onProgress?.call(all.length, totalCount);
      if (!result.hasMore) break;
      startIndex = result.nextStartIndex;
      await Future<void>.delayed(Duration.zero);
    }

    return MediaDateUtils.sortByDateDesc(all);
  }

  @override
  Future<void> loadAlbumMedia({
    required String albumId,
    void Function(List<MediaItem> items, int totalCount)? onBatch,
    int pageSize = _pageSize,
    int? maxPages,
    bool includePhotos = true,
    bool includeVideos = true,
    bool Function()? isCancelled,
  }) async {
    final album = await _resolveAlbum(
      albumId,
      includePhotos: includePhotos,
      includeVideos: includeVideos,
    );
    if (album == null) {
      onBatch?.call([], 0);
      return;
    }

    final totalCount = await album.assetCountAsync;
    final loaded = <MediaItem>[];
    var startIndex = 0;
    var pagesLoaded = 0;

    while (startIndex < totalCount) {
      if (isCancelled?.call() ?? false) break;
      if (maxPages != null && pagesLoaded >= maxPages) break;

      final result = await loadAlbumPage(
        albumId: albumId,
        startIndex: startIndex,
        pageSize: pageSize,
        includePhotos: includePhotos,
        includeVideos: includeVideos,
      );
      loaded.addAll(result.items);
      startIndex = result.nextStartIndex;
      pagesLoaded++;

      onBatch?.call(MediaDateUtils.sortByDateDesc(loaded), totalCount);
      if (!result.hasMore) break;
      await Future<void>.delayed(Duration.zero);
    }
  }

  @override
  Future<void> resolveMediaItems(List<MediaItem> items, {bool force = false}) async {
    for (final item in items) {
      await _resolveOneMediaItem(item, force: force);
    }
  }

  Future<bool> _resolveOneMediaItem(MediaItem item, {bool force = false}) async {
    if (!force && item.isResolved) {
      try {
        if (await File(item.path).exists()) return true;
      } catch (_) {}
      item.path = '';
      item.size = 0;
    }

    final asset = await AssetEntity.fromId(item.id);
    if (asset == null) return false;

    final getters = item.isVideo
        ? <Future<File?> Function()>[
            () => asset.file,
            () => asset.originFile,
          ]
        : <Future<File?> Function()>[
            () => asset.originFile,
            () => asset.file,
          ];

    File? file;
    for (final getter in getters) {
      try {
        final candidate = await getter();
        if (candidate == null) continue;
        final p = candidate.path.trim();
        if (p.isEmpty) continue;
        if (!await candidate.exists()) continue;
        file = candidate;
        break;
      } catch (_) {}
    }

    if (file == null) return false;

    item.path = file.path;
    item.name = _fileName(file.path);
    item.size = await file.length();
    return true;
  }

  @override
  Future<List<MediaItem>> loadAllMedia() async {
    final albums = await loadAlbums();
    if (albums.isEmpty) return [];

    final seen = <String>{};
    final all = <MediaItem>[];

    for (final album in albums) {
      await loadAlbumMedia(
        albumId: album.id,
        onBatch: (batch, _) {
          for (final item in batch) {
            if (seen.add(item.id)) all.add(item);
          }
        },
      );
    }

    return MediaDateUtils.sortByDateDesc(all);
  }

  @override
  Future<List<MediaItem>> loadPhotos({bool videosOnly = false}) async {
    return _loadFiltered(
      includePhotos: !videosOnly,
      includeVideos: videosOnly,
    );
  }

  @override
  Future<List<MediaItem>> loadVideos() async {
    return _loadFiltered(includePhotos: false, includeVideos: true);
  }

  Future<List<MediaItem>> _loadFiltered({
    required bool includePhotos,
    required bool includeVideos,
  }) async {
    final albums = await loadAlbums();
    if (albums.isEmpty) return [];

    final seen = <String>{};
    final all = <MediaItem>[];

    for (final album in albums) {
      await loadAlbumMedia(
        albumId: album.id,
        includePhotos: includePhotos,
        includeVideos: includeVideos,
        onBatch: (batch, _) {
          for (final item in batch) {
            if (seen.add(item.id)) all.add(item);
          }
        },
      );
    }

    return MediaDateUtils.sortByDateDesc(all);
  }

  @override
  Future<void> prepareHashes(
    List<MediaItem> items, {
    bool fullSha256 = false,
    void Function(int prepared, int total, String? currentName)? onProgress,
  }) async {
    final total = items.length;
    if (total == 0) return;

    // 增量扫描指纹是 32 位 MD5，不能当传输 SHA256；先清掉以免误判已就绪
    if (fullSha256) {
      for (final item in items) {
        final h = item.hash;
        if (h != null && h.length != 64) {
          item.hash = null;
        }
      }
    }

    var prepared = 0;
    const parallel = 6;

    Future<void> prepOne(MediaItem item) async {
      await _resolveOneMediaItem(item, force: true);
      if (!item.isResolved) return;

      if (fullSha256) {
        if (item.hash != null && item.hash!.length == 64) return;
        // 仅复用完整 SHA256 缓存（长度 64）；扫描指纹不会进此缓存
        final cached = await FileHashCache.instance.lookup(item);
        if (cached != null && cached.length == 64) {
          item.hash = cached;
          return;
        }
        try {
          item.hash = await FileHash.sha256Hex(item.path);
          await FileHashCache.instance.save(item);
        } catch (_) {
          item.hash = null;
        }
        return;
      }

      if (item.hash == null) {
        item.hash = await _computeQuickHash(
          File(item.path),
          item.id,
          item.modifiedAt ?? item.createdAt ?? DateTime.now(),
        );
      }
    }

    for (var i = 0; i < items.length; i += parallel) {
      final chunk = items.sublist(
        i,
        i + parallel > items.length ? items.length : i + parallel,
      );
      onProgress?.call(prepared, total, chunk.first.name);
      await Future.wait(chunk.map(prepOne));
      prepared += chunk.length;
      onProgress?.call(
        prepared,
        total,
        chunk.isNotEmpty ? chunk.last.name : null,
      );
      await Future<void>.delayed(Duration.zero);
    }
  }

  @override
  Future<List<MediaItem>> getIncrementalMedia({
    required String albumId,
    bool includePhotos = true,
    bool includeVideos = true,
    bool forceRetransfer = false,
    void Function(int checked, int total, String? currentName, int pendingCount)?
        onProgress,
  }) async {
    final synced = await TransferStateStore.loadSyncedHashes();
    final syncedAssetIds = await TransferStateStore.loadSyncedAssetIds();
    final store = IncrementalScanStore.instance;
    final key = IncrementalScanStore.albumKey(
      albumId: albumId,
      includePhotos: includePhotos,
      includeVideos: includeVideos,
    );

    final albumEntity = await _resolveAlbum(
      albumId,
      includePhotos: includePhotos,
      includeVideos: includeVideos,
    );
    if (albumEntity == null) {
      onProgress?.call(0, 0, null, 0);
      return [];
    }

    final totalInAlbum = await albumEntity.assetCountAsync;
    final checkpoint = await store.loadCheckpoint(key);
    final seenHashes = await store.loadSeenHashes(key);

    final incremental = <MediaItem>[];
    final pendingIdSet = <String>{};
    final pendingItems = <String, MediaItem>{};

    void adoptPending(MediaItem item, String hash) {
      item.hash = hash;
      // 非强制时：已备份 assetId/hash 跳过；强制再次传输时全部纳入
      if (!forceRetransfer &&
          (syncedAssetIds.contains(item.id) || synced.contains(hash))) {
        pendingIdSet.remove(item.id);
        pendingItems.remove(item.id);
        incremental.removeWhere((e) => e.id == item.id);
        return;
      }
      if (pendingIdSet.add(item.id)) {
        pendingItems[item.id] = item;
        incremental.add(item);
      } else {
        pendingItems[item.id] = item;
      }
    }

    // 恢复待备份列表
    if (checkpoint != null && checkpoint.pendingIds.isNotEmpty) {
      final restored = await loadMediaByIds(checkpoint.pendingIds);
      for (final item in restored) {
        var hash = item.hash ?? seenHashes[item.id];
        if (hash == null) {
          _ensureScanFingerprint(item);
          hash = item.hash;
        } else {
          item.hash = hash;
        }
        if (hash != null) {
          adoptPending(item, hash);
        }
      }
    }

    DateTime? lastProgressAt;
    var lastProgressChecked = -1;

    void emitProgress(int checked, String? name) {
      final now = DateTime.now();
      final due = lastProgressAt == null ||
          now.difference(lastProgressAt!) >= const Duration(milliseconds: 120) ||
          checked >= totalInAlbum ||
          name == '继续扫描…' ||
          name == '快速检查…';
      if (!due && checked - lastProgressChecked < 8) return;
      lastProgressAt = now;
      lastProgressChecked = checked;
      onProgress?.call(checked, totalInAlbum, name, incremental.length);
    }

    Future<void> persist({
      required int nextIndex,
      required int checked,
      required String status,
      bool flushPending = true,
    }) async {
      if (flushPending || status == 'completed') {
        await store.saveCheckpoint(
          albumKey: key,
          albumId: albumId,
          nextStartIndex: nextIndex,
          checked: checked,
          totalSnapshot: totalInAlbum,
          status: status,
          pendingIds: pendingIdSet,
        );
      } else {
        await store.saveCheckpointMeta(
          albumKey: key,
          albumId: albumId,
          nextStartIndex: nextIndex,
          checked: checked,
          totalSnapshot: totalInAlbum,
          status: status,
        );
      }
    }

    // —— 快路径：上次已扫完且相册数量未变 → 只刷新 pending，不重扫 ——
    if (checkpoint != null &&
        checkpoint.isCompleted &&
        totalInAlbum == checkpoint.totalSnapshot) {
      emitProgress(totalInAlbum, '快速检查…');
      await persist(
        nextIndex: totalInAlbum,
        checked: totalInAlbum,
        status: 'completed',
      );
      onProgress?.call(
        totalInAlbum,
        totalInAlbum,
        null,
        incremental.length,
      );
      return MediaDateUtils.sortByDateDesc(incremental);
    }

    // —— 增量快路径：相册变多（通常新照片在前）→ 只扫新增段 + 已见跳过 ——
    var startIndex = 0;
    var checked = 0;
    final resuming = checkpoint != null &&
        checkpoint.isScanning &&
        checkpoint.nextStartIndex > 0 &&
        checkpoint.nextStartIndex < totalInAlbum;

    if (resuming) {
      startIndex = checkpoint.nextStartIndex;
      checked = checkpoint.checked.clamp(0, totalInAlbum);
      emitProgress(checked, '继续扫描…');
    } else if (checkpoint != null &&
        checkpoint.isCompleted &&
        totalInAlbum > checkpoint.totalSnapshot) {
      // 新照片一般插在索引 0 一侧；只扫多出来的数量
      final delta = totalInAlbum - checkpoint.totalSnapshot;
      startIndex = 0;
      checked = 0;
      emitProgress(0, '扫描新增…');
      // 扫完 delta 后即可结束（旧资产已在 seen 中）
      await _scanAlbumRange(
        albumId: albumId,
        includePhotos: includePhotos,
        includeVideos: includeVideos,
        fromIndex: 0,
        untilIndex: delta.clamp(0, totalInAlbum),
        totalInAlbum: totalInAlbum,
        seenHashes: seenHashes,
        store: store,
        albumKey: key,
        pendingIdSet: pendingIdSet,
        incremental: incremental,
        pendingItems: pendingItems,
        adoptPending: adoptPending,
        onChecked: (c, name) {
          checked = c;
          emitProgress(c, name);
        },
        persist: persist,
      );
      await persist(
        nextIndex: totalInAlbum,
        checked: totalInAlbum,
        status: 'completed',
      );
      onProgress?.call(
        totalInAlbum,
        totalInAlbum,
        null,
        incremental.length,
      );
      return MediaDateUtils.sortByDateDesc(incremental);
    } else {
      emitProgress(0, null);
    }

    await _scanAlbumRange(
      albumId: albumId,
      includePhotos: includePhotos,
      includeVideos: includeVideos,
      fromIndex: startIndex,
      untilIndex: totalInAlbum,
      totalInAlbum: totalInAlbum,
      seenHashes: seenHashes,
      store: store,
      albumKey: key,
      pendingIdSet: pendingIdSet,
      incremental: incremental,
      pendingItems: pendingItems,
      adoptPending: adoptPending,
      initialChecked: checked,
      onChecked: (c, name) {
        checked = c;
        emitProgress(c, name);
      },
      persist: persist,
    );

    await persist(
      nextIndex: totalInAlbum,
      checked: checked,
      status: 'completed',
    );
    onProgress?.call(checked, totalInAlbum, null, incremental.length);
    return MediaDateUtils.sortByDateDesc(incremental);
  }

  /// 扫描指纹：仅用相册元数据，不解析 originFile、不读磁盘（7000+ 张的关键加速点）
  void _ensureScanFingerprint(MediaItem item) {
    if (item.hash != null && item.hash!.isNotEmpty) return;
    item.hash = _scanFingerprint(item);
  }

  String _scanFingerprint(MediaItem item) {
    final w = item.exif?['width'] ?? 0;
    final h = item.exif?['height'] ?? 0;
    final d = item.exif?['duration'] ?? 0;
    final mod = item.modifiedAt?.millisecondsSinceEpoch ??
        item.createdAt?.millisecondsSinceEpoch ??
        0;
    final raw =
        '${item.id}|$mod|$w|$h|$d|${item.isVideo ? 1 : 0}|${item.mimeType}';
    return md5.convert(utf8.encode(raw)).toString();
  }

  /// 并行处理一页内未扫过的资产；已见资产 O(1) 跳过。
  Future<void> _scanAlbumRange({
    required String albumId,
    required bool includePhotos,
    required bool includeVideos,
    required int fromIndex,
    required int untilIndex,
    required int totalInAlbum,
    required Map<String, String?> seenHashes,
    required IncrementalScanStore store,
    required String albumKey,
    required Set<String> pendingIdSet,
    required List<MediaItem> incremental,
    required Map<String, MediaItem> pendingItems,
    required void Function(MediaItem item, String hash) adoptPending,
    required void Function(int checked, String? name) onChecked,
    required Future<void> Function({
      required int nextIndex,
      required int checked,
      required String status,
      bool flushPending,
    }) persist,
    int initialChecked = 0,
  }) async {
    // 大相册：加大页与批处理；扫描不再读原文件，CPU/IO 远轻于旧版
    const scanPageSize = 280;
    const persistEveryPages = 5;

    var startIndex = fromIndex;
    var checked = initialChecked;
    var pagesSincePendingFlush = 0;
    final seenBatch = <({String id, String? hash})>[];

    Future<void> flushSeen() async {
      if (seenBatch.isEmpty) return;
      await store.markSeenBatch(albumKey: albumKey, items: List.of(seenBatch));
      seenBatch.clear();
    }

    while (startIndex < untilIndex && startIndex < totalInAlbum) {
      final pageEnd = (startIndex + scanPageSize > untilIndex)
          ? untilIndex
          : startIndex + scanPageSize;
      final result = await _loadAlbumPageRaw(
        albumId: albumId,
        startIndex: startIndex,
        pageSize: pageEnd - startIndex,
        includePhotos: includePhotos,
        includeVideos: includeVideos,
      );
      startIndex = result.nextStartIndex;

      String? lastName;
      for (final item in result.items) {
        checked++;
        lastName = item.name;
        var hash = seenHashes[item.id];
        if (hash == null) {
          _ensureScanFingerprint(item);
          hash = item.hash;
          seenHashes[item.id] = hash;
          seenBatch.add((id: item.id, hash: hash));
        } else {
          item.hash = hash;
        }
        if (hash != null) {
          adoptPending(item, hash);
        }
      }
      onChecked(checked, lastName);

      await flushSeen();
      pagesSincePendingFlush++;
      final flushPending = pagesSincePendingFlush >= persistEveryPages;
      if (flushPending) pagesSincePendingFlush = 0;
      await persist(
        nextIndex: startIndex,
        checked: checked,
        status: 'scanning',
        flushPending: flushPending,
      );

      if (!result.hasMore && startIndex >= untilIndex) break;
      if (result.items.isEmpty && !result.hasMore) break;
      // 让出 UI 一帧，避免大页扫描卡死进度条
      await Future<void>.delayed(Duration.zero);
    }

    await flushSeen();
  }

  /// 扫描专用分页：不做页内日期排序，减少 CPU。
  Future<AlbumPageResult> _loadAlbumPageRaw({
    required String albumId,
    int startIndex = 0,
    int pageSize = 120,
    bool includePhotos = true,
    bool includeVideos = true,
  }) async {
    final album = await _resolveAlbum(
      albumId,
      includePhotos: includePhotos,
      includeVideos: includeVideos,
    );
    if (album == null) {
      return AlbumPageResult(items: [], totalCount: 0, hasMore: false);
    }

    final totalCount = await album.assetCountAsync;
    if (startIndex >= totalCount) {
      return AlbumPageResult(
        items: [],
        totalCount: totalCount,
        hasMore: false,
        nextStartIndex: startIndex,
      );
    }

    final needsClientFilter = !(includePhotos && includeVideos);
    final items = <MediaItem>[];
    var scanIndex = startIndex;

    while (items.length < pageSize && scanIndex < totalCount) {
      final end = scanIndex + pageSize;
      final rangeEnd = end > totalCount ? totalCount : end;
      final assets = await album.getAssetListRange(
        start: scanIndex,
        end: rangeEnd,
      );
      scanIndex = rangeEnd;
      if (assets.isEmpty) break;

      for (final asset in assets) {
        final isVideo = _isVideoAsset(asset);
        if (!includePhotos && !isVideo) continue;
        if (!includeVideos && isVideo) continue;
        items.add(_assetToMediaItemLight(asset));
        if (items.length >= pageSize) break;
      }

      if (!needsClientFilter && assets.length < pageSize) break;
    }

    return AlbumPageResult(
      items: items,
      totalCount: totalCount,
      hasMore: scanIndex < totalCount,
      nextStartIndex: scanIndex,
    );
  }

  @override
  Future<List<MediaItem>> loadMediaByIds(List<String> ids) async {
    final items = <MediaItem>[];
    for (final id in ids) {
      final asset = await AssetEntity.fromId(id);
      if (asset == null) continue;
      items.add(_assetToMediaItemLight(asset));
    }
    return MediaDateUtils.sortByDateDesc(items);
  }

  MediaItem _assetToMediaItemLight(AssetEntity asset) {
    final takenAt = MediaDateUtils.resolveAssetDate(asset);
    final isVideo = _isVideoAsset(asset);

    return MediaItem(
      id: asset.id,
      name: _assetDisplayName(asset),
      path: '',
      size: 0,
      mimeType: asset.mimeType ??
          (isVideo ? 'video/mp4' : 'image/jpeg'),
      createdAt: takenAt,
      modifiedAt: asset.modifiedDateTime,
      isVideo: isVideo,
      exif: {
        'width': asset.width,
        'height': asset.height,
        'duration': asset.duration,
        'type': asset.type.name,
      },
    );
  }

  String _assetDisplayName(AssetEntity asset) {
    final relative = asset.relativePath;
    if (relative != null && relative.isNotEmpty) {
      final parts = relative.replaceAll('\\', '/').split('/');
      if (parts.isNotEmpty && parts.last.isNotEmpty) return parts.last;
    }
    return asset.title ?? asset.id;
  }

  String _fileName(String path) {
    final parts = path.replaceAll('\\', '/').split('/');
    return parts.isNotEmpty ? parts.last : path;
  }

  Future<String> _computeQuickHash(
    File file,
    String assetId,
    DateTime modified,
  ) async {
    try {
      final len = await file.length();
      final headLen = len > 65536 ? 65536 : len;
      final raf = await file.open();
      final head = await raf.read(headLen);
      await raf.close();
      return md5
          .convert([
            ...head,
            ...assetId.codeUnits,
            ...modified.millisecondsSinceEpoch.toString().codeUnits,
          ])
          .toString();
    } catch (_) {
      return '${assetId}_${await file.length()}';
    }
  }
}
