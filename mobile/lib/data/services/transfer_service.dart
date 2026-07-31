import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:photomate_protocol/photomate_protocol.dart';

import '../../core/di/service_locator.dart';
import '../../core/i18n/l10n.dart';
import '../../core/utils/transfer_logger.dart';
import '../../domain/entities/media_entity.dart';
import '../local/resume_store.dart';
import '../local/transfer_state_store.dart';
import 'file_chunk_stream.dart';

extension _FirstOrNull<E> on Iterable<E> {
  E? get firstOrNull {
    final it = iterator;
    return it.moveNext() ? it.current : null;
  }
}

/// TCP 无损文件传输（断点续传 + 增量 + 自动重连）
class TransferService {
  TransferService({
    required this.deviceId,
    required this.deviceName,
    required this.platform,
  });

  final String deviceId;
  final String deviceName;
  final String platform;

  Socket? _socket;
  Uint8List _rawBuffer = Uint8List(0);
  bool _isTransferring = false;
  bool _isPaused = false;
  bool _startInFlight = false;

  final _progressController =
      StreamController<TransferProgressMessage>.broadcast();
  final _statusController = StreamController<TransferStatus>.broadcast();

  Stream<TransferProgressMessage> get progressStream =>
      _progressController.stream;
  Stream<TransferStatus> get statusStream => _statusController.stream;

  TransferTask? _currentTask;
  int _transferredBytes = 0;
  int _totalBytes = 0;
  DateTime? _startTime;

  List<MediaItem> _pendingFiles = [];
  List<MediaItem> _filesToTransfer = [];
  Map<String, int> _serverOffsets = {};
  DeviceInfo? _activeDevice;
  int _currentFileIndex = 0;
  String? _batchId;
  Completer<FileListAckMessage>? _ackCompleter;
  Completer<void>? _fileCompleteCompleter;
  Completer<void>? _fileSendReadyCompleter;
  String? _awaitingFileId;
  int? _awaitingFileSize;
  String? _currentSendingFileId;
  bool _recoverCurrentFile = false;
  Timer? _heartbeatTimer;
  Timer? _watchdogTimer;
  DateTime? _lastServerActivity;
  int _lastChunkLogAt = 0;
  int _chunksSent = 0;
  DateTime? _lastChunkSentAt;
  Timer? _offsetSaveTimer;
  final Map<String, int> _pendingOffsetSaves = {};
  static const _stallTimeout = Duration(seconds: 90);
  static const _sendStallReconnect = Duration(seconds: 25);
  static const _fileWaitTimeout = Duration(seconds: 120);
  static const _batchCompleteTimeout = Duration(minutes: 3);
  static const _maxFileSendRetries = 3;

  TransferTask? get currentTask => _currentTask;
  bool get isTransferring => _isTransferring;

  void onDiscoveryTransportChanged() {
    if (!_isTransferring) {
      _disconnect();
      _activeDevice = null;
    }
  }

  Future<bool> connect(DeviceInfo device, {bool forceReconnect = false}) async {
    if (!forceReconnect &&
        _socket != null &&
        _activeDevice?.ip == device.ip &&
        _activeDevice?.port == device.port) {
      return true;
    }

    _disconnect();
    _activeDevice = device;

    try {
      _socket = await Socket.connect(
        device.ip,
        device.port,
        timeout: const Duration(seconds: 15),
      );

      _socket!.listen(
        _onData,
        onError: (_) => _handleDisconnect(),
        onDone: () => _handleDisconnect(),
      );

      await _sendHandshake();
      _startHeartbeat();
      ServiceLocator.discoveryService.markTcpConnected(device);
      TransferLogger.instance.info('SEND', 'TCP 已连接', {
        'ip': device.ip,
        'port': device.port,
        'mode': device.transferMode.value,
      });
      return true;
    } catch (e) {
      _socket = null;
      TransferLogger.instance.error('SEND', 'TCP 连接失败', {
        'ip': device.ip,
        'port': device.port,
        'error': e.toString(),
      });
      return false;
    }
  }

  Future<void> _sendHandshake() async {
    _socket?.add(
      MessageCodec.encodeMessage(
        HandshakeMessage(
          deviceId: deviceId,
          deviceName: deviceName,
          platform: platform,
          transferMode: _activeDevice?.transferMode ?? TransferMode.auto,
        ),
      ),
    );
  }

