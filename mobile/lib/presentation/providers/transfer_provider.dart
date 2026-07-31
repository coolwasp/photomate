import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/di/service_locator.dart';
import '../../core/i18n/l10n.dart';
import '../../core/utils/album_catalog.dart';
import '../../core/utils/media_date_utils.dart';
import '../../data/local/transfer_preferences.dart';
import '../../data/local/transfer_state_store.dart';
import '../../data/repositories/media_repository_impl.dart';
import '../../data/repositories/transfer_repository_impl.dart';
import '../../domain/entities/media_album.dart';
import '../../domain/entities/media_entity.dart';
import '../providers/app_state_provider.dart';
import '../widgets/album_picker_sheet.dart';
import 'package:photomate_protocol/photomate_protocol.dart';

enum MediaFilter { all, photos, videos }

class TransferProvider extends ChangeNotifier {
  List<MediaAlbum> _albums = [];
  MediaAlbum? _selectedAlbum;
  MediaAlbum? _incrementalAlbum;
  List<MediaItem> _allMedia = [];
  List<MediaItem> _selectedMedia = [];
  TransferTask? _currentTask;
  bool _isLoading = false;
  bool _isLoadingPage = false;
  bool _folderSelectAll = false;
  MediaFilter _mediaFilter = MediaFilter.all;
  int _totalInAlbum = 0;
  int _nextStartIndex = 0;
  bool _hasMore = true;
  int _loadGeneration = 0;
  bool _hasPendingResume = false;
  int _pendingResumeCount = 0;
  bool _isResuming = false;

  StreamSubscription? _taskSub;

  bool get hasPendingResume => _hasPendingResume;
  int get pendingResumeCount => _pendingResumeCount;
  bool get isResuming => _isResuming;

  List<MediaAlbum> get albums => _albums;
  List<MediaAlbumGroup> get albumGroups => AlbumCatalog.groupAlbums(_albums);
  MediaAlbum? get selectedAlbum => _selectedAlbum;
  MediaAlbum? get incrementalAlbum => _incrementalAlbum;
  List<MediaItem> get allMedia => _allMedia;
  List<MediaItem> get selectedMedia => _selectedMedia;
  List<MediaDateGroup> get dateGroups =>
      MediaDateUtils.groupByDate(_visibleMedia);
  TransferTask? get currentTask => _currentTask;
  bool get isLoading => _isLoading;
  bool get isLoadingPage => _isLoadingPage;
  bool get hasMore => _hasMore;
  bool get selectAll => _folderSelectAll;
  MediaFilter get mediaFilter => _mediaFilter;
  int get loadedCount => _visibleMedia.length;
  int get totalInAlbum => _totalInAlbum;

  int get selectedCount {
    if (_folderSelectAll) return _totalInAlbum;
    return _selectedMedia.length;
  }

  int get totalSize {
    if (_folderSelectAll) return 0;
    return _selectedMedia.fold(0, (sum, m) => sum + (m.size > 0 ? m.size : 0));
  }

  bool get isTransferring =>
      _currentTask?.status == TransferStatus.transferring ||
      _currentTask?.status == TransferStatus.preparing ||
      _currentTask?.status == TransferStatus.reconnecting;

  bool get isTransferBusy => isTransferring || _isLoading || _isResuming;

  List<MediaItem> get _visibleMedia {
    switch (_mediaFilter) {
      case MediaFilter.photos:
        return _allMedia.where((m) => !m.isVideo).toList();
      case MediaFilter.videos:
        return _allMedia.where((m) => m.isVideo).toList();
      case MediaFilter.all:
        return _allMedia;
    }
  }

  bool get _includePhotos => _mediaFilter != MediaFilter.videos;
  bool get _includeVideos => _mediaFilter != MediaFilter.photos;

  MediaRepositoryImpl get _mediaRepo =>
      ServiceLocator.mediaRepository as MediaRepositoryImpl;

  MediaAlbum? _defaultAlbum(List<MediaAlbum> albums) {
    if (albums.isEmpty) return null;
    return albums.firstWhere(
      (a) => a.isAll,
      orElse: () => albums.first,
    );
  }

