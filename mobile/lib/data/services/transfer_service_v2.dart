import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:photomate_protocol/photomate_protocol.dart';

import '../../core/di/service_locator.dart';
import '../../core/i18n/l10n.dart';
import '../../core/utils/transfer_logger.dart';
import '../../domain/entities/media_entity.dart';
import '../local/file_hash_cache.dart';
import '../local/incremental_scan_store.dart';
import '../local/transfer_preferences.dart';
import '../local/transfer_state_store.dart';
import '../local/v2_upload_store.dart';
import 'discovery_service.dart';
import 'transfer_speed_probe.dart';
import 'v2_connect_probe.dart';

class _ChunkJob {
  _ChunkJob({
    required this.file,
    required this.index,
    required this.chunkSize,
  });

  final MediaItem file;
  final int index;
  final int chunkSize;
}

class _PcProgress {
  _PcProgress({
    required this.transferredBytes,
    required this.totalBytes,
    required this.progress,
    required this.filesCompleted,
    required this.filesTotal,
    this.currentFileName,
  });

  final int transferredBytes;
  final int totalBytes;
  final double progress;
  final int filesCompleted;
  final int filesTotal;
  final String? currentFileName;
}

class _SignalDispatcher {
  final Map<String, Completer<void>> _chunkAcks = {};
  final Map<String, Completer<Map<String, dynamic>>> _fileCompletes = {};
  Completer<Map<String, dynamic>>? _batchInitAck;
  Completer<Map<String, dynamic>>? _batchComplete;
  Map<String, dynamic>? _earlyBatchInitAck;
  Map<String, dynamic>? _earlyBatchComplete;
  void Function(_PcProgress)? onProgress;
  void Function(String fileId, Map<String, dynamic> json)? onFileCompleteNotify;

  void dispatch(V2Frame frame) {
    switch (frame.type) {
      case V2MessageType.batchInitAck:
        final json = V2Codec.decodeJson(frame.payload);
        if (_batchInitAck != null && !_batchInitAck!.isCompleted) {
          _batchInitAck!.complete(json);
        } else {
          _earlyBatchInitAck = json;
        }
        break;
      case V2MessageType.chunkAck:
        final j = V2Codec.decodeJson(frame.payload);
        final key = '${j['fileId']}:${j['chunkIndex']}';
        final ok = j['ok'] != false;
        final pending = _chunkAcks.remove(key);
        if (pending == null || pending.isCompleted) break;
        if (ok) {
          pending.complete();
        } else {
          pending.completeError(
            TimeoutException('CHUNK_ACK_NACK $key'),
          );
        }
        break;
      case V2MessageType.fileComplete:
        final j = V2Codec.decodeJson(frame.payload);
        final id = j['fileId'] as String;
        _fileCompletes.remove(id)?.complete(j);
        onFileCompleteNotify?.call(id, j);
        break;
      case V2MessageType.progress:
        final j = V2Codec.decodeJson(frame.payload);
        onProgress?.call(_PcProgress(
          transferredBytes: (j['transferredBytes'] as num?)?.toInt() ?? 0,
          totalBytes: (j['totalBytes'] as num?)?.toInt() ?? 0,
          progress: (j['progress'] as num?)?.toDouble() ?? 0,
          filesCompleted: (j['filesCompleted'] as num?)?.toInt() ?? 0,
          filesTotal: (j['filesTotal'] as num?)?.toInt() ?? 0,
          currentFileName: j['currentFileName'] as String?,
        ));
        break;
      case V2MessageType.batchComplete:
        final json = V2Codec.decodeJson(frame.payload);
        if (_batchComplete != null && !_batchComplete!.isCompleted) {
          _batchComplete!.complete(json);
        } else {
          _earlyBatchComplete = json;
        }
        break;
    }
  }

  Future<void> waitChunkAck(String fileId, int index, Duration timeout) {
    final key = '$fileId:$index';
    final c = Completer<void>();
    _chunkAcks[key] = c;
    return c.future.timeout(timeout, onTimeout: () {
      _chunkAcks.remove(key);
      throw TimeoutException('CHUNK_ACK $key');
    });
  }

  void cancelPendingChunkAck(String fileId, int index) {
    _chunkAcks.remove('$fileId:$index');
  }

  Future<Map<String, dynamic>> waitFileComplete(
    String fileId,
    Duration timeout,
  ) {
    final c = Completer<Map<String, dynamic>>();
    _fileCompletes[fileId] = c;
    return c.future.timeout(timeout, onTimeout: () {
      _fileCompletes.remove(fileId);
      throw TimeoutException('FILE_COMPLETE $fileId');
    });
  }

  Future<Map<String, dynamic>> waitBatchInitAck(Duration timeout) {
    final early = _earlyBatchInitAck;
    if (early != null) {
      _earlyBatchInitAck = null;
      return Future.value(early);
    }
    final pending = _batchInitAck;
    if (pending != null && !pending.isCompleted) {
      return pending.future.timeout(timeout, onTimeout: () {
        _batchInitAck = null;
        throw TimeoutException('BATCH_INIT_ACK');
      });
    }
    _batchInitAck = Completer<Map<String, dynamic>>();
    return _batchInitAck!.future.timeout(timeout, onTimeout: () {
      _batchInitAck = null;
      throw TimeoutException('BATCH_INIT_ACK');
    });
  }

  void reset() {
    final progressCb = onProgress;
    final fileCompleteCb = onFileCompleteNotify;
    _earlyBatchInitAck = null;
    _earlyBatchComplete = null;
    if (_batchInitAck != null && !_batchInitAck!.isCompleted) {
      _batchInitAck!.completeError('session reset');
    }
    _batchInitAck = null;
    if (_batchComplete != null && !_batchComplete!.isCompleted) {
      _batchComplete!.completeError('session reset');
    }
    _batchComplete = null;
    for (final c in _chunkAcks.values) {
      if (!c.isCompleted) c.completeError('session reset');
    }
    _chunkAcks.clear();
    for (final c in _fileCompletes.values) {
      if (!c.isCompleted) c.completeError('session reset');
    }
    _fileCompletes.clear();
    onProgress = progressCb;
    onFileCompleteNotify = fileCompleteCb;
  }

  Future<Map<String, dynamic>> waitBatchComplete(Duration timeout) {
    final early = _earlyBatchComplete;
    if (early != null) {
      _earlyBatchComplete = null;
      return Future.value(early);
    }
    _batchComplete = Completer<Map<String, dynamic>>();
    return _batchComplete!.future.timeout(timeout, onTimeout: () {
      _batchComplete = null;
      throw TimeoutException('BATCH_COMPLETE');
    });
  }
}

/// PhotoMate v2：信令 + 数据双通道、分片级断点、多流并行
class TransferServiceV2 {
  TransferServiceV2({
    required this.deviceId,
    required this.deviceName,
    required this.platform,
  });

  final String deviceId;
  final String deviceName;
  final String platform;