  void _startHeartbeat() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(
      const Duration(milliseconds: PhotoMateConstants.heartbeatIntervalMs),
      (_) => _socket?.add(MessageCodec.encodeJson({'type': MessageType.ping})),
    );
  }

  void _onData(Uint8List data) {
    _rawBuffer = Uint8List.fromList([..._rawBuffer, ...data]);
    _processIncoming();
  }

  int _indexOfDelimiter(Uint8List buffer) {
    for (var i = 0; i < buffer.length; i++) {
      if (buffer[i] == 0x0a) return i;
    }
    return -1;
  }

  void _processIncoming() {
    while (_rawBuffer.isNotEmpty) {
      final idx = _indexOfDelimiter(_rawBuffer);
      if (idx == -1) break;

      final lineBytes = _rawBuffer.sublist(0, idx);
      _rawBuffer = _rawBuffer.sublist(idx + 1);

      if (lineBytes.isEmpty) continue;

      try {
        _handleMessage(
            jsonDecode(utf8.decode(lineBytes)) as Map<String, dynamic>);
      } catch (_) {
        // 跳过无效 JSON 行，继续处理后续消息
        continue;
      }
    }
  }

  void _handleMessage(Map<String, dynamic> json) {
    final type = json['type'] as String?;

    if (type == MessageType.fileComplete) {
      _touchServerActivity();
      TransferLogger.instance.info('SEND', '收到 FILE_COMPLETE', {
        'fileId': json['fileId'],
        'savedPath': json['savedPath'],
      });
      try {
        _handleFileComplete(FileCompleteMessage.fromJson(json));
      } catch (_) {
        _handleFileComplete(
          FileCompleteMessage(
            fileId: json['fileId']?.toString() ?? '',
            fileName: json['fileName']?.toString() ?? '',
            savedPath: json['savedPath']?.toString() ?? '',
            filesCompleted: (json['filesCompleted'] as num?)?.toInt() ?? 0,
            filesTotal: (json['filesTotal'] as num?)?.toInt() ?? 0,
            fileSize: (json['fileSize'] as num?)?.toInt() ?? 0,
            mimeType: json['mimeType']?.toString(),
          ),
        );
      }
      return;
    }

    if (type == MessageType.transferComplete) {
      TransferLogger.instance.info('SEND', '收到 TRANSFER_COMPLETE', json);
      _lastServerActivity = DateTime.now();
      TransferStateStore.clearPendingTransfer();
      _stopWatchdog();
      _finishTransfer();
      return;
    }

    final msg = MessageCodec.parseMessage(json);
    if (msg is FileListAckMessage) {
      _touchServerActivity();
      TransferLogger.instance.info('SEND', '收到 FILE_LIST_ACK', {
        'skipCount': msg.skipIds.length,
        'resumeCount': msg.resumeOffsets.length,
      });
      if (!(_ackCompleter?.isCompleted ?? true)) {
        _ackCompleter!.complete(msg);
      }
      ResumeStore.mergeOffsets(msg.resumeOffsets);
    } else if (msg is TransferProgressMessage) {
      _applyServerProgress(msg);
    } else if (msg is FileCompleteMessage) {
      _handleFileComplete(msg);
    } else if (msg is ArchiveNotifyMessage) {
      _handleArchiveNotify(msg);
    } else if (msg is HandshakeMessage) {
      _lastServerActivity = DateTime.now();
    } else if (json['type'] == MessageType.pong) {
      _touchServerActivity();
    } else if (json['type'] == MessageType.error) {
      final message = json['message'] as String? ?? '电脑端传输错误';
      final fileId = json['fileId']?.toString();
      TransferLogger.instance.error('SEND', '收到电脑端 ERROR', json);
      if (_isTransferring &&
          !_isPaused &&
          fileId != null &&
          (fileId == _currentSendingFileId || fileId == _awaitingFileId)) {
        TransferLogger.instance.warn('SEND', '电脑端报错，准备断点续传/等待确认', {
          'fileId': fileId,
          'resumeOffset': json['resumeOffset'],
          'awaiting': fileId == _awaitingFileId,
        });
        if (fileId == _currentSendingFileId) {
          _recoverCurrentFile = true;
          final resumeOffset = (json['resumeOffset'] as num?)?.toInt();
          if (resumeOffset != null && resumeOffset > 0) {
            _serverOffsets[fileId] = resumeOffset;
            unawaited(ResumeStore.saveOffset(fileId, resumeOffset));
          }
        }
        _socket?.destroy();
        _socket = null;
        return;
      }
      _failTransfer(message);
    }
  }

  void _touchServerActivity() {
    _lastServerActivity = DateTime.now();
  }

  void _scheduleOffsetSave(String fileId, int offset) {
    _pendingOffsetSaves[fileId] = offset;
    _offsetSaveTimer?.cancel();
    _offsetSaveTimer = Timer(const Duration(seconds: 1), () {
      unawaited(_flushPendingOffsetSaves());
    });
  }

  Future<void> _flushPendingOffsetSaves() async {
    _offsetSaveTimer?.cancel();
    _offsetSaveTimer = null;
    if (_pendingOffsetSaves.isEmpty) return;
    final batch = Map<String, int>.from(_pendingOffsetSaves);
    _pendingOffsetSaves.clear();
    for (final entry in batch.entries) {
      await ResumeStore.saveOffset(entry.key, entry.value);
    }
  }

  Future<void> _pipeSendChunkStream(
      Socket socket, Stream<Uint8List> stream) async {
    _pauseHeartbeatForSend();
    try {
      await for (final chunk in stream) {
        if (_isPaused) {
          throw StateError('传输已暂停');
        }
        if (_recoverCurrentFile || _socket == null || _socket != socket) {
          throw const SocketException('连接中断');
        }

        socket.add(chunk);
        await socket.flush().timeout(
              const Duration(seconds: 90),
              onTimeout: () => throw const SocketException('发送缓冲区超时'),
            );
        await Future<void>.delayed(Duration.zero);
      }
    } finally {
      _resumeHeartbeatAfterSend();
    }
  }

  void _pauseHeartbeatForSend() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
  }

  void _resumeHeartbeatAfterSend() {
    if (_socket != null && _heartbeatTimer == null) {
      _startHeartbeat();
    }
  }

  void _startWatchdog() {
    _watchdogTimer?.cancel();
    _lastServerActivity = DateTime.now();
    _watchdogTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (!_isTransferring || _isPaused) return;
      final last = _lastServerActivity;
      if (last == null) return;
      if (DateTime.now().difference(last) > _stallTimeout) {
        TransferLogger.instance.error('SEND', '传输停滞 watchdog 触发', {
          'stallSeconds': _stallTimeout.inSeconds,
          'lastServerActivity': last.toIso8601String(),
          'awaitingFileId': _awaitingFileId,
          'currentSendingFileId': _currentSendingFileId,
          'sentBytes': _transferredBytes,
          'totalBytes': _totalBytes,
          'currentFile': _currentTask?.currentFileName,
          'chunksSent': _chunksSent,
        });
        if (_awaitingFileId != null && _currentSendingFileId == null) {
          unawaited(_tryReconnectForAwaitingComplete());
          _lastServerActivity = DateTime.now();
          return;
        }
        if (_currentSendingFileId != null) {
          _recoverCurrentFile = true;
          _socket?.destroy();
          _socket = null;
          _lastServerActivity = DateTime.now();
          return;
        }
        _failTransfer(L10n.t('err.transfer_fail', {
          'Error': '电脑端超过 ${_stallTimeout.inSeconds} 秒无响应，请检查 WiFi/数据线连接',
        }));
      } else if (_currentSendingFileId != null &&
          _lastChunkSentAt != null &&
          DateTime.now().difference(_lastChunkSentAt!) > _sendStallReconnect) {
        TransferLogger.instance.warn('SEND', '发送停滞，触发断点重连', {
          'currentSendingFileId': _currentSendingFileId,
          'lastChunkSentAt': _lastChunkSentAt!.toIso8601String(),
          'chunksSent': _chunksSent,
        });
        _recoverCurrentFile = true;
        _socket?.destroy();
        _socket = null;
        _lastServerActivity = DateTime.now();
      }
    });
  }

  void _stopWatchdog() {
    _watchdogTimer?.cancel();
    _watchdogTimer = null;
  }

  void _resetBatchSessionState() {
    _stopWatchdog();
    unawaited(_flushPendingOffsetSaves());
    _ackCompleter = null;
    if (_fileCompleteCompleter != null &&
        !_fileCompleteCompleter!.isCompleted) {
      _fileCompleteCompleter!.completeError('batch_reset');
    }
    _fileCompleteCompleter = null;
    _awaitingFileId = null;
    _awaitingFileSize = null;
    _serverOffsets = {};
    _pendingFiles = [];
    _filesToTransfer = [];
    _currentFileIndex = 0;
    _transferredBytes = 0;
    _totalBytes = 0;
    _rawBuffer = Uint8List(0);
  }

  void _beginTask({
    required String batchId,
    required List<MediaItem> files,
    String currentFileName = '',
  }) {
    _currentTask = TransferTask(
      id: batchId,
      files: files,
      status: TransferStatus.preparing,
      filesTotal: files.length,
      filesCompleted: 0,
      currentFileName: currentFileName,
    );
    _statusController.add(TransferStatus.preparing);
  }

  void _failTransfer(String message) {
    if (_currentTask?.status == TransferStatus.completed) {
      TransferLogger.instance.warn('SEND', '忽略传输失败（批次已成功完成）', {
        'message': message,
      });
      return;
    }
    TransferLogger.instance.error('SEND', '传输失败', {
      'message': message,
      'awaitingFileId': _awaitingFileId,
      'sentBytes': _transferredBytes,
      'totalBytes': _totalBytes,
      'fileIndex': _currentFileIndex,
      'logPath': TransferLogger.instance.logPath,
    });
    _stopWatchdog();
    if (_fileCompleteCompleter != null &&
        !_fileCompleteCompleter!.isCompleted) {
      _fileCompleteCompleter!.completeError(message);
    }
    _fileCompleteCompleter = null;
    _awaitingFileId = null;
    _awaitingFileSize = null;
    _isTransferring = false;
    _isPaused = false;
    if (_currentTask != null) {
      _currentTask!.status = TransferStatus.failed;
      _currentTask!.errorMessage = message;
      _currentTask!.currentFileName = message;
    } else {
      _currentTask = TransferTask(
        id: _batchId ?? DateTime.now().millisecondsSinceEpoch.toString(),
        files: const [],
        status: TransferStatus.failed,
        errorMessage: message,
        currentFileName: message,
      );
    }
    _statusController.add(TransferStatus.failed);
  }

  Future<List<MediaItem>> _prepareTransferFiles(List<MediaItem> files) async {
    await ServiceLocator.mediaRepository.resolveMediaItems(files, force: true);
    final ready = files.where((f) => f.isResolved).toList();
    final skipped = files.length - ready.length;
    if (skipped > 0 && _currentTask != null) {
      _currentTask!.currentFileName = L10n.t('err.prep_fail');
    }
    for (final item in ready) {
      if (item.hash == null) {
        item.hash = await computeFileHash(item.path);
      }
    }
    return ready;
  }

  void _beginAwaitFileComplete(String fileId, {required int fileSize}) {
    if (_fileCompleteCompleter != null &&
        !_fileCompleteCompleter!.isCompleted) {
      _fileCompleteCompleter!.completeError('被新文件等待取代');
    }
    _awaitingFileId = fileId;
    _awaitingFileSize = fileSize;
    _fileCompleteCompleter = Completer<void>();
    TransferLogger.instance.info('SEND', '已注册 FILE_COMPLETE 等待（发送前）', {
      'fileId': fileId,
      'fileSize': fileSize,
    });
  }

  Future<void> _tryReconnectForAwaitingComplete() async {
    final fileId = _awaitingFileId;
    if (fileId == null || _activeDevice == null) return;
    final fileSize = _awaitingFileSize ?? 0;
    TransferLogger.instance.warn('SEND', '等待落盘超时，重连查询 FILE_COMPLETE', {
      'fileId': fileId,
      'fileSize': fileSize,
    });
    if (await _reconnectDuringTransfer()) {
      await _requestFileCompleteIfReady(fileId, fileSize);
    }
  }

  bool _isBatchTransferFinished() {
    return !_isTransferring || _currentTask?.status == TransferStatus.completed;
  }

  Future<void> _awaitFileCompleteDone(String fileId,
      {required int fileSize}) async {
    final deadline = DateTime.now().add(_fileWaitTimeout);
    var fileCompleteReceived = false;

    while (DateTime.now().isBefore(deadline)) {
      if (_isBatchTransferFinished()) {
        TransferLogger.instance.info('SEND', '批次已完成，结束 FILE_COMPLETE 等待', {
          'fileId': fileId,
        });
        return;
      }

      final completer = _fileCompleteCompleter;
      if (completer == null || _awaitingFileId != fileId) {
        // TRANSFER_COMPLETE 可能在 await 期间先到达并清理了等待状态
        if (fileCompleteReceived || _isBatchTransferFinished()) {
          return;
        }
        throw StateError('内部错误: FILE_COMPLETE 等待未注册');
      }

      if (completer.isCompleted) {
        fileCompleteReceived = true;
        TransferLogger.instance.info('SEND', '收到 FILE_COMPLETE，可传下一文件', {
          'fileId': fileId,
        });
        break;
      }

      if (_socket == null && _activeDevice != null) {
        if (await _reconnectDuringTransfer()) {
          await _requestFileCompleteIfReady(fileId, fileSize);
        }
      }

      final remaining = deadline.difference(DateTime.now());
      if (remaining <= Duration.zero) break;

      final slice = remaining < const Duration(seconds: 5)
          ? remaining
          : const Duration(seconds: 5);

      try {
        await completer.future.timeout(slice);
        fileCompleteReceived = true;
      } on TimeoutException {
        continue;
      }
    }

    if (_isBatchTransferFinished() || fileCompleteReceived) {
      return;
    }

    final completed = _fileCompleteCompleter?.isCompleted == true;
    if (!completed) {
      TransferLogger.instance.error('SEND', '等待 FILE_COMPLETE 超时', {
        'fileId': fileId,
        'sentBytes': _transferredBytes,
        'totalBytes': _totalBytes,
        'chunksSent': _chunksSent,
        'lastServerActivity': _lastServerActivity?.toIso8601String(),
        'logPath': TransferLogger.instance.logPath,
      });
      throw StateError(L10n.t('err.pc_no_confirm'));
    }

    if (_awaitingFileId == fileId) {
      _awaitingFileId = null;
      _awaitingFileSize = null;
    }
    _fileCompleteCompleter = null;
  }

  Future<void> _requestFileCompleteIfReady(String fileId, int fileSize) async {
    TransferLogger.instance.info('SEND', '查询电脑端文件落盘状态', {
      'fileId': fileId,
      'fileSize': fileSize,
    });
    _socket?.add(
      MessageCodec.encodeMessage(
        ResumeRequestMessage(fileId: fileId, offset: fileSize),
      ),
    );
  }

  Future<bool> _reconnectDuringTransfer() async {
    if (_activeDevice == null) return false;
    TransferLogger.instance.warn('SEND', '传输连接中断，尝试重连', {
      'fileIndex': _currentFileIndex,
      'awaitingFileId': _awaitingFileId,
    });
    for (var attempt = 0; attempt < 5; attempt++) {
      if (await connect(_activeDevice!, forceReconnect: true)) {
        TransferLogger.instance
            .info('SEND', '传输重连成功', {'attempt': attempt + 1});
        _lastServerActivity = DateTime.now();
        return true;
      }
      await Future<void>.delayed(Duration(seconds: 1 + attempt));
    }
    return false;
  }

  Future<void> _waitForBatchComplete() async {
    final deadline = DateTime.now().add(_batchCompleteTimeout);
    while (_isTransferring && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      if (_currentTask?.status == TransferStatus.completed) return;
    }
    if (_isTransferring) {
      throw StateError('等待电脑完成整批传输超时');
    }
  }

  void _applyServerProgress(TransferProgressMessage msg,
      {bool touchActivity = true}) {
    if (touchActivity) {
      _touchServerActivity();
    }

    final totalBytes = msg.totalBytes > 0
        ? msg.totalBytes
        : (_totalBytes > 0 ? _totalBytes : msg.totalBytes);
    final transferredBytes = totalBytes > 0
        ? msg.transferredBytes.clamp(0, totalBytes)
        : msg.transferredBytes.clamp(0, 1 << 62);
    final normalized = TransferProgressMessage(
      fileId: msg.fileId,
      transferredBytes: transferredBytes,
      totalBytes: totalBytes,
      speed: msg.speed,
      eta: msg.eta,
      filesCompleted: msg.filesCompleted,
      filesTotal: msg.filesTotal,
      currentFileName: msg.currentFileName,
    );

    _transferredBytes = transferredBytes;
    _totalBytes = totalBytes > 0 ? totalBytes : _totalBytes;
    _progressController.add(normalized);

    final task = _currentTask;
    if (task == null) return;

    final byteProgress =
        totalBytes > 0 ? transferredBytes / totalBytes : normalized.progress;
    final nextProgress = byteProgress.clamp(0.0, 1.0);
    task.progress = nextProgress > task.progress ? nextProgress : task.progress;
    task.transferredBytes = transferredBytes;
    task.totalBytes = totalBytes > 0 ? totalBytes : task.totalBytes;
    if (msg.filesCompleted != null) {
      task.filesCompleted = msg.filesCompleted!;
    }
    if (msg.filesTotal != null) {
      task.filesTotal = msg.filesTotal!;
    }
    if (msg.currentFileName != null && msg.currentFileName!.isNotEmpty) {
      task.currentFileName = msg.currentFileName!;
    }
  }

  int _completedBatchBytes(int completedCount) {
    final count = completedCount.clamp(0, _filesToTransfer.length);
    return _filesToTransfer.take(count).fold<int>(0, (sum, f) => sum + f.size);
  }

  void _handleFileComplete(FileCompleteMessage msg) {
    _touchServerActivity();
    final task = _currentTask;
    if (task == null) return;

    task.filesCompleted = msg.filesCompleted;
    task.filesTotal = msg.filesTotal;
    task.lastSavedPath = msg.savedPath;
    task.currentFileName = msg.fileName;
    task.isIncrementalScan = false;

    if ((task.archiveRootPath == null || task.archiveRootPath!.isEmpty) &&
        msg.savedPath.isNotEmpty) {
      task.archiveRootPath = _parentDir(msg.savedPath);
    }

    final isVideo = (msg.mimeType?.startsWith('video/') ?? false) ||
        msg.fileName.toLowerCase().endsWith('.mp4') ||
        msg.fileName.toLowerCase().endsWith('.mov');

    task.backedUpFiles.add(
      BackedUpFileEntry(
        name: msg.fileName,
        savedPath: msg.savedPath,
        isVideo: isVideo,
      ),
    );
    if (task.backedUpFiles.length > 50) {
      task.backedUpFiles.removeAt(0);
    }

    final batchTotal = _totalBytes > 0 ? _totalBytes : 1;
    final completedCount = msg.filesCompleted;
    final batchCount = msg.filesTotal;
    final batchBytes = batchCount > 0 && completedCount >= batchCount
        ? batchTotal
        : _completedBatchBytes(completedCount).clamp(0, batchTotal);

    _applyServerProgress(
      TransferProgressMessage(
        fileId: msg.fileId,
        transferredBytes: batchBytes,
        totalBytes: batchTotal,
        filesCompleted: completedCount,
        filesTotal: batchCount,
        currentFileName: msg.fileName,
      ),
    );

    if (_awaitingFileId != null &&
        msg.fileId.toString() == _awaitingFileId.toString() &&
        _fileCompleteCompleter != null &&
        !_fileCompleteCompleter!.isCompleted) {
      TransferLogger.instance.info('SEND', 'FILE_COMPLETE 匹配当前等待', {
        'fileId': msg.fileId,
        'savedPath': msg.savedPath,
      });
      _fileCompleteCompleter!.complete();
    } else if (_awaitingFileId != null) {
      TransferLogger.instance.warn('SEND', '收到 FILE_COMPLETE 但与当前等待不匹配', {
        'awaitingFileId': _awaitingFileId,
        'receivedFileId': msg.fileId,
      });
    }
  }

  void _handleArchiveNotify(ArchiveNotifyMessage msg) {
    _currentTask?.archiveRootPath = msg.archivePath;
    if (_currentTask != null) {
      _statusController.add(_currentTask!.status);
    }
  }

  String _parentDir(String path) {
    final normalized = path.replaceAll('\\', '/');
    final idx = normalized.lastIndexOf('/');
    return idx > 0 ? normalized.substring(0, idx) : path;
  }

  Future<void> startTransfer(List<MediaItem> files, DeviceInfo device) async {
    if (_isTransferring && !_isPaused) return;
    if (_startInFlight) return;
    _startInFlight = true;

    _resetBatchSessionState();
    _batchId = DateTime.now().millisecondsSinceEpoch.toString();
    _beginTask(batchId: _batchId!, files: files);
    _isTransferring = true;
    _isPaused = false;
    _chunksSent = 0;

    TransferLogger.instance.info('SEND', '开始批次传输', {
      'batchId': _batchId,
      'fileCount': files.length,
      'deviceIp': device.ip,
      'logPath': TransferLogger.instance.logPath,
    });

    try {
      _activeDevice = device;
      _disconnect();
      if (!await connect(device, forceReconnect: true)) {
        _failTransfer(L10n.t('err.connect_fail'));
        return;
      }

      final readyFiles = await _prepareTransferFiles(files);
      if (readyFiles.isEmpty) {
        _failTransfer(L10n.t('err.no_files'));
        return;
      }

      _pendingFiles = readyFiles;
      _currentFileIndex = 0;
      _currentTask?.status = TransferStatus.transferring;
      _currentTask?.filesTotal = readyFiles.length;

      await TransferStateStore.savePendingTransfer(
        batchId: _batchId!,
        fileIds: readyFiles.map((f) => f.id).toList(),
        deviceIp: device.ip,
        devicePort: device.port,
        transferMode: device.transferMode.value,
        deviceId: device.deviceId,
        deviceName: device.deviceName,
        devicePlatform: device.platform,
      );

      _statusController.add(TransferStatus.transferring);
      _startWatchdog();
      await _prepareAndTransfer(sendFileList: true);
    } catch (e) {
      _failTransfer(L10n.t('err.transfer_fail', {'Error': '$e'}));
    } finally {
      _startInFlight = false;
    }
  }

  Future<void> _prepareAndTransfer({required bool sendFileList}) async {
    if (sendFileList) {
      final ack = await _requestFileListAck();
      _serverOffsets = ack.resumeOffsets;

      final skipSet = ack.skipIds.toSet();
      for (final item in _pendingFiles) {
        if (skipSet.contains(item.id)) {
          item.transferred = true;
          if (item.hash != null) {
            await TransferStateStore.addSyncedHash(item.hash!);
          }
          await TransferStateStore.addSyncedAssetId(item.id);
        }
      }

      _filesToTransfer =
          _pendingFiles.where((f) => !skipSet.contains(f.id)).toList();

      if (_filesToTransfer.isEmpty) {
        await TransferStateStore.clearPendingTransfer();
        _finishTransfer(allSkipped: true);
        return;
      }

      _totalBytes = _filesToTransfer.fold(0, (sum, f) => sum + f.size);
      _transferredBytes = 0;
      _startTime = DateTime.now();
      _currentTask?.totalBytes = _totalBytes;
      _currentTask?.filesTotal = _filesToTransfer.length;
      _currentTask?.filesCompleted = 0;
      _currentTask?.isIncrementalScan = false;
      _currentFileIndex = 0;
    }

    await _transferFilesFromIndex(_currentFileIndex);
  }

  Future<FileListAckMessage> _requestFileListAck() async {
    for (var attempt = 0; attempt < 2; attempt++) {
      _ackCompleter = Completer<FileListAckMessage>();

      _socket?.add(
        MessageCodec.encodeMessage(
          FileListMessage(
            files: _pendingFiles.map((f) => f.toFileMeta()).toList(),
            incremental: true,
            batchId: _batchId,
          ),
        ),
      );

      try {
        return await _ackCompleter!.future.timeout(const Duration(seconds: 15));
      } on TimeoutException {
        TransferLogger.instance
            .warn('SEND', 'FILE_LIST_ACK 超时', {'attempt': attempt});
        if (attempt == 0 && _activeDevice != null) {
          await connect(_activeDevice!, forceReconnect: true);
          continue;
        }
        throw StateError('电脑未响应文件列表，请确认连接正常');
      }
    }
    throw StateError('电脑未响应文件列表');
  }

  Future<void> _transferFilesFromIndex(int startIndex) async {
    for (var i = startIndex; i < _filesToTransfer.length; i++) {
      if (_isPaused) {
        _currentFileIndex = i;
        _currentTask?.status = TransferStatus.paused;
        _statusController.add(TransferStatus.paused);
        return;
      }

      if (_socket == null && _activeDevice != null) {
        if (!await _reconnect()) {
          _currentFileIndex = i;
          _failTransfer(L10n.t('err.connect_fail'));
          return;
        }
      }

      _currentFileIndex = i;
      var fileAttempts = 0;
      while (true) {
        try {
          final file = _filesToTransfer[i];
          _beginAwaitFileComplete(file.id, fileSize: file.size);
          TransferLogger.instance.info('SEND', '开始上传文件', {
            'index': i + 1,
            'total': _filesToTransfer.length,
            'fileId': file.id,
            'name': file.name,
            'attempt': fileAttempts + 1,
          });
          await _transferFile(file);
          await _flushPendingOffsetSaves();
          await _awaitFileCompleteDone(file.id, fileSize: file.size);
          await ResumeStore.clearOffset(file.id);
          break;
        } catch (e) {
          if (_isBatchTransferFinished()) {
            return;
          }
          fileAttempts++;
          _currentSendingFileId = null;
          if (fileAttempts < _maxFileSendRetries &&
              (_recoverCurrentFile || e is SocketException)) {
            _recoverCurrentFile = false;
            TransferLogger.instance.warn('SEND', '文件上传失败，准备重试', {
              'fileId': _filesToTransfer[i].id,
              'attempt': fileAttempts,
              'error': e.toString(),
            });
            if (_socket == null && _activeDevice != null) {
              await _reconnectDuringTransfer();
            }
            continue;
          }
          _failTransfer(L10n.t('err.transfer_fail', {
            'Error': '${_filesToTransfer[i].name}: $e',
          }));
          return;
        }
      }
      _filesToTransfer[i].transferred = true;
      if (_filesToTransfer[i].hash != null) {
        await TransferStateStore.addSyncedHash(_filesToTransfer[i].hash!);
      }
      await TransferStateStore.addSyncedAssetId(_filesToTransfer[i].id);
    }

    try {
      await _waitForBatchComplete();
    } catch (e) {
      _failTransfer(L10n.t('err.transfer_fail', {'Error': '$e'}));
    }
  }

  Future<bool> _reconnect() async {
    if (_activeDevice == null) return false;
    for (var attempt = 0; attempt < 3; attempt++) {
      if (await connect(_activeDevice!, forceReconnect: true)) return true;
      await Future<void>.delayed(Duration(seconds: 1 + attempt));
    }
    return false;
  }

  void _finishTransfer({bool allSkipped = false}) {
    _stopWatchdog();
    _fileCompleteCompleter = null;
    _awaitingFileId = null;
    _awaitingFileSize = null;
    _isTransferring = false;
    _isPaused = false;
    _currentFileIndex = 0;
    _ackCompleter = null;
    _currentTask?.status = TransferStatus.completed;
    _currentTask?.progress = 1.0;
    _currentTask?.transferredBytes = _totalBytes;
    _currentTask?.totalBytes = _totalBytes;
    _currentTask?.errorMessage = null;
    if (allSkipped) {
      _currentTask?.currentFileName = L10n.t('err.all_backed');
    }
    _statusController.add(TransferStatus.completed);
  }

  Future<void> _announceFileStart(
    MediaItem file,
    int resumeFrom,
    int fileSize,
  ) async {
    _socket?.add(
      MessageCodec.encodeMessage(
        FileStartMessage(
          file: file.toFileMeta().copyWith(transferredBytes: resumeFrom),
          resumeFrom: resumeFrom,
        ),
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    TransferLogger.instance.info('SEND', '发送 FILE_START', {
      'fileId': file.id,
      'fileName': file.name,
      'fileSize': fileSize,
      'resumeFrom': resumeFrom,
    });
  }

  Future<void> _transferFile(MediaItem file) async {
    if (!file.isResolved) {
      await ServiceLocator.mediaRepository.resolveMediaItems([file]);
    }

    final fileData = File(file.path);
    if (!file.isResolved || !await fileData.exists()) {
      throw StateError('无法读取文件 ${file.name}');
    }

    var resumeFrom =
        _serverOffsets[file.id] ?? await ResumeStore.getOffset(file.id);

    final fileSize = await fileData.length();
    if (fileSize > 0) {
      file.size = fileSize;
    }

    if (resumeFrom > fileSize) {
      resumeFrom = 0;
      await ResumeStore.clearOffset(file.id);
    }

    _currentTask?.currentFileName = file.name;
    _currentTask?.filesTotal = _filesToTransfer.length;

    await _announceFileStart(file, resumeFrom, fileSize);

    _chunksSent = 0;
    _lastChunkLogAt = 0;
    _lastChunkSentAt = DateTime.now();
    _currentSendingFileId = file.id;
    _recoverCurrentFile = false;

    if (fileSize == 0) {
      _currentSendingFileId = null;
      return;
    }

    try {
      while (resumeFrom < fileSize) {
        if (_isPaused) return;

        if (_recoverCurrentFile || _socket == null) {
          if (!await _reconnectDuringTransfer()) {
            throw const SocketException('连接中断');
          }
          final saved = await ResumeStore.getOffset(file.id);
          if (saved > resumeFrom && saved < fileSize) {
            resumeFrom = saved;
          }
          await _announceFileStart(file, resumeFrom, fileSize);
          _recoverCurrentFile = false;
        }

        final socket = _socket;
        if (socket == null) {
          throw const SocketException('连接中断');
        }

        final streamStart = resumeFrom;
        try {
          TransferLogger.instance.info('SEND', 'pipe 发送文件块流', {
            'fileId': file.id,
            'resumeFrom': streamStart,
            'fileSize': fileSize,
          });

          await _pipeSendChunkStream(
            socket,
            createFileChunkSendStream(
              fileId: file.id,
              file: fileData,
              startOffset: streamStart,
              fileSize: fileSize,
              chunkSize: PhotoMateConstants.chunkSize,
              isPaused: () => _isPaused,
              onChunk: (offset, chunkLen, sentTotal, isLast) {
                _chunksSent++;
                _lastChunkSentAt = DateTime.now();
                final now = DateTime.now().millisecondsSinceEpoch;
                if (isLast || now - _lastChunkLogAt >= 2000) {
                  _lastChunkLogAt = now;
                  TransferLogger.instance.info(
                    'SEND',
                    isLast ? '发送最后一块' : '发送进度',
                    {
                      'fileId': file.id,
                      'offset': offset,
                      'chunkLen': chunkLen,
                      'sent': sentTotal,
                      'total': fileSize,
                      'isLast': isLast,
                      'chunksSent': _chunksSent,
                    },
                  );
                }
                _emitLocalProgress(file.id, file.name, sentTotal, fileSize);
                _scheduleOffsetSave(file.id, sentTotal);
              },
            ),
          );
          resumeFrom = fileSize;
          break;
        } on SocketException {
          _socket = null;
          _recoverCurrentFile = true;
          final saved = await ResumeStore.getOffset(file.id);
          if (saved > resumeFrom && saved < fileSize) {
            resumeFrom = saved;
          }
          TransferLogger.instance.warn('SEND', 'pipe 发送中断，从断点续传', {
            'fileId': file.id,
            'resumeFrom': resumeFrom,
          });
        } catch (e) {
          if (_recoverCurrentFile || _socket == null) {
            final saved = await ResumeStore.getOffset(file.id);
            if (saved > resumeFrom && saved < fileSize) {
              resumeFrom = saved;
            }
            continue;
          }
          rethrow;
        }
      }
    } finally {
      _currentSendingFileId = null;
    }
  }

  void _emitLocalProgress(
    String fileId,
    String fileName,
    int fileBytes,
    int fileSize,
  ) {
    final task = _currentTask;
    final batchTotal = _totalBytes > 0 ? _totalBytes : fileSize;
    final completedBytes = _completedBatchBytes(task?.filesCompleted ?? 0);
    final batchTransferred = (completedBytes + fileBytes).clamp(0, batchTotal);

    _applyServerProgress(
      TransferProgressMessage(
        fileId: fileId,
        transferredBytes: batchTransferred,
        totalBytes: batchTotal,
        filesCompleted: task?.filesCompleted ?? 0,
        filesTotal: _filesToTransfer.length,
        currentFileName: fileName,
      ),
      touchActivity: false,
    );
  }

  Future<void> resumeTransfer() async {
    if (!_isPaused || _activeDevice == null) return;
    _isPaused = false;
    _currentTask?.status = TransferStatus.transferring;
    _statusController.add(TransferStatus.transferring);

    if (_socket == null) await connect(_activeDevice!);
    await _transferFilesFromIndex(_currentFileIndex);
  }

  void pause() {
    if (!_isTransferring) return;
    _isPaused = true;
    _sendTransferCancel('paused');
  }

  Future<void> cancel() async {
    _stopWatchdog();
    final wasTransferring = _isTransferring;
    final fileIds = <String>{
      ..._filesToTransfer.map((f) => f.id),
      ..._pendingFiles.map((f) => f.id),
      if (_currentSendingFileId != null) _currentSendingFileId!,
    };
    _isTransferring = false;
    _isPaused = false;
    _currentFileIndex = 0;
    _pendingFiles = [];
    _filesToTransfer = [];
    _currentTask = null;
    TransferStateStore.clearPendingTransfer();

    if (wasTransferring && _socket != null) {
      try {
        _sendTransferCancel('user_cancelled');
        await _socket!.flush().timeout(
              const Duration(milliseconds: 200),
              onTimeout: () {},
            );
      } catch (_) {
        // 忽略 flush 失败，仍断开连接
      }
    }

    for (final fileId in fileIds) {
      await ResumeStore.clearOffset(fileId);
    }

    _disconnect();
    _statusController.add(TransferStatus.idle);
  }

  void _sendTransferCancel(String reason) {
    final socket = _socket;
    if (socket == null) return;
    try {
      socket.add(
        MessageCodec.encodeJson({
          'type': MessageType.transferCancel,
          'reason': reason,
          if (_batchId != null) 'batchId': _batchId,
          if (_currentSendingFileId != null) 'fileId': _currentSendingFileId,
        }),
      );
    } catch (_) {
      // socket 已关闭
    }
  }

  void _handleDisconnect() {
    _heartbeatTimer?.cancel();
    _socket?.destroy();
    _socket = null;
    if (_isTransferring && !_isPaused) {
      TransferLogger.instance.warn('SEND', '传输连接断开，将在发送循环中重连', {
        'fileIndex': _currentFileIndex,
        'awaitingFileId': _awaitingFileId,
      });
      return;
    }
    _rawBuffer = Uint8List(0);
  }

  void _disconnect() {
    _heartbeatTimer?.cancel();
    _socket?.destroy();
    _socket = null;
    _rawBuffer = Uint8List(0);
  }

  Future<String> computeFileHash(String path) async {
    final digest = await md5.bind(File(path).openRead()).first;
    return digest.toString();
  }

  Future<void> resumePendingTransfer(
    List<MediaItem> files,
    DeviceInfo device,
  ) async {
    final pending = await TransferStateStore.loadPendingTransfer();
    if (pending == null || files.isEmpty) return;
    if (_isTransferring && !_isPaused) return;
    if (_startInFlight) return;
    _startInFlight = true;

    _resetBatchSessionState();
    _batchId = pending['batchId'] as String? ??
        DateTime.now().millisecondsSinceEpoch.toString();
    _beginTask(
      batchId: _batchId!,
      files: files,
      currentFileName: L10n.t('transfer.resuming'),
    );
    _isTransferring = true;
    _isPaused = false;

    try {
      _activeDevice = device;
      _disconnect();
      if (!await connect(device, forceReconnect: true)) {
        _failTransfer(L10n.t('err.resume_fail'));
        return;
      }

      final readyFiles = await _prepareTransferFiles(files);
      if (readyFiles.isEmpty) {
        await TransferStateStore.clearPendingTransfer();
        _failTransfer(L10n.t('err.resume_gone'));
        return;
      }

      _pendingFiles = readyFiles;
      _currentFileIndex = 0;
      _currentTask?.status = TransferStatus.transferring;
      _currentTask?.filesTotal = readyFiles.length;

      _statusController.add(TransferStatus.transferring);
      _startWatchdog();
      await _prepareAndTransfer(sendFileList: true);
    } catch (e) {
      _failTransfer(L10n.t('err.transfer_fail', {'Error': '$e'}));
    } finally {
      _startInFlight = false;
    }
  }

  void dispose() {
    _disconnect();
    _progressController.close();
    _statusController.close();
  }
}