  Future<void> loadPreview() async {
    _isLoading = true;
    notifyListeners();

    try {
      _albums = await _mediaRepo.loadAlbums();
      _selectedAlbum = _defaultAlbum(_albums);
      _incrementalAlbum ??= AlbumCatalog.defaultIncrementalAlbum(_albums);
      await _resetAlbumContent(clearSelection: true);

      if (_selectedAlbum != null) {
        await _loadPage(append: false);
      }
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> initializeGallery() async {
    _isLoading = true;
    notifyListeners();

    try {
      if (_albums.isEmpty) {
        _albums = await _mediaRepo.loadAlbums();
      }
      _selectedAlbum ??= _defaultAlbum(_albums);
      _incrementalAlbum ??= AlbumCatalog.defaultIncrementalAlbum(_albums);
      if (_selectedAlbum != null) {
        await _resetAlbumContent(clearSelection: true);
        await _loadPage(append: false);
      }
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> selectAlbum(MediaAlbum album) async {
    if (_selectedAlbum?.id == album.id) return;
    _selectedAlbum = album;
    await _resetAlbumContent(clearSelection: true);
    await _loadPage(append: false);
  }

  Future<void> setMediaFilter(MediaFilter filter) async {
    if (_mediaFilter == filter) return;
    _mediaFilter = filter;
    if (_selectedAlbum != null) {
      await _resetAlbumContent(clearSelection: true);
      await _loadPage(append: false);
    } else {
      notifyListeners();
    }
  }

  Future<void> loadNextPage() async {
    if (!_hasMore || _isLoadingPage || _isLoading || _selectedAlbum == null) {
      return;
    }
    await _loadPage(append: true);
  }

  Future<void> _resetAlbumContent({required bool clearSelection}) async {
    _loadGeneration++;
    _allMedia = [];
    _nextStartIndex = 0;
    _hasMore = true;
    _totalInAlbum = _selectedAlbum?.assetCount ?? 0;

    if (clearSelection) {
      _selectedMedia = [];
      _folderSelectAll = false;
    }
  }

  Future<void> _loadPage({required bool append}) async {
    final album = _selectedAlbum;
    if (album == null) return;

    final generation = _loadGeneration;
    _isLoadingPage = true;
    notifyListeners();

    try {
      final result = await _mediaRepo.loadAlbumPage(
        albumId: album.id,
        startIndex: append ? _nextStartIndex : 0,
        includePhotos: _includePhotos,
        includeVideos: _includeVideos,
      );

      if (generation != _loadGeneration) return;

      if (append) {
        final seen = _allMedia.map((e) => e.id).toSet();
        for (final item in result.items) {
          if (seen.add(item.id)) _allMedia.add(item);
        }
        _allMedia = MediaDateUtils.sortByDateDesc(_allMedia);
      } else {
        _allMedia = result.items;
      }

      _totalInAlbum = result.totalCount;
      _hasMore = result.hasMore;
      _nextStartIndex = result.nextStartIndex;

      if (_folderSelectAll) {
        _applySelectionToLoadedItems(true);
      }
    } finally {
      if (generation == _loadGeneration) {
        _isLoadingPage = false;
        notifyListeners();
      }
    }
  }

  Future<void> loadMedia({bool incremental = false}) async {
    if (incremental) {
      await loadIncrementalAndTransfer();
      return;
    }
    await loadPreview();
  }

  void toggleSelection(MediaItem item) {
    if (_folderSelectAll) {
      _folderSelectAll = false;
      _applySelectionToLoadedItems(true);
      item.isSelected = false;
      _selectedMedia.remove(item);
      notifyListeners();
      return;
    }

    item.isSelected = !item.isSelected;
    if (item.isSelected) {
      if (!_selectedMedia.contains(item)) {
        _selectedMedia.add(item);
      }
    } else {
      _selectedMedia.remove(item);
    }
    notifyListeners();
  }

  Future<void> toggleSelectAll() async {
    if (_folderSelectAll) {
      _folderSelectAll = false;
      _applySelectionToLoadedItems(false);
      _selectedMedia.clear();
    } else {
      _folderSelectAll = true;
      _applySelectionToLoadedItems(true);
      _selectedMedia.clear();
    }
    notifyListeners();
  }

  void _applySelectionToLoadedItems(bool selected) {
    for (final item in _visibleMedia) {
      item.isSelected = selected;
    }
    if (selected) {
      _selectedMedia = List.from(_visibleMedia);
    }
  }

  void selectDateGroup(MediaDateGroup group) {
    if (_folderSelectAll) {
      _folderSelectAll = false;
      _selectedMedia.clear();
    }

    final shouldSelect = !group.items.every((item) => item.isSelected);
    for (final item in group.items) {
      item.isSelected = shouldSelect;
      if (shouldSelect) {
        if (!_selectedMedia.contains(item)) {
          _selectedMedia.add(item);
        }
      } else {
        _selectedMedia.remove(item);
      }
    }
    notifyListeners();
  }

  bool isDateGroupSelected(MediaDateGroup group) {
    if (_folderSelectAll) return true;
    return group.items.isNotEmpty &&
        group.items.every((item) => item.isSelected);
  }

  Future<void> pickIncrementalAlbum(BuildContext context) async {
    if (_albums.isEmpty) {
      _albums = await _mediaRepo.loadAlbums();
    }
    final pickList = AlbumCatalog.albumsForIncrementalPick(_albums);
    if (pickList.isEmpty) return;

    final picked = await showAlbumPickerSheet(
      context: context,
      albums: pickList,
      selected: _incrementalAlbum,
    );
    if (picked != null) {
      _incrementalAlbum = picked;
      notifyListeners();
    }
  }

  Future<void> _ensureIncrementalAlbum() async {
    if (_albums.isEmpty) {
      _albums = await _mediaRepo.loadAlbums();
    }
    _incrementalAlbum ??= AlbumCatalog.defaultIncrementalAlbum(_albums);
  }

  Future<void> loadIncrementalAndTransfer() async {
    if (ServiceLocator.deviceRepository.connectedDevice == null) {
      return;
    }

    await _ensureIncrementalAlbum();
    final album = _incrementalAlbum;
    if (album == null) {
      _currentTask = TransferTask(
        id: 'incremental_scan',
        files: [],
        status: TransferStatus.failed,
        errorMessage: L10n.t('scan.no_album'),
        currentFileName: L10n.t('scan.pick_first'),
        isIncrementalScan: false,
      );
      notifyListeners();
      return;
    }

    _currentTask = TransferTask(
      id: 'incremental_scan',
      files: [],
      status: TransferStatus.preparing,
      isIncrementalScan: true,
      scanPhaseLabel:
          L10n.t('scan.scanning_named', {'Name': album.displayName}),
      currentFileName: album.displayName,
    );
    _isLoading = true;
    notifyListeners();

    try {
      _allMedia = await _mediaRepo.getIncrementalMedia(
        albumId: album.id,
        includePhotos: _includePhotos,
        includeVideos: _includeVideos,
        forceRetransfer: await TransferPreferences.isForceRetransfer(),
        onProgress: (checked, total, name, pendingCount) {
          _currentTask?.scanChecked = checked;
          _currentTask?.scanTotal = total;
          _currentTask?.scanPendingCount = pendingCount;
          final albumName = album.displayName;
          if (name == '继续扫描…') {
            _currentTask?.currentFileName = albumName;
            _currentTask?.scanPhaseLabel = L10n.t('scan.progress_pending', {
              'Name': albumName,
              'Pending': pendingCount,
              'Checked': checked,
              'Total': total,
            });
          } else if (name == '快速检查…') {
            _currentTask?.currentFileName = albumName;
            _currentTask?.scanPhaseLabel = L10n.t('scan.quick_done', {
              'Name': albumName,
              'Pending': pendingCount,
            });
          } else if (name == '扫描新增…') {
            _currentTask?.currentFileName = albumName;
            _currentTask?.scanPhaseLabel = L10n.t('scan.done_photos', {
              'Name': albumName,
              'Pending': pendingCount,
            });
          } else if (name != null) {
            _currentTask?.currentFileName = name;
            _currentTask?.scanPhaseLabel = L10n.t('scan.found', {
              'Name': albumName,
              'Pending': pendingCount,
              'Checked': checked,
              'Total': total,
            });
          } else if (checked >= total && total > 0) {
            _currentTask?.scanPhaseLabel = pendingCount > 0
                ? L10n.t('scan.ready', {
                    'Name': albumName,
                    'Pending': pendingCount,
                  })
                : L10n.t('scan.finished', {'Name': albumName});
          } else {
            _currentTask?.scanPhaseLabel =
                L10n.t('scan.scanning_named', {'Name': albumName});
          }
          notifyListeners();
        },
      );
      _folderSelectAll = false;
      _selectedMedia = List.from(_allMedia);
      for (final item in _allMedia) {
        item.isSelected = true;
      }
    } finally {
      _isLoading = false;
      notifyListeners();
    }

    if (_selectedMedia.isEmpty) {
      _currentTask = TransferTask(
        id: 'incremental_scan',
        files: [],
        status: TransferStatus.completed,
        currentFileName: L10n.t('scan.all_backed', {'Name': album.displayName}),
        isIncrementalScan: false,
      );
      notifyListeners();
      return;
    }

    _currentTask = null;
    await startTransfer();
  }

  Future<void> checkResumePending() async {
    final count = await TransferStateStore.pendingFileCount();
    if (count <= 0) {
      _hasPendingResume = false;
      _pendingResumeCount = 0;
      notifyListeners();
      return;
    }

    _hasPendingResume = true;
    _pendingResumeCount = count;
    notifyListeners();
  }

  Future<void> resumePendingTransfer() async {
    await _attemptPendingResume(force: true);
  }

  Future<void> dismissPendingResume() async {
    await ServiceLocator.transferRepository.cancelTransfer();
    await TransferStateStore.clearPendingTransfer();
    _hasPendingResume = false;
    _pendingResumeCount = 0;
    _currentTask = null;
    notifyListeners();
  }

  void bindConnectionResume(AppStateProvider appState) {
    // 连接恢复后仅更新设备状态，不自动续传（避免卡死循环）
    appState.watchConnectionForResume(() {});
  }

  Future<void> _attemptPendingResume({bool force = false}) async {
    if (!_hasPendingResume || _isResuming) return;
    if (isTransferring && !force) return;

    final pending = await TransferStateStore.loadPendingTransfer();
    if (pending == null) {
      _hasPendingResume = false;
      _pendingResumeCount = 0;
      notifyListeners();
      return;
    }

    final ids = (pending['fileIds'] as List<dynamic>).cast<String>();
    final device = ServiceLocator.deviceRepository.connectedDevice ??
        _deviceFromPending(pending);

    if (device == null) {
      notifyListeners();
      return;
    }

    _isResuming = true;
    _isLoading = true;
    notifyListeners();

    try {
      final files = await _mediaRepo.loadMediaByIds(ids);
      if (files.isEmpty) {
        await TransferStateStore.clearPendingTransfer();
        _hasPendingResume = false;
        _pendingResumeCount = 0;
        return;
      }

      _currentTask = TransferTask(
        id: 'pending_resume',
        files: files,
        status: TransferStatus.preparing,
        filesTotal: files.length,
        prepTotal: files.length,
        prepChecked: 0,
        currentFileName: L10n.t('prep.connecting', {'Count': files.length}),
      );
      notifyListeners();

      await _mediaRepo.prepareHashes(
        files,
        fullSha256:
            device.protocolVersion >= PhotoMateV2Constants.protocolVersion,
        onProgress: _onPrepareProgress,
      );

      final ready = files.where((f) => f.isResolved).toList();
      if (ready.isEmpty) {
        await TransferStateStore.clearPendingTransfer();
        _hasPendingResume = false;
        _pendingResumeCount = 0;
        return;
      }

      final repo = ServiceLocator.transferRepository as TransferRepositoryImpl;
      repo.setLastDevice(device);

      _taskSub?.cancel();
      _taskSub = repo.watchCurrentTask().listen((task) {
        _currentTask = task;
        notifyListeners();
      });

      final resumed = await repo.resumePendingIfAny(
        loadFiles: _mediaRepo.loadMediaByIds,
        connectedDevice: device,
        preparedFiles: ready,
      );

      if (resumed) {
        _hasPendingResume = false;
        _pendingResumeCount = 0;
        await ServiceLocator.transferRepository.enableBackgroundTransfer();
      }
    } finally {
      _isResuming = false;
      _isLoading = false;
      notifyListeners();
    }
  }

  DeviceInfo? _deviceFromPending(Map<String, dynamic> pending) {
    final mode =
        TransferMode.fromString(pending['transferMode'] as String? ?? 'wifi');
    final savedIp = pending['deviceIp'] as String? ?? '';
    if (mode == TransferMode.usb || savedIp == '127.0.0.1') {
      final connected = ServiceLocator.deviceRepository.connectedDevice;
      if (connected != null &&
          connected.ip != '127.0.0.1' &&
          connected.transferMode != TransferMode.usb) {
        return connected;
      }
      return DeviceInfo(
        deviceId: pending['deviceId'] as String? ?? 'pending-pc',
        deviceName: pending['deviceName'] as String? ?? '电脑',
        platform: pending['devicePlatform'] as String? ?? 'windows',
        ip: '127.0.0.1',
        port: pending['devicePort'] as int? ?? PhotoMateV2Constants.signalPort,
        transferMode: TransferMode.usb,
        protocolVersion: PhotoMateV2Constants.protocolVersion,
      );
    }
    if (savedIp.isEmpty) return null;

    return DeviceInfo(
      deviceId: pending['deviceId'] as String? ?? 'pending-pc',
      deviceName: pending['deviceName'] as String? ?? '电脑',
      platform: pending['devicePlatform'] as String? ?? 'windows',
      ip: savedIp,
      port: pending['devicePort'] as int? ?? PhotoMateV2Constants.signalPort,
      transferMode: mode,
      protocolVersion: PhotoMateV2Constants.protocolVersion,
    );
  }

  Future<bool> startTransfer() async {
    final device = ServiceLocator.deviceRepository.connectedDevice;
    if (device == null) return false;
    if (isTransferBusy) return false;

    final repo = ServiceLocator.transferRepository as TransferRepositoryImpl;
    List<MediaItem> files;

    if (_currentTask?.status == TransferStatus.completed ||
        _currentTask?.status == TransferStatus.failed) {
      _currentTask = null;
    }

    _isLoading = true;
    notifyListeners();

    try {
      if (_folderSelectAll && _selectedAlbum != null) {
        files = await _mediaRepo.loadEntireAlbum(
          albumId: _selectedAlbum!.id,
          includePhotos: _includePhotos,
          includeVideos: _includeVideos,
        );
      } else {
        files = List.from(_selectedMedia);
      }

      if (files.isEmpty) return false;

      final batchId = DateTime.now().millisecondsSinceEpoch.toString();
      _currentTask = TransferTask(
        id: batchId,
        files: files,
        status: TransferStatus.preparing,
        filesTotal: files.length,
        prepTotal: files.length,
        prepChecked: 0,
        currentFileName: L10n.t('prep.connecting', {'Count': files.length}),
      );
      notifyListeners();

      _taskSub?.cancel();
      _taskSub = repo.watchCurrentTask().listen((task) {
        _currentTask = task;
        notifyListeners();
      });

      unawaited(_runTransferInBackground(files, device, repo));
      return true;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  void _onPrepareProgress(int prepared, int total, String? name) {
    final task = _currentTask;
    if (task == null) return;
    task.prepChecked = prepared;
    task.prepTotal = total;
    if (name != null && name.isNotEmpty) {
      task.currentFileName = name;
    }
    notifyListeners();
  }

  Future<void> _runTransferInBackground(
    List<MediaItem> files,
    DeviceInfo device,
    TransferRepositoryImpl repo,
  ) async {
    try {
      final transferDevice = repo.resolveTransferDevice(device);
      final useV2 = transferDevice.protocolVersion >=
          PhotoMateV2Constants.protocolVersion;
      repo.markTransferPrep(device);
      await _mediaRepo.prepareHashes(
        files,
        fullSha256: useV2,
        onProgress: _onPrepareProgress,
      );
      final ready = files
          .where((f) => f.isResolved && (f.hash?.length == 64 || !useV2))
          .toList();
      if (ready.isEmpty) {
        repo.endTransferPrep();
        _currentTask = TransferTask(
          id: _currentTask?.id ?? 'prep_failed',
          files: files,
          status: TransferStatus.failed,
          filesTotal: files.length,
          errorMessage: L10n.t('err.no_readable'),
          currentFileName: L10n.t('err.prep_fail'),
        );
        notifyListeners();
        return;
      }
      // 进入真正传输前把准备进度顶满，避免 V2 再建任务时看起来像「又从头准备」
      _onPrepareProgress(
          ready.length, ready.length, L10n.t('prep.start_connect'));
      await repo.startTransferWithDevice(ready, device);
      await ServiceLocator.transferRepository.enableBackgroundTransfer();
    } catch (_) {
      repo.endTransferPrep();
      // TransferService 会通过任务流上报 failed 状态
    }
  }

  Future<void> pauseTransfer() async {
    await ServiceLocator.transferRepository.pauseTransfer();
  }

  Future<void> resumeTransfer() async {
    await ServiceLocator.transferRepository.resumeTransfer();
  }

  Future<void> cancelTransfer() async {
    await ServiceLocator.transferRepository.cancelTransfer();
    _currentTask = null;
    notifyListeners();
  }

  String formatSize(int bytes) {
    if (_folderSelectAll) return L10n.t('size.calc_on_transfer');
    if (bytes <= 0) return L10n.t('size.pending');
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  IconData albumIcon(MediaAlbum album) {
    switch (album.iconHint) {
      case 'wechat':
        return Icons.chat_bubble_outline;
      case 'qq':
        return Icons.forum_outlined;
      case 'camera':
        return Icons.photo_camera_outlined;
      case 'screenshot':
        return Icons.screenshot_monitor_outlined;
      case 'recent':
        return Icons.photo_library_outlined;
      case 'download':
        return Icons.download_outlined;
      case 'video':
        return Icons.videocam_outlined;
      case 'app':
        return Icons.apps_outlined;
      default:
        return Icons.folder_outlined;
    }
  }

  @override
  void dispose() {
    _loadGeneration++;
    _taskSub?.cancel();
    super.dispose();
  }
}