  Socket? _signal;
  final List<Socket> _dataSockets = [];
  Uint8List _signalBuf = Uint8List(0);
  String? _sessionToken;
  String? _batchId;
  int _maxStreams = PhotoMateV2Constants.wifiMaxStreams;
  int _parallelStreams = PhotoMateV2Constants.wifiParallelSlow;
  int _localSentBytes = 0;
  int _localSkipBytes = 0;
  DateTime? _lastProgressEmit;
  final Map<String, MediaItem> _batchFileById = {};
  final Set<String> _completedFileIds = {};

  /// 每个文件剩余待确认分片数；降为 0 时更新「已完成文件数」
  final Map<String, int> _fileChunksLeft = {};
  bool _cancelled = false;
  bool _paused = false;
  bool _isTransferring = false;
  bool _signalDataMode = false;
  /// 手机端「强制再次传输并覆盖」：本批次 BATCH_INIT.overwrite=true，并忽略 skipFileIds
  bool _forceRetransfer = false;

  TransferTask? _currentTask;
  final _dispatcher = _SignalDispatcher();
  final _progressController =
      StreamController<TransferProgressMessage>.broadcast();
  final _statusController = StreamController<TransferStatus>.broadcast();
  Timer? _heartbeatTimer;
  bool _signalWriteLock = false;

  DiscoveryService? _discovery;
  StreamSubscription<List<DeviceInfo>>? _deviceSub;
  Timer? _watchdogTimer;
  DateTime? _lastPcActivity;
  bool _awaitingReconnect = false;
  bool _reconnectWakeup = false;

  DeviceInfo? _transferDevice;
  DeviceInfo? _transferWifiFallback;
  List<Map<String, dynamic>> _transferMetas = [];
  int _transferTotalBytes = 0;

  static const _reconnectPollInterval = Duration(seconds: 3);
  static const _stallTimeout = Duration(seconds: 75);

  void attachDiscovery(DiscoveryService discovery) {
    _discovery = discovery;
  }

  void onNetworkRestored() {
    if (!_isTransferring || _cancelled) return;
    _reconnectWakeup = true;
    unawaited(_discovery?.refreshForReconnect());
    TransferLogger.instance.info('V2', '网络已恢复，尝试重连电脑');
  }

  /// WiFi/USB 切换时重置空闲信令连接，传输中会触发重连
  void onDiscoveryTransportChanged() {
    if (!_isTransferring || _cancelled) {
      unawaited(_resetSignal());
      _connectedDeviceIp = null;
      _connectedDevicePort = null;
      _activeSignalIp = null;
      return;
    }
    _reconnectWakeup = true;
    TransferLogger.instance.info('V2', '传输通道切换，尝试重连电脑');
  }

  Stream<TransferProgressMessage> get progressStream =>
      _progressController.stream;
  Stream<TransferStatus> get statusStream => _statusController.stream;
  TransferTask? get currentTask => _currentTask;
  bool get isTransferring => _isTransferring;

  /// 哈希计算阶段标记传输中，避免发现层探活干扰
  void markTransferPrep() {
    _isTransferring = true;
  }

  void endTransferPrep() {
    if (_batchId == null && _currentTask == null) {
      _isTransferring = false;
    }
  }

  Future<bool> connect(
    DeviceInfo device, {
    bool forceReconnect = false,
    DeviceInfo? wifiFallback,
  }) async {
    _wifiFallback = wifiFallback;
    if (!forceReconnect &&
        _signal != null &&
        _sessionToken != null &&
        _connectedDeviceIp == device.ip &&
        _connectedDevicePort == _signalPort(device) &&
        _activeSignalIp != null) {
      return true;
    }

    await _resetSignal();

    final targets = buildV2ConnectTargets(device, wifiFallback: wifiFallback);
    TransferLogger.instance.info('V2', '尝试连接信令', {
      'deviceIp': device.ip,
      'mode': device.transferMode.value,
      'targets': targets.map((t) => '${t.ip}:${t.port}/${t.label}').toList(),
    });
    for (final target in targets) {
      for (var attempt = 0; attempt < 3; attempt++) {
        final ok = await _connectOnce(target, device);
        if (ok) {
          _connectedDeviceIp = device.ip;
          _connectedDevicePort = target.port;
          _activeSignalIp = target.ip;
          TransferLogger.instance.info('V2', '信令已连接', {
            'ip': target.ip,
            'port': target.port,
            'via': target.label,
            'mode': device.transferMode.value,
          });
          return true;
        }
        await Future<void>.delayed(Duration(milliseconds: 250 * (attempt + 1)));
      }
    }
    TransferLogger.instance.error('V2', '所有信令目标均连接失败', {
      'deviceIp': device.ip,
      'mode': device.transferMode.value,
      'targets': targets.map((t) => '${t.ip}:${t.port}/${t.label}').toList(),
    });
    return false;
  }

  String? _connectedDeviceIp;
  int? _connectedDevicePort;
  String? _activeSignalIp;
  DeviceInfo? _wifiFallback;
  int? _pendingIndexEpoch;

  int _signalPort(DeviceInfo device) =>
      buildV2ConnectTargets(device, wifiFallback: _wifiFallback).first.port;

