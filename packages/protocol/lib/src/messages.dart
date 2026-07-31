import 'constants.dart';
import 'v2/constants.dart';

/// 基础消息
abstract class PhotoMateMessage {
  Map<String, dynamic> toJson();
  String get type;
}

/// 握手消息
class HandshakeMessage implements PhotoMateMessage {
  HandshakeMessage({
    required this.deviceId,
    required this.deviceName,
    required this.platform,
    this.version = PhotoMateConstants.protocolVersion,
    this.transferMode = TransferMode.auto,
    this.capabilities = const ['wifi', 'usb', 'resume', 'incremental'],
  });

  final int version;
  final String deviceId;
  final String deviceName;
  final String platform;
  final TransferMode transferMode;
  final List<String> capabilities;

  @override
  String get type => MessageType.handshake;

  @override
  Map<String, dynamic> toJson() => {
        'type': type,
        'version': version,
        'deviceId': deviceId,
        'deviceName': deviceName,
        'platform': platform,
        'transferMode': transferMode.value,
        'capabilities': capabilities,
      };

  factory HandshakeMessage.fromJson(Map<String, dynamic> json) {
    return HandshakeMessage(
      deviceId: json['deviceId'] as String,
      deviceName: json['deviceName'] as String,
      platform: json['platform'] as String,
      version: json['version'] as int? ?? 1,
      transferMode: TransferMode.fromString(
        json['transferMode'] as String? ?? 'auto',
      ),
      capabilities: (json['capabilities'] as List<dynamic>?)
              ?.map((e) => e as String)
              .toList() ??
          [],
    );
  }
}

/// 文件元信息
class FileMeta {
  FileMeta({
    required this.id,
    required this.name,
    required this.path,
    required this.size,
    required this.mimeType,
    this.createdAt,
    this.modifiedAt,
    this.exif,
    this.hash,
    this.transferredBytes = 0,
  });

  final String id;
  final String name;
  final String path;
  final int size;
  final String mimeType;
  final int? createdAt;
  final int? modifiedAt;
  final Map<String, dynamic>? exif;
  final String? hash;
  final int transferredBytes;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'path': path,
        'size': size,
        'mimeType': mimeType,
        if (createdAt != null) 'createdAt': createdAt,
        if (modifiedAt != null) 'modifiedAt': modifiedAt,
        if (exif != null) 'exif': exif,
        if (hash != null) 'hash': hash,
        'transferredBytes': transferredBytes,
      };

  factory FileMeta.fromJson(Map<String, dynamic> json) {
    return FileMeta(
      id: json['id'] as String,
      name: json['name'] as String,
      path: json['path'] as String,
      size: json['size'] as int,
      mimeType: json['mimeType'] as String,
      createdAt: json['createdAt'] as int?,
      modifiedAt: json['modifiedAt'] as int?,
      exif: json['exif'] as Map<String, dynamic>?,
      hash: json['hash'] as String?,
      transferredBytes: json['transferredBytes'] as int? ?? 0,
    );
  }

  FileMeta copyWith({int? transferredBytes}) {
    return FileMeta(
      id: id,
      name: name,
      path: path,
      size: size,
      mimeType: mimeType,
      createdAt: createdAt,
      modifiedAt: modifiedAt,
      exif: exif,
      hash: hash,
      transferredBytes: transferredBytes ?? this.transferredBytes,
    );
  }
}

/// 文件清单消息
class FileListMessage implements PhotoMateMessage {
  FileListMessage({
    required this.files,
    this.incremental = true,
    this.batchId,
  });

  final List<FileMeta> files;
  final bool incremental;
  final String? batchId;

  @override
  String get type => MessageType.fileList;

  @override
  Map<String, dynamic> toJson() => {
        'type': type,
        'files': files.map((f) => f.toJson()).toList(),
        'incremental': incremental,
        if (batchId != null) 'batchId': batchId,
      };

  factory FileListMessage.fromJson(Map<String, dynamic> json) {
    return FileListMessage(
      files: (json['files'] as List<dynamic>)
          .map((e) => FileMeta.fromJson(e as Map<String, dynamic>))
          .toList(),
      incremental: json['incremental'] as bool? ?? true,
      batchId: json['batchId'] as String?,
    );
  }
}

/// 文件开始传输
class FileStartMessage implements PhotoMateMessage {
  FileStartMessage({
    required this.file,
    this.resumeFrom = 0,
  });

  final FileMeta file;
  final int resumeFrom;

  @override
  String get type => MessageType.fileStart;

  @override
  Map<String, dynamic> toJson() => {
        'type': type,
        'file': file.toJson(),
        'resumeFrom': resumeFrom,
      };

  factory FileStartMessage.fromJson(Map<String, dynamic> json) {
    return FileStartMessage(
      file: FileMeta.fromJson(json['file'] as Map<String, dynamic>),
      resumeFrom: json['resumeFrom'] as int? ?? 0,
    );
  }
}

/// 文件块头
class FileChunkHeader {
  FileChunkHeader({
    required this.fileId,
    required this.offset,
    required this.length,
    this.isLast = false,
  });

