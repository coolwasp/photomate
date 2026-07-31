import 'package:photomate_protocol/photomate_protocol.dart';

import '../entities/album_page_result.dart';
import '../entities/media_album.dart';
import '../entities/media_entity.dart';

abstract class DeviceRepository {
  Stream<List<DeviceInfo>> watchDiscoveredDevices();
  Stream<ConnectionStatus> watchConnectionStatus();
  Future<void> startDiscovery();
  Future<void> stopDiscovery();
  DeviceInfo? get connectedDevice;
  TransferMode get currentMode;
  ConnectionStatus get connectionStatus;
}

abstract class MediaRepository {
  Future<bool> requestPermissions();
  Future<List<MediaAlbum>> loadAlbums();
  Future<AlbumPageResult> loadAlbumPage({
    required String albumId,
    int startIndex = 0,
    int pageSize = 60,
    bool includePhotos = true,
    bool includeVideos = true,
  });
  Future<List<MediaItem>> loadEntireAlbum({
    required String albumId,
    bool includePhotos = true,
    bool includeVideos = true,
    void Function(int loaded, int total)? onProgress,
  });
  Future<void> loadAlbumMedia({
    required String albumId,
    void Function(List<MediaItem> items, int totalCount)? onBatch,
    int pageSize = 80,
    int? maxPages,
    bool includePhotos = true,
    bool includeVideos = true,
    bool Function()? isCancelled,
  });
  Future<void> resolveMediaItems(List<MediaItem> items, {bool force = false});
  Future<List<MediaItem>> loadPhotos({bool videosOnly = false});
  Future<List<MediaItem>> loadVideos();
  Future<List<MediaItem>> loadAllMedia();
  Future<List<MediaItem>> getIncrementalMedia({
    required String albumId,
    bool includePhotos = true,
    bool includeVideos = true,
    bool forceRetransfer = false,
    void Function(int checked, int total, String? currentName, int pendingCount)?
        onProgress,
  });

  Future<List<MediaItem>> loadMediaByIds(List<String> ids);

  Future<void> prepareHashes(
    List<MediaItem> items, {
    bool fullSha256 = false,
    void Function(int prepared, int total, String? currentName)? onProgress,
  });
}

abstract class TransferRepository {
  Stream<TransferTask> watchCurrentTask();
  Future<void> startTransfer(List<MediaItem> files);
  Future<void> pauseTransfer();
  Future<void> resumeTransfer();
  Future<void> cancelTransfer();
  Future<bool> enableBackgroundTransfer();
}