  Future<bool> _connectOnce(V2ConnectTarget target, DeviceInfo device) async {
    Socket? socket;
    StreamSubscription<Uint8List>? subscription;
    try {
      _signalBuf = Uint8List(0);
      _sessionToken = null;

      socket = await Socket.connect(
        target.ip,
        target.port,
        timeout: const Duration(seconds: 12),
      );
      try {
        socket.setOption(SocketOption.tcpNoDelay, true);
      } catch (_) {}

      final handshakeDone = Completer<bool>();

      subscription = socket.listen(
        (data) {
          try {
            _signalBuf = Uint8List.fromList([..._signalBuf, ...data]);
            while (true) {
              final len = _signalBuf.length;
              final (frame, rest) = V2Codec.decodeNext(_signalBuf);
              if (frame == null) break;
              _signalBuf = rest;
              if (frame.type == V2MessageType.handshakeRsp &&
                  !handshakeDone.isCompleted) {
                final json = V2Codec.decodeJson(frame.payload);
                _sessionToken = json['sessionToken'] as String?;
                _maxStreams =
                    (json['maxStreams'] as num?)?.toInt() ?? _maxStreams;
                TransferLogger.instance.info('V2', '收到握手响应', {
                  'ip': target.ip,
                  'port': target.port,
                  'hasToken': _sessionToken != null,
                });
                final epoch = (json['indexEpoch'] as num?)?.toInt() ?? 0;
                _pendingIndexEpoch = epoch > 0 ? epoch : null;
                handshakeDone.complete(_sessionToken != null);
                continue;
              }
              if (handshakeDone.isCompleted) {
                _dispatcher.dispatch(frame);
              }
              if (_signalBuf.length == len) break;
            }
          } catch (e, st) {
            TransferLogger.instance.error('V2', '握手帧解析失败', {
              'ip': target.ip,
              'port': target.port,
              'error': e.toString(),
              'stack': st.toString(),
            });
            if (!handshakeDone.isCompleted) {
              handshakeDone.complete(false);
            }
          }
        },
        onDone: () {
          if (!handshakeDone.isCompleted) handshakeDone.complete(false);
          if (handshakeDone.isCompleted &&
              _isTransferring &&
              !_cancelled &&
              !_awaitingReconnect) {
            _triggerReconnect('signal closed');
          } else {
            _onSignalClosed();
          }
        },
        onError: (e) {
          TransferLogger.instance.error('V2', '信令 socket 错误', {
            'ip': target.ip,
            'port': target.port,
            'error': e.toString(),
          });
          if (!handshakeDone.isCompleted) {
            handshakeDone.complete(false);
          } else if (_isTransferring && !_cancelled && !_awaitingReconnect) {
            _triggerReconnect('signal error: $e');
          }
        },
        cancelOnError: false,
      );

      _signal = socket;

      final sessionId = DateTime.now().millisecondsSinceEpoch.toString();
      final req = {
        'protocolVersion': PhotoMateV2Constants.protocolVersion,
        'deviceId': deviceId,
        'deviceName': deviceName,
        'platform': platform,
        'sessionId': sessionId,
        'networkType': device.transferMode == TransferMode.usb ? 'usb' : 'wifi',
        'freeBytes': 0,
      };
      TransferLogger.instance.info('V2', '发送握手请求', {
        'ip': target.ip,
        'port': target.port,
        'via': target.label,
        'sessionId': sessionId,
      });
      socket.add(
        V2Codec.encodeFrame(
          V2MessageType.handshakeReq,
          V2Codec.encodeJson(req),
        ),
      );
      await socket.flush();

      final ok = await handshakeDone.future.timeout(
        const Duration(seconds: 12),
        onTimeout: () => false,
      );
      if (ok) {
        final epoch = _pendingIndexEpoch;
        _pendingIndexEpoch = null;
        if (epoch != null) {
          await _syncDesktopIndexEpoch(epoch);
        }
        _startHeartbeat();
        return true;
      }

      _pendingIndexEpoch = null;
      TransferLogger.instance.error('V2', '握手超时', {
        'ip': target.ip,
        'port': target.port,
        'via': target.label,
        'bufBytes': _signalBuf.length,
      });
      await subscription.cancel();
      await _resetSignal();
      return false;
    } catch (e) {
      TransferLogger.instance.error('V2', '连接失败', {
        'ip': target.ip,
        'port': target.port,
        'via': target.label,
        'error': e.toString(),
      });
      await subscription?.cancel();
      await _resetSignal();
      return false;
    }
  }

  Future<void> _resetSignal() async {
    _heartbeatTimer?.cancel();
    _dispatcher.reset();
    for (final s in _dataSockets) {
      s.destroy();
    }
    _dataSockets.clear();
    try {
      await _signal?.close();
    } catch (_) {}
    _signal = null;
    _signalBuf = Uint8List(0);
    _sessionToken = null;
    _activeSignalIp = null;
  }

  void _emitPrepProgress(int prepared, int total, String? currentName) {
    final task = _currentTask;
    if (task == null) return;
    task.prepChecked = prepared;
    task.prepTotal = total;
    if (currentName != null && currentName.isNotEmpty) {
      task.currentFileName = currentName;
    }
    _statusController.add(TransferStatus.preparing);
  }

  Future<List<MediaItem>> _prepareTransferFiles(List<MediaItem> files) async {
    if (files.isEmpty) return [];

    // Provider 层可能已算过完整 SHA256；只补未就绪项，避免进度从 0 再跑一遍（像「一直在准备」）
    final needPrep = files
        .where(
          (f) => !f.isResolved || f.hash == null || f.hash!.length != 64,
        )
        .toList();
    if (needPrep.isNotEmpty) {
      TransferLogger.instance.info('V2', '补算文件哈希', {
        'need': needPrep.length,
        'total': files.length,
      });
      await ServiceLocator.mediaRepository.prepareHashes(
        needPrep,
        fullSha256: true,
        onProgress: (prepared, total, name) {
          final done = files.length - needPrep.length + prepared;
          _emitPrepProgress(done, files.length, name);
        },
      );
    } else {
      _emitPrepProgress(files.length, files.length, null);
    }

    final ready = <MediaItem>[];
    for (final item in files) {
      final path = item.path.trim();
      if (path.isEmpty) {
        TransferLogger.instance.warn('V2', '跳过无法读取的文件', {'file': item.name});
        continue;
      }
      if (!await File(path).exists()) {
        TransferLogger.instance.warn('V2', '跳过已失效的文件', {
          'file': item.name,
          'path': path,
        });
        continue;
      }
      if (item.hash == null || item.hash!.length != 64) {
        TransferLogger.instance.warn('V2', '文件 SHA256 无效，跳过', {
          'file': item.name,
          'hashLen': item.hash?.length ?? 0,
        });
        continue;
      }
      item.path = path;
      ready.add(item);
    }
    return ready;
  }

  Future<Map<String, dynamic>> _sendBatchInitAndWaitAck({
    required List<Map<String, dynamic>> metas,
    required int totalBytes,
    required DeviceInfo device,
    DeviceInfo? wifiFallback,
  }) async {
    final timeout = PhotoMateV2Constants.batchInitAckTimeout(metas.length);
    Object? lastError;
    for (var attempt = 0; attempt < 2; attempt++) {
      if (attempt > 0) {
        TransferLogger.instance.warn('V2', 'batch init 无响应，重连后重试', {
          'batchId': _batchId,
          'attempt': attempt + 1,
        });
        await _resetSignal();
        if (!await connect(
          device,
          forceReconnect: true,
          wifiFallback: wifiFallback,
        )) {
          throw StateError('重连失败');
        }
      }
      final ackFuture = _dispatcher.waitBatchInitAck(timeout);
      TransferLogger.instance.info('V2', '发送 batch init', {
        'batchId': _batchId,
        'files': metas.length,
        'bytes': totalBytes,
        'attempt': attempt + 1,
      });
      await _writeSignal(
          V2MessageType.batchInit,
          V2Codec.encodeJson({
            'batchId': _batchId,
            'fileCount': metas.length,
            'totalBytes': totalBytes,
            'overwrite': _forceRetransfer,
            'files': metas,
          }));
      try {
        return await ackFuture;
      } on TimeoutException catch (e) {
        lastError = e;
      }
    }
    throw lastError ?? TimeoutException('BATCH_INIT_ACK');
  }