  final String fileId;
  final int offset;
  final int length;
  final bool isLast;

  Map<String, dynamic> toJson() => {
        'type': MessageType.fileChunk,
        'fileId': fileId,
        'offset': offset,
        'length': length,
        'isLast': isLast,
      };

  factory FileChunkHeader.fromJson(Map<String, dynamic> json) {
    return FileChunkHeader(
      fileId: json['fileId'] as String,
      offset: json['offset'] as int,
      length: json['length'] as int,
      isLast: json['isLast'] as bool? ?? false,
    );
  }
}

/// 传输进度（批次级：transferredBytes/totalBytes 表示整批字节进度，非单文件）
class TransferProgressMessage implements PhotoMateMessage {
  TransferProgressMessage({
    required this.fileId,
    required this.transferredBytes,
    required this.totalBytes,
    this.speed = 0,
    this.eta = 0,
    this.filesCompleted,
    this.filesTotal,
    this.currentFileName,
  });

  final String fileId;
  final int transferredBytes;
  final int totalBytes;
  final double speed;
  final int eta;
  final int? filesCompleted;
  final int? filesTotal;
  final String? currentFileName;

  @override
  String get type => MessageType.transferProgress;

  double get progress =>
      totalBytes > 0 ? transferredBytes / totalBytes : 0;

  @override
  Map<String, dynamic> toJson() => {
        'type': type,
        'fileId': fileId,
        'transferredBytes': transferredBytes,
        'totalBytes': totalBytes,
        'speed': speed,
        'eta': eta,
        'progress': progress,
        if (filesCompleted != null) 'filesCompleted': filesCompleted,
        if (filesTotal != null) 'filesTotal': filesTotal,
        if (currentFileName != null) 'currentFileName': currentFileName,
      };

  factory TransferProgressMessage.fromJson(Map<String, dynamic> json) {
    final totalBytes = (json['totalBytes'] as num?)?.toInt() ?? 0;
    final rawTransferred = (json['transferredBytes'] as num?)?.toInt() ?? 0;
    final transferredBytes = totalBytes > 0
        ? rawTransferred.clamp(0, totalBytes)
        : rawTransferred;
    return TransferProgressMessage(
      fileId: json['fileId'] as String,
      transferredBytes: transferredBytes,
      totalBytes: totalBytes,
      speed: (json['speed'] as num?)?.toDouble() ?? 0,
      eta: json['eta'] as int? ?? 0,
      filesCompleted: json['filesCompleted'] as int?,
      filesTotal: json['filesTotal'] as int?,
      currentFileName: json['currentFileName'] as String?,
    );
  }
}

/// 断点续传请求
class ResumeRequestMessage implements PhotoMateMessage {
  ResumeRequestMessage({
    required this.fileId,
    required this.offset,
  });

  final String fileId;
  final int offset;

  @override
  String get type => MessageType.resumeRequest;

  @override
  Map<String, dynamic> toJson() => {
        'type': type,
        'fileId': fileId,
        'offset': offset,
      };

  factory ResumeRequestMessage.fromJson(Map<String, dynamic> json) {
    return ResumeRequestMessage(
      fileId: json['fileId'] as String,
      offset: json['offset'] as int,
    );
  }
}

/// 设备信息
class DeviceInfo {
  DeviceInfo({
    required this.deviceId,
    required this.deviceName,
    required this.platform,
    required this.ip,
    this.port = PhotoMateConstants.transferPort,
    this.dataPort = PhotoMateV2Constants.dataPort,
    this.protocolVersion = 1,
    this.transferMode = TransferMode.wifi,
    this.lastSeen,
  });

  final String deviceId;
  final String deviceName;
  final String platform;
  final String ip;
  final int port;
  final int dataPort;
  final int protocolVersion;
  final TransferMode transferMode;
  final DateTime? lastSeen;

  Map<String, dynamic> toJson() => {
        'deviceId': deviceId,
        'deviceName': deviceName,
        'platform': platform,
        'ip': ip,
        'port': port,
        'dataPort': dataPort,
        'protocolVersion': protocolVersion,
        'transferMode': transferMode.value,
        if (lastSeen != null) 'lastSeen': lastSeen!.millisecondsSinceEpoch,
      };

  factory DeviceInfo.fromJson(Map<String, dynamic> json) {
    return DeviceInfo(
      deviceId: json['deviceId'] as String,
      deviceName: json['deviceName'] as String,
      platform: json['platform'] as String,
      ip: json['ip'] as String,
      port: json['port'] as int? ??
          json['signalPort'] as int? ??
          PhotoMateConstants.transferPort,
      dataPort: json['dataPort'] as int? ?? PhotoMateV2Constants.dataPort,
      protocolVersion: json['protocolVersion'] as int? ?? 1,
      transferMode: TransferMode.fromString(
        json['transferMode'] as String? ?? 'wifi',
      ),
      lastSeen: json['lastSeen'] != null
          ? DateTime.fromMillisecondsSinceEpoch(json['lastSeen'] as int)
          : null,
    );
  }
}

