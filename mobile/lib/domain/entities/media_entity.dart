import 'package:photomate_protocol/photomate_protocol.dart';

import '../../core/i18n/l10n.dart';

/// 连接状态
enum ConnectionStatus {
  disconnected,
  discovering,
  connected,
  transferring,
  usbConnected,
}

extension ConnectionStatusL10n on ConnectionStatus {
  String get label => switch (this) {
        ConnectionStatus.disconnected => L10n.t('status.disconnected'),
        ConnectionStatus.discovering => L10n.t('status.discovering'),
        ConnectionStatus.connected => L10n.t('status.connected'),
        ConnectionStatus.transferring => L10n.t('status.transferring'),
        ConnectionStatus.usbConnected => L10n.t('status.usb_connected'),
      };

  String get hint => switch (this) {
        ConnectionStatus.disconnected => L10n.t('status.disconnected_hint'),
        ConnectionStatus.discovering => L10n.t('status.discovering_hint'),
        ConnectionStatus.connected => L10n.t('status.connected_hint'),
        ConnectionStatus.transferring => L10n.t('status.transferring_hint'),
        ConnectionStatus.usbConnected => L10n.t('status.usb_connected_hint'),
      };
}

/// 传输状态
enum TransferStatus {
  idle,
  preparing,
  transferring,
  reconnecting,
  paused,
  completed,
  failed,
}

/// 媒体项实体
class MediaItem {
  MediaItem({
    required this.id,
    required this.name,
    required this.path,
    required this.size,
    required this.mimeType,
    this.createdAt,
    this.modifiedAt,
    this.thumbnailPath,
    this.isVideo = false,
    this.isSelected = false,
    this.transferred = false,
    this.hash,
    this.exif,
  });

  final String id;
  String name;
  String path;
  int size;
  final String mimeType;
  final DateTime? createdAt;
  final DateTime? modifiedAt;
  final String? thumbnailPath;
  final bool isVideo;
  final Map<String, dynamic>? exif;
  bool isSelected;
  bool transferred;

  /// 哈希可在传输前 lazy 填充
  String? hash;

  bool get isResolved => path.trim().isNotEmpty;

  FileMeta toFileMeta() => FileMeta(
        id: id,
        name: name,
        path: path,
        size: size,
        mimeType: mimeType,
        createdAt: createdAt?.millisecondsSinceEpoch,
        modifiedAt: modifiedAt?.millisecondsSinceEpoch,
        hash: hash,
        exif: exif,
      );
}

/// 传输任务
class TransferTask {
  TransferTask({
    required this.id,
    required this.files,
    this.status = TransferStatus.idle,
    this.progress = 0,
    this.transferredBytes = 0,
    this.totalBytes = 0,
    this.speed = 0,
    this.currentFileName = '',
    this.errorMessage,
    this.filesCompleted = 0,
    this.filesTotal = 0,
    this.archiveRootPath,
    this.lastSavedPath,
    List<BackedUpFileEntry>? backedUpFiles,
    this.isIncrementalScan = false,
    this.scanChecked = 0,
    this.scanTotal = 0,
    this.scanPendingCount = 0,
    this.scanPhaseLabel = '',
    this.prepChecked = 0,
    this.prepTotal = 0,
  }) : backedUpFiles = backedUpFiles ?? [];

  final String id;
  final List<MediaItem> files;
  TransferStatus status;
  double progress;
  int transferredBytes;
  int totalBytes;
  double speed;
  String currentFileName;
  String? errorMessage;
  int filesCompleted;
  int filesTotal;
  String? archiveRootPath;
  String? lastSavedPath;
  final List<BackedUpFileEntry> backedUpFiles;
  bool isIncrementalScan;
  int scanChecked;
  int scanTotal;
  int scanPendingCount;
  String scanPhaseLabel;
  int prepChecked;
  int prepTotal;
}

/// 已备份文件记录
class BackedUpFileEntry {
  BackedUpFileEntry({
    required this.name,
    required this.savedPath,
    this.isVideo = false,
  });

  final String name;
  final String savedPath;
  final bool isVideo;
}