  void _startHeartbeat() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(
      Duration(seconds: PhotoMateV2Constants.heartbeatIntervalSec),
      (_) => unawaited(_writeSignal(V2MessageType.heartbeat, Uint8List(0))),
    );
  }

  Future<bool> _waitHandshake() async {
    // 已由 _connectOnce 内 Completer 完成握手
    return _sessionToken != null;
  }

  V2Frame? _takeFrame() {
    final (frame, rest) = V2Codec.decodeNext(_signalBuf);
    _signalBuf = rest;
    if (frame != null) _dispatcher.dispatch(frame);
    return frame;
  }

  void _drainSignal() {
    while (true) {
      final len = _signalBuf.length;
      _takeFrame();
      if (_signalBuf.length == len) break;
    }
  }

  void _onSignalData(Uint8List data) {
    _signalBuf = Uint8List.fromList([..._signalBuf, ...data]);
    _drainSignal();
  }

  void _onSignalClosed() {
    _signal = null;
    _sessionToken = null;
  }

  void _triggerReconnect(String reason) {
    if (_cancelled || !_isTransferring || _awaitingReconnect) return;
    TransferLogger.instance.warn('V2', '传输连接中断，等待电脑重新上线', {
      'reason': reason,
      'batchId': _batchId,
    });
    _awaitingReconnect = true;
    _reconnectWakeup = true;
    unawaited(_resetSignal());
  }

  void _startTransferWatchdog() {
    _watchdogTimer?.cancel();
    _lastPcActivity = DateTime.now();
    _watchdogTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (!_isTransferring ||
          _cancelled ||
          _paused ||
          _awaitingReconnect ||
          _batchId == null) {
        return;
      }
      final last = _lastPcActivity;
      if (last == null) return;
      if (DateTime.now().difference(last) > _stallTimeout) {
        _triggerReconnect('stall ${_stallTimeout.inSeconds}s');
      }
    });
  }

  void _stopTransferWatchdog() {
    _watchdogTimer?.cancel();
    _watchdogTimer = null;
  }

  void _touchPcActivity() {
    _lastPcActivity = DateTime.now();
  }

  Future<void> _syncDesktopIndexEpoch(int epoch) async {
    final cleared = await TransferStateStore.applyDesktopIndexEpoch(epoch);
    if (!cleared) return;
    await IncrementalScanStore.instance.invalidateAfterIndexEpochChange();
    await V2UploadStore.instance.clearAllFileChunks();
    TransferLogger.instance.info('V2', '电脑备份索引已更新，已刷新本地已同步缓存', {
      'indexEpoch': epoch,
    });
  }

  Future<void> _delayOrWakeup(Duration duration) async {
    final end = DateTime.now().add(duration);
    while (DateTime.now().isBefore(end) && !_cancelled) {
      if (_reconnectWakeup) {
        _reconnectWakeup = false;
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
  }

  DeviceInfo? _resolveReconnectDevice() {
    final saved = _transferDevice;
    final devices = _discovery?.discoveredDevices ?? const <DeviceInfo>[];
    final mode = _discovery?.currentMode ?? TransferMode.auto;
    final usbReady = _discovery?.isUsbReverseActive ?? false;

    if (saved != null) {
      for (final d in devices) {
        if (d.deviceId == saved.deviceId) return d;
      }
    }

    final savedUsb = saved != null &&
        (saved.transferMode == TransferMode.usb || saved.ip == '127.0.0.1');

    if ((mode == TransferMode.usb || savedUsb) && usbReady) {
      for (final d in devices) {
        if (d.transferMode == TransferMode.usb && d.ip == '127.0.0.1') {
          return d;
        }
      }
    }

    for (final d in devices) {
      if (d.transferMode != TransferMode.usb &&
          d.ip.isNotEmpty &&
          d.ip != '127.0.0.1') {
        return d;
      }
    }
    return saved;
  }

  Future<DeviceInfo?> _waitForDesktopOnline() async {
    _deviceSub?.cancel();
    _deviceSub = _discovery?.devicesStream.listen((_) {
      _reconnectWakeup = true;
    });

    var attempt = 0;
    while (!_cancelled) {
      attempt++;
      unawaited(_discovery?.refreshForReconnect());

      final target = _resolveReconnectDevice();
      if (target != null) {
        if (await connect(
          target,
          forceReconnect: true,
          wifiFallback: _transferWifiFallback ?? _wifiFallback,
        )) {
          _transferDevice = target;
          TransferLogger.instance.info('V2', '断线后重连成功', {
            'attempt': attempt,
            'ip': target.ip,
          });
          return target;
        }
      }

      _currentTask?.status = TransferStatus.reconnecting;
      _currentTask?.currentFileName = attempt <= 1
          ? L10n.t('transfer.reconnect_wait')
          : L10n.t('transfer.reconnect_wait_sec', {
              'Seconds': attempt * _reconnectPollInterval.inSeconds,
            });
      _statusController.add(TransferStatus.reconnecting);
      await V2UploadStore.instance.updateBatchStatus(_batchId!, 'paused');

      await _delayOrWakeup(_reconnectPollInterval);
    }
    return null;
  }

  Future<({Set<String> skip, Map<String, dynamic> missingMap})>
      _reconnectAndReinitBatch() async {
    final device = await _waitForDesktopOnline();
    if (device == null || _cancelled) {
      throw StateError('cancelled');
    }

    _currentTask?.status = TransferStatus.transferring;
    _currentTask?.currentFileName = L10n.t('transfer.reconnected');
    _statusController.add(TransferStatus.transferring);
    await V2UploadStore.instance.updateBatchStatus(_batchId!, 'running');

    final ack = await _sendBatchInitAndWaitAck(
      metas: _transferMetas,
      totalBytes: _transferTotalBytes,
      device: device,
      wifiFallback: _transferWifiFallback ?? _wifiFallback,
    );
    final skip =
        (ack['skipFileIds'] as List<dynamic>? ?? []).cast<String>().toSet();
    final missingMap = ack['missingChunks'] as Map<String, dynamic>? ?? {};
    _currentTask!.filesCompleted = skip.length;
    _awaitingReconnect = false;
    _touchPcActivity();
    return (skip: _effectiveSkip(skip), missingMap: missingMap);
  }

  /// 强制覆盖时忽略电脑秒传列表，确保分片仍会发送
  Set<String> _effectiveSkip(Set<String> skip) {
    if (_forceRetransfer) return <String>{};
    return skip;
  }

  Future<Queue<_ChunkJob>> _buildChunkQueue(
    List<MediaItem> toSend,
    Map<String, dynamic> missingMap,
  ) async {
    final queue = Queue<_ChunkJob>();
    _fileChunksLeft.clear();
    for (final file in toSend) {
      final chunkSize = V2Codec.chunkSizeFor(file.mimeType, file.size);
      final chunkCount = V2Codec.chunkCount(file.size, chunkSize);
      if (chunkCount <= 0) {
        if (file.size <= 0) {
          _markFileUploadedLocally(file);
        } else {
          TransferLogger.instance.warn('V2', '分片数异常，跳过文件', {
            'file': file.name,
            'size': file.size,
            'chunkSize': chunkSize,
          });
        }
        continue;
      }

      // 电脑只在「部分已收」时带 missingChunks；未带则按本地断点算。
      final rawMissing = missingMap[file.id];
      List<int>? serverMissing;
      if (rawMissing is List) {
        serverMissing = rawMissing.map((e) => (e as num).toInt()).toList();
      }

      var indices = serverMissing ??
          await V2UploadStore.instance.missingChunks(
            _batchId!,
            file.id,
            chunkCount,
          );

      // 电脑未秒传（仍在 toSend），但本地断点显示「已全部发送」→ 脏断点，强制全量重传。
      // 否则会出现 chunks:0 → 空等 BatchComplete → stall 死循环（一直「正在备份」）。
      if (indices.isEmpty) {
        TransferLogger.instance.warn('V2', '本地断点与电脑不一致，强制重传全部分片', {
          'file': file.name,
          'fileId': file.id,
          'chunkCount': chunkCount,
          'fromServer': serverMissing != null,
        });
        await V2UploadStore.instance.clearFileChunks(_batchId!, file.id);
        indices = [for (var i = 0; i < chunkCount; i++) i];
      }

      _fileChunksLeft[file.id] = indices.length;
      for (final i in indices) {
        queue.add(_ChunkJob(file: file, index: i, chunkSize: chunkSize));
      }
    }
    return queue;
  }

  Future<void> _runChunkPhaseWithReconnect({
    required DeviceInfo device,
    required DeviceInfo? wifiFallback,
    required List<MediaItem> readyFiles,
    required List<Map<String, dynamic>> metas,
    required int totalBytes,
    required Set<String> skip,
    required Map<String, dynamic> missingMap,
  }) async {
    _transferDevice = device;
    _transferWifiFallback = wifiFallback;
    _transferMetas = metas;
    _transferTotalBytes = totalBytes;
    _startTransferWatchdog();

    var toSend = readyFiles.where((f) => !skip.contains(f.id)).toList();
    var currentMissingMap = missingMap;

    if (toSend.isEmpty) {
      final batchCompleteFuture =
          _dispatcher.waitBatchComplete(const Duration(minutes: 5));
      TransferLogger.instance.info('V2', '全部文件已在电脑端（秒传）', {
        'batchId': _batchId,
        'files': readyFiles.length,
      });
      _currentTask!
        ..progress = 1
        ..filesCompleted = readyFiles.length
        ..currentFileName = L10n.t('err.already_on_pc');
      try {
        await batchCompleteFuture.timeout(const Duration(seconds: 5));
      } catch (_) {}
      await _finishSuccess(allSkipped: true);
      return;
    }

    while (!_cancelled) {
      if (_awaitingReconnect || _signal == null || _sessionToken == null) {
        try {
          final reinit = await _reconnectAndReinitBatch();
          currentMissingMap = reinit.missingMap;
          toSend =
              readyFiles.where((f) => !reinit.skip.contains(f.id)).toList();
          if (toSend.isEmpty) {
            await _finishSuccess(allSkipped: true);
            return;
          }
          final revalidated = await _prepareTransferFiles(toSend);
          if (revalidated.isEmpty) {
            _fail(L10n.t('err.no_readable'));
            return;
          }
          toSend = revalidated;
          _initLocalProgress(readyFiles: readyFiles, skip: reinit.skip);
          _currentTask!.filesCompleted = reinit.skip.length;
          _emitProgressUpdate();
        } on StateError {
          return;
        }
      }

      await _openDataPool(_transferDevice ?? device);

      var queue = await _buildChunkQueue(toSend, currentMissingMap);
      if (queue.isEmpty && toSend.isNotEmpty) {
        TransferLogger.instance.error('V2', '分片队列仍为空，无法传输', {
          'batchId': _batchId,
          'files': toSend.map((f) => f.name).toList(),
        });
        _fail(L10n.t('err.prep_fail'));
        return;
      }

      final workerCount = _signalDataMode || _dataSockets.isEmpty
          ? 1
          : _parallelStreams.clamp(1, _dataSockets.length);
      TransferLogger.instance.info('V2', '开始发送分片', {
        'batchId': _batchId,
        'chunks': queue.length,
        'viaSignal': _signalDataMode,
        'workers': workerCount,
        'dataStreams': _dataSockets.length,
      });

      _awaitingReconnect = false;
      await Future.wait(
        List.generate(workerCount, (i) => _worker(i, queue)),
      );

      if (_cancelled) {
        await V2UploadStore.instance.updateBatchStatus(_batchId!, 'cancelled');
        return;
      }

      if (_awaitingReconnect) continue;

      final batchCompleteFuture =
          _dispatcher.waitBatchComplete(const Duration(minutes: 5));
      var gotBatchComplete = false;
      try {
        await batchCompleteFuture;
        gotBatchComplete = true;
      } catch (_) {}

      if (!gotBatchComplete) {
        // 未收到电脑 BatchComplete：不能报成功（否则会出现「传完了磁盘没有文件」）
        if (_awaitingReconnect) continue;
        _fail(L10n.t('err.pc_no_confirm'));
        return;
      }

      await _finishSuccess();
      return;
    }
  }

  Future<void> _writeSignal(int type, List<int> payload) async {
    while (_signalWriteLock) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    _signalWriteLock = true;
    try {
      _signal?.add(V2Codec.encodeFrame(type, payload));
      await _signal?.flush();
    } finally {
      _signalWriteLock = false;
    }
  }

  Future<void> startTransfer(
    List<MediaItem> files,
    DeviceInfo device, {
    DeviceInfo? wifiFallback,
  }) async {
    await startBatch(files, device, wifiFallback: wifiFallback);
  }

  Future<void> resumeBatch(
    List<MediaItem> files,
    DeviceInfo device, {
    required String batchId,
    DeviceInfo? wifiFallback,
  }) async {
    await startBatch(
      files,
      device,
      wifiFallback: wifiFallback,
      existingBatchId: batchId,
    );
  }

  Future<void> startBatch(
    List<MediaItem> files,
    DeviceInfo device, {
    DeviceInfo? wifiFallback,
    String? existingBatchId,
  }) async {
    _cancelled = false;
    _paused = false;
    _awaitingReconnect = false;
    _isTransferring = true;
    _forceRetransfer = await TransferPreferences.isForceRetransfer();
    _batchId =
        existingBatchId ?? DateTime.now().millisecondsSinceEpoch.toString();

    final alreadyHashed = files.every(
      (f) => f.isResolved && f.hash != null && f.hash!.length == 64,
    );
    _currentTask = TransferTask(
      id: _batchId!,
      files: files,
      status: TransferStatus.preparing,
      filesTotal: files.length,
      prepTotal: files.length,
      prepChecked: alreadyHashed ? files.length : 0,
      currentFileName: existingBatchId != null
          ? L10n.t('transfer.resuming')
          : (alreadyHashed
              ? L10n.t('prep.start_connect')
              : L10n.t('prep.connecting', {'Count': files.length})),
    );
    _statusController.add(TransferStatus.preparing);

    _dispatcher.onProgress = _applyPcProgress;
    _dispatcher.onFileCompleteNotify = _onFileCompleteFromPc;

    try {
      TransferLogger.instance.info('V2', '开始传输批次', {
        'batchId': _batchId,
        'files': files.length,
        'deviceIp': device.ip,
        'deviceMode': device.transferMode.value,
        'protocol': device.protocolVersion,
      });

      if (!await connect(
        device,
        forceReconnect: true,
        wifiFallback: wifiFallback,
      )) {
        _fail(L10n.t('err.connect_fail_v2'));
        return;
      }

      TransferLogger.instance.info('V2', '信令就绪，准备文件元数据', {
        'files': files.length,
      });

      final readyFiles = await _prepareTransferFiles(files);
      if (readyFiles.isEmpty) {
        _fail(L10n.t('err.no_readable'));
        return;
      }
      if (readyFiles.length < files.length) {
        TransferLogger.instance.warn('V2', '部分文件已跳过', {
          'ready': readyFiles.length,
          'total': files.length,
        });
      }

      var totalBytes = 0;
      final metas = <Map<String, dynamic>>[];
      for (final f in readyFiles) {
        final hash = f.hash!;
        final chunkSize = V2Codec.chunkSizeFor(f.mimeType, f.size);
        final chunkCount = V2Codec.chunkCount(f.size, chunkSize);
        totalBytes += f.size;
        metas.add({
          'fileId': f.id,
          'name': f.name,
          'size': f.size,
          'mimeType': f.mimeType,
          'modifiedAt': f.modifiedAt?.millisecondsSinceEpoch,
          'sha256': hash,
          'chunkSize': chunkSize,
          'chunkCount': chunkCount,
        });
      }

      _currentTask!
        ..status = TransferStatus.transferring
        ..totalBytes = totalBytes
        ..filesTotal = readyFiles.length;
      _statusController.add(TransferStatus.transferring);

      await V2UploadStore.instance.saveBatch(
        batchId: _batchId!,
        totalFiles: readyFiles.length,
        totalBytes: totalBytes,
        status: 'running',
        deviceIp: device.ip,
      );

      await TransferStateStore.savePendingTransfer(
        batchId: _batchId!,
        fileIds: readyFiles.map((f) => f.id).toList(),
        deviceIp: device.ip,
        devicePort: PhotoMateV2Constants.signalPort,
        transferMode: device.transferMode.value,
        deviceId: device.deviceId,
        deviceName: device.deviceName,
        devicePlatform: device.platform,
      );

      final ack = await _sendBatchInitAndWaitAck(
        metas: metas,
        totalBytes: totalBytes,
        device: device,
        wifiFallback: wifiFallback,
      );
      final skipCount = (ack['skipFileIds'] as List?)?.length ?? 0;
      TransferLogger.instance.info('V2', '批次已确认', {
        'batchId': _batchId,
        'skip': skipCount,
        'forceRetransfer': _forceRetransfer,
      });

      final skip = _effectiveSkip(
        (ack['skipFileIds'] as List<dynamic>? ?? []).cast<String>().toSet(),
      );
      final missingMap = ack['missingChunks'] as Map<String, dynamic>? ?? {};
      _currentTask!.filesCompleted = skip.length;

      _initLocalProgress(readyFiles: readyFiles, skip: skip);
      _emitProgressUpdate();

      await _runChunkPhaseWithReconnect(
        device: device,
        wifiFallback: wifiFallback,
        readyFiles: readyFiles,
        metas: metas,
        totalBytes: totalBytes,
        skip: skip,
        missingMap: missingMap,
      );
    } on TimeoutException catch (e) {
      _fail(L10n.t('err.transfer_fail', {'Error': e.message ?? e}));
    } catch (e, st) {
      TransferLogger.instance.error('V2', '传输失败', {
        'error': e.toString(),
        'stack': st.toString(),
      });
      _fail(L10n.t('err.transfer_fail', {'Error': '$e'}));
    } finally {
      _stopTransferWatchdog();
      await _deviceSub?.cancel();
      _deviceSub = null;
      if (_currentTask?.status != TransferStatus.reconnecting) {
        _isTransferring = false;
      }
      if (_currentTask?.status == TransferStatus.failed) {
        await _resetSignal();
      }
    }
  }

  Future<void> _openDataPool(DeviceInfo device) async {
    for (final s in _dataSockets) {
      s.destroy();
    }
    _dataSockets.clear();
    _signalDataMode = true;
    _parallelStreams = 1;

    final dataIp = _activeSignalIp ??
        (device.transferMode == TransferMode.usb || device.ip == '127.0.0.1'
            ? '127.0.0.1'
            : device.ip);

    if (_sessionToken == null) {
      TransferLogger.instance.warn('V2', '无 session，改走信令通道传图');
      return;
    }

    _parallelStreams = await TransferSpeedProbe.chooseParallelStreams(
      dataIp: dataIp,
      sessionToken: _sessionToken,
      serverMaxStreams: _maxStreams,
      transferMode: device.transferMode,
    );

    TransferLogger.instance.info('V2', '打开数据通道池', {
      'ip': dataIp,
      'port': PhotoMateV2Constants.dataPort,
      'targetStreams': _parallelStreams,
    });

    final sockets = await Future.wait(
      List.generate(_parallelStreams, (_) => _connectDataSocket(dataIp)),
    );
    for (final s in sockets) {
      if (s != null) _dataSockets.add(s);
    }

    if (_dataSockets.isEmpty) {
      // USB 数据口未 reverse 时，尝试用 WiFi IP 建数据通道（信令仍可走 USB）
      final wifiIp = _transferWifiFallback?.ip;
      if (dataIp == '127.0.0.1' &&
          wifiIp != null &&
          wifiIp.isNotEmpty &&
          wifiIp != '127.0.0.1') {
        TransferLogger.instance.info('V2', 'USB 数据口不可用，改试 WiFi 数据通道', {
          'wifiIp': wifiIp,
          'port': PhotoMateV2Constants.dataPort,
        });
        final wifiSockets = await Future.wait(
          List.generate(_parallelStreams, (_) => _connectDataSocket(wifiIp)),
        );
        for (final s in wifiSockets) {
          if (s != null) _dataSockets.add(s);
        }
      }
    }

    if (_dataSockets.isEmpty) {
      TransferLogger.instance.warn('V2', '数据端口不可用，改走信令通道传图', {
        'ip': dataIp,
        'port': PhotoMateV2Constants.dataPort,
      });
      _parallelStreams = 1;
      return;
    }

    _signalDataMode = false;
    _parallelStreams = _dataSockets.length;
    TransferLogger.instance.info('V2', '数据通道已就绪', {
      'streams': _dataSockets.length,
      'workers': _parallelStreams,
    });
  }

  Future<Socket?> _connectDataSocket(String dataIp) async {
    if (_sessionToken == null) return null;
    try {
      final s = await Socket.connect(
        dataIp,
        PhotoMateV2Constants.dataPort,
        timeout: const Duration(seconds: 4),
      );
      try {
        s.setOption(SocketOption.tcpNoDelay, true);
      } catch (_) {}
      s.add(V2Codec.encodeFrame(
        V2MessageType.handshakeReq,
        V2Codec.encodeJson({'sessionToken': _sessionToken}),
      ));
      await s.flush();
      return s;
    } catch (e) {
      TransferLogger.instance.warn('V2', '数据通道连接失败', {
        'ip': dataIp,
        'error': e.toString(),
      });
      return null;
    }
  }

  Socket _chunkSocket(int workerId) {
    if (_signalDataMode || _dataSockets.isEmpty) {
      return _signal!;
    }
    return _dataSockets[workerId % _dataSockets.length];
  }

  Future<void> _worker(int workerId, Queue<_ChunkJob> queue) async {
    final isUsb = (_activeSignalIp == '127.0.0.1') ||
        (_transferDevice?.transferMode == TransferMode.usb) ||
        (_transferDevice?.ip == '127.0.0.1');
    final windowSize = _signalDataMode
        ? PhotoMateV2Constants.chunkWindowSignal
        : (isUsb
            ? PhotoMateV2Constants.chunkWindowUsb
            : PhotoMateV2Constants.chunkWindowSize);
    final ackTimeout =
        isUsb ? const Duration(seconds: 60) : const Duration(seconds: 45);
    final flushEvery = isUsb ? 1 : PhotoMateV2Constants.chunkFlushBatch;
    final inFlight = <Future<void>>[];
    var pendingFlush = 0;

    Future<void> drainOne() async {
      if (inFlight.isEmpty) return;
      try {
        await inFlight.removeAt(0);
      } on TimeoutException {
        if (!_awaitingReconnect && _isTransferring && !_cancelled) {
          _triggerReconnect('chunk ack timeout (window)');
        }
        rethrow;
      }
    }

    Future<void> drainAll() async {
      while (inFlight.isNotEmpty) {
        await drainOne();
        if (_awaitingReconnect || _cancelled) return;
      }
    }

    try {
      while (!_cancelled && !_awaitingReconnect) {
        if (_signal == null) return;
        if (_paused) {
          await Future<void>.delayed(const Duration(milliseconds: 200));
          continue;
        }

        while (inFlight.length >= windowSize) {
          await drainOne();
          if (_awaitingReconnect || _cancelled || _signal == null) return;
        }

        final job = await _claimJob(queue);
        if (job == null) {
          await drainAll();
          return;
        }

        final file = job.file;
        final i = job.index;
        final chunkSize = job.chunkSize;
        final offset = i * chunkSize;
        final len =
            (offset + chunkSize > file.size) ? file.size - offset : chunkSize;

        final rf = await File(file.path).open(mode: FileMode.read);
        try {
          await rf.setPosition(offset);
          final data = await rf.read(len);
          final hash = sha256.convert(data).bytes;
          final payload = V2Codec.buildDataChunk(
            batchId: _batchId!,
            fileId: file.id,
            chunkIndex: i,
            hash: Uint8List.fromList(hash),
            data: Uint8List.fromList(data),
          );

          var sent = false;
          for (var attempt = 0; attempt < 3; attempt++) {
            if (_awaitingReconnect || _cancelled || _signal == null) return;
            final ackFuture = _dispatcher.waitChunkAck(
              file.id,
              i,
              ackTimeout,
            );
            try {
              final socket = _chunkSocket(workerId);
              final frame =
                  V2Codec.encodeFrame(V2MessageType.dataChunk, payload);
              if (i == 0 && workerId == 0) {
                TransferLogger.instance.info('V2', '发送首个分片', {
                  'file': file.name,
                  'bytes': len,
                  'viaSignal': _signalDataMode,
                  'window': windowSize,
                  'usb': isUsb,
                });
              }
              if (socket == _signal) {
                while (_signalWriteLock) {
                  await Future<void>.delayed(const Duration(milliseconds: 1));
                }
                _signalWriteLock = true;
                try {
                  socket.add(frame);
                  await socket.flush();
                } finally {
                  _signalWriteLock = false;
                }
              } else {
                socket.add(frame);
                pendingFlush++;
                if (pendingFlush >= flushEvery) {
                  await socket.flush();
                  pendingFlush = 0;
                }
              }

              inFlight.add(ackFuture.then((_) async {
                await V2UploadStore.instance.markChunk(_batchId!, file.id, i);
                _applyLocalChunkProgress(file, len);
                _onChunkAckedForFileCount(file);
                _currentTask?.currentFileName = file.name;
                _touchPcActivity();
              }));
              sent = true;
              break;
            } on TimeoutException {
              _dispatcher.cancelPendingChunkAck(file.id, i);
              if (_awaitingReconnect || _signal == null) return;
              if (attempt == 2) {
                _triggerReconnect('chunk ack timeout ${file.id}:$i');
                return;
              }
            } catch (e) {
              _dispatcher.cancelPendingChunkAck(file.id, i);
              if (_awaitingReconnect || _signal == null) return;
              if (attempt == 2) {
                _triggerReconnect('chunk send error: $e');
                return;
              }
            }
          }
          if (!sent) return;
        } finally {
          await rf.close();
        }
      }
      await drainAll();
    } finally {
      if (!_signalDataMode && _dataSockets.isNotEmpty) {
        try {
          await _chunkSocket(workerId).flush();
        } catch (_) {}
      }
    }
  }

  bool _queueLock = false;

  Future<_ChunkJob?> _claimJob(Queue<_ChunkJob> queue) async {
    while (_queueLock) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    _queueLock = true;
    try {
      if (queue.isEmpty) return null;
      return queue.removeFirst();
    } finally {
      _queueLock = false;
    }
  }

  void _initLocalProgress({
    required List<MediaItem> readyFiles,
    required Set<String> skip,
  }) {
    _localSentBytes = 0;
    _localSkipBytes = 0;
    _batchFileById.clear();
    _completedFileIds.clear();
    _fileChunksLeft.clear();
    for (final f in readyFiles) {
      _batchFileById[f.id] = f;
      if (skip.contains(f.id)) {
        _localSkipBytes += f.size;
        _completedFileIds.add(f.id);
        if (f.hash != null) {
          unawaited(TransferStateStore.addSyncedHash(f.hash!));
        }
        unawaited(TransferStateStore.addSyncedAssetId(f.id));
      }
    }
    final task = _currentTask;
    if (task != null) {
      task.filesCompleted = _completedFileIds.length;
    }
  }

  void _onChunkAckedForFileCount(MediaItem file) {
    final left = _fileChunksLeft[file.id];
    if (left == null) return;
    final next = left - 1;
    if (next > 0) {
      _fileChunksLeft[file.id] = next;
      return;
    }
    _fileChunksLeft.remove(file.id);
    _markFileUploadedLocally(file);
  }

  void _markFileUploadedLocally(MediaItem file) {
    if (!_completedFileIds.add(file.id)) return;
    if (file.hash != null) {
      unawaited(TransferStateStore.addSyncedHash(file.hash!));
    }
    unawaited(TransferStateStore.addSyncedAssetId(file.id));
    final task = _currentTask;
    if (task == null) return;
    task.filesCompleted = _completedFileIds.length;
    task.currentFileName = file.name;
    _emitProgressUpdate();
  }

  void _onFileCompleteFromPc(String fileId, Map<String, dynamic> json) {
    final task = _currentTask;
    if (task == null) return;
    final file = _batchFileById[fileId];
    if (!_completedFileIds.add(fileId)) {
      // 本地已计数，仍更新保存路径展示
    } else {
      task.filesCompleted = _completedFileIds.length;
    }
    if (file != null && file.hash != null) {
      unawaited(FileHashCache.instance.save(file));
      unawaited(TransferStateStore.addSyncedHash(file.hash!));
      unawaited(TransferStateStore.addSyncedAssetId(fileId));
    }
    final name = json['fileName'] as String?;
    if (name != null && name.isNotEmpty) {
      task.currentFileName = name;
    }
    final saved = json['savedPath'] as String?;
    if (saved != null && saved.isNotEmpty) {
      task.lastSavedPath = saved;
    }
    _emitProgressUpdate();
  }

  void _applyLocalChunkProgress(MediaItem file, int chunkBytes) {
    _localSentBytes += chunkBytes;
    _mergeProgress(
      _PcProgress(
        transferredBytes: _localSkipBytes + _localSentBytes,
        totalBytes: _currentTask?.totalBytes ?? 0,
        progress: 0,
        filesCompleted: _currentTask?.filesCompleted ?? 0,
        filesTotal: _currentTask?.filesTotal ?? 0,
        currentFileName: file.name,
      ),
    );
  }

  void _applyPcProgress(_PcProgress p) {
    _touchPcActivity();
    _mergeProgress(p);
  }

  void _mergeProgress(_PcProgress p) {
    final task = _currentTask;
    if (task == null) return;
    final total = p.totalBytes > 0 ? p.totalBytes : task.totalBytes;
    if (p.transferredBytes > task.transferredBytes) {
      task.transferredBytes = p.transferredBytes;
    }
    if (total > 0) task.totalBytes = total;
    if (p.filesCompleted > task.filesCompleted) {
      task.filesCompleted = p.filesCompleted;
    }
    if (p.filesTotal > 0) task.filesTotal = p.filesTotal;
    final ratio = total > 0
        ? (task.transferredBytes / total).clamp(0.0, 1.0)
        : p.progress.clamp(0.0, 1.0);
    if (ratio > task.progress) task.progress = ratio;
    if (p.currentFileName != null && p.currentFileName!.isNotEmpty) {
      task.currentFileName = p.currentFileName!;
    }
    _emitProgressUpdate();
  }

  void _emitProgressUpdate() {
    final task = _currentTask;
    if (task == null) return;
    final now = DateTime.now();
    if (_lastProgressEmit != null &&
        now.difference(_lastProgressEmit!).inMilliseconds < 80) {
      return;
    }
    _lastProgressEmit = now;
    _progressController.add(TransferProgressMessage(
      fileId: '',
      transferredBytes: task.transferredBytes,
      totalBytes: task.totalBytes,
      filesCompleted: task.filesCompleted,
      filesTotal: task.filesTotal,
      currentFileName: task.currentFileName,
    ));
  }

  Future<void> _finishSuccess({bool allSkipped = false}) async {
    _stopTransferWatchdog();
    _awaitingReconnect = false;
    _isTransferring = false;
    _currentTask?.status = TransferStatus.completed;
    _currentTask?.progress = 1;
    if (allSkipped) {
      _currentTask?.currentFileName = L10n.t('err.already_on_pc');
    }
    await V2UploadStore.instance.updateBatchStatus(_batchId!, 'completed');
    await TransferStateStore.clearPendingTransfer();
    final hashes = _batchFileById.values
        .where((f) => f.hash != null)
        .map((f) => f.hash!)
        .toList();
    if (hashes.isNotEmpty) {
      unawaited(TransferStateStore.addSyncedHashes(hashes));
    }
    unawaited(
      TransferStateStore.addSyncedAssetIds(_batchFileById.keys),
    );
    unawaited(FileHashCache.instance.saveAll(_batchFileById.values));
    _statusController.add(TransferStatus.completed);
    _heartbeatTimer?.cancel();
    TransferLogger.instance.info('V2', '传输完成', {
      'batchId': _batchId,
      'files': _currentTask?.filesTotal,
      'bytes': _currentTask?.totalBytes,
      'allSkipped': allSkipped,
    });
  }

  void _fail(String message) {
    _stopTransferWatchdog();
    _awaitingReconnect = false;
    _isTransferring = false;
    _currentTask?.status = TransferStatus.failed;
    _currentTask?.errorMessage = message;
    _currentTask?.currentFileName = message;
    _statusController.add(TransferStatus.failed);
    TransferLogger.instance.error('V2', message, {});
  }

  void pause() {
    _paused = true;
    _currentTask?.status = TransferStatus.paused;
    _statusController.add(TransferStatus.paused);
    if (_batchId != null) {
      unawaited(_writeSignal(
        V2MessageType.control,
        V2Codec.encodeJson({'batchId': _batchId, 'action': 'pause'}),
      ));
    }
  }

  Future<void> resumeTransfer() async {
    if (!_paused) return;
    _paused = false;
    _currentTask?.status = TransferStatus.transferring;
    _statusController.add(TransferStatus.transferring);
    if (_batchId != null) {
      await _writeSignal(
        V2MessageType.control,
        V2Codec.encodeJson({'batchId': _batchId, 'action': 'resume'}),
      );
    }
  }

  Future<void> cancel() async {
    _cancelled = true;
    _awaitingReconnect = false;
    _reconnectWakeup = true;
    _isTransferring = false;
    if (_batchId != null) {
      await _writeSignal(
        V2MessageType.control,
        V2Codec.encodeJson({
          'batchId': _batchId,
          'action': 'cancel',
          'reason': 'user_cancelled',
        }),
      );
      await V2UploadStore.instance.clearBatch(_batchId!);
    }
    await TransferStateStore.clearPendingTransfer();
    _heartbeatTimer?.cancel();
    for (final s in _dataSockets) {
      s.destroy();
    }
    _dataSockets.clear();
    _signal?.destroy();
    _signal = null;
    _currentTask?.status = TransferStatus.idle;
    _statusController.add(TransferStatus.idle);
  }

  void disconnect() => cancel();
}