/// 文件清单确认（增量跳过 + 断点偏移）
class FileListAckMessage implements PhotoMateMessage {
  FileListAckMessage({
    required this.skipIds,
    this.resumeOffsets = const {},
    this.batchId,
  });

  final List<String> skipIds;
  final Map<String, int> resumeOffsets;
  final String? batchId;

  @override
  String get type => MessageType.fileListAck;

  @override
  Map<String, dynamic> toJson() => {
        'type': type,
        'skipIds': skipIds,
        'resumeOffsets': resumeOffsets,
        if (batchId != null) 'batchId': batchId,
      };

  factory FileListAckMessage.fromJson(Map<String, dynamic> json) {
    final offsetsRaw = json['resumeOffsets'] as Map<String, dynamic>? ?? {};
    return FileListAckMessage(
      skipIds: (json['skipIds'] as List<dynamic>?)
              ?.map((e) => e as String)
              .toList() ??
          [],
      resumeOffsets: offsetsRaw.map(
        (k, v) => MapEntry(k, (v as num).toInt()),
      ),
      batchId: json['batchId'] as String?,
    );
  }
}

/// 传输取消（手机端放弃/停止/取消）
class TransferCancelMessage implements PhotoMateMessage {
  TransferCancelMessage({
    this.reason = 'user_cancelled',
    this.batchId,
    this.fileId,
  });

  final String reason;
  final String? batchId;
  final String? fileId;

  @override
  String get type => MessageType.transferCancel;

  @override
  Map<String, dynamic> toJson() => {
        'type': type,
        'reason': reason,
        if (batchId != null) 'batchId': batchId,
        if (fileId != null) 'fileId': fileId,
      };

  factory TransferCancelMessage.fromJson(Map<String, dynamic> json) {
    return TransferCancelMessage(
      reason: json['reason'] as String? ?? 'user_cancelled',
      batchId: json['batchId'] as String?,
      fileId: json['fileId'] as String?,
    );
  }
}

/// 传输完成通知
class TransferCompleteMessage implements PhotoMateMessage {
  TransferCompleteMessage({
    required this.fileCount,
    required this.totalBytes,
    this.batchId,
  });

  final int fileCount;
  final int totalBytes;
  final String? batchId;

  @override
  String get type => MessageType.transferComplete;

  @override
  Map<String, dynamic> toJson() => {
        'type': type,
        'fileCount': fileCount,
        'totalBytes': totalBytes,
        if (batchId != null) 'batchId': batchId,
      };

  factory TransferCompleteMessage.fromJson(Map<String, dynamic> json) {
    return TransferCompleteMessage(
      fileCount: json['fileCount'] as int,
      totalBytes: json['totalBytes'] as int,
      batchId: json['batchId'] as String?,
    );
  }
}

/// 单文件保存完成（含电脑端路径）
class FileCompleteMessage implements PhotoMateMessage {
  FileCompleteMessage({
    required this.fileId,
    required this.fileName,
    required this.savedPath,
    required this.filesCompleted,
    required this.filesTotal,
    this.fileSize = 0,
    this.mimeType,
  });

  final String fileId;
  final String fileName;
  final String savedPath;
  final int filesCompleted;
  final int filesTotal;
  final int fileSize;
  final String? mimeType;

  @override
  String get type => MessageType.fileComplete;

  @override
  Map<String, dynamic> toJson() => {
        'type': type,
        'fileId': fileId,
        'fileName': fileName,
        'savedPath': savedPath,
        'filesCompleted': filesCompleted,
        'filesTotal': filesTotal,
        if (fileSize > 0) 'fileSize': fileSize,
        if (mimeType != null) 'mimeType': mimeType,
      };

  factory FileCompleteMessage.fromJson(Map<String, dynamic> json) {
    return FileCompleteMessage(
      fileId: json['fileId']?.toString() ?? '',
      fileName: json['fileName']?.toString() ?? '',
      savedPath: json['savedPath']?.toString() ?? '',
      filesCompleted: (json['filesCompleted'] as num?)?.toInt() ?? 0,
      filesTotal: (json['filesTotal'] as num?)?.toInt() ?? 0,
      fileSize: (json['fileSize'] as num?)?.toInt() ?? 0,
      mimeType: json['mimeType']?.toString(),
    );
  }
}

/// 归档通知
class ArchiveNotifyMessage implements PhotoMateMessage {
  ArchiveNotifyMessage({
    required this.archivePath,
    required this.fileCount,
    this.yearMonth,
  });

  final String archivePath;
  final int fileCount;
  final String? yearMonth;

  @override
  String get type => MessageType.archiveNotify;

  @override
  Map<String, dynamic> toJson() => {
        'type': type,
        'archivePath': archivePath,
        'fileCount': fileCount,
        if (yearMonth != null) 'yearMonth': yearMonth,
      };

  factory ArchiveNotifyMessage.fromJson(Map<String, dynamic> json) {
    return ArchiveNotifyMessage(
      archivePath: json['archivePath'] as String,
      fileCount: json['fileCount'] as int,
      yearMonth: json['yearMonth'] as String?,
    );
  }
}
