import 'dart:async';

import 'package:photomate_protocol/photomate_protocol.dart';

import '../../domain/entities/media_entity.dart';
import '../../domain/repositories/device_repository.dart';
import '../local/transfer_state_store.dart';
import '../services/background_transfer_service.dart';
import '../services/discovery_service.dart';
import '../services/transfer_service.dart';
import '../services/transfer_service_v2.dart';
import '../services/v2_connect_probe.dart';

class TransferRepositoryImpl implements TransferRepository {
  TransferRepositoryImpl({
    required TransferService transferService,
    required TransferServiceV2 transferServiceV2,
    required BackgroundTransferService backgroundTransferService,
    required DiscoveryService discoveryService,
  })  : _transferService = transferService,
        _transferServiceV2 = transferServiceV2,
        _backgroundService = backgroundTransferService,
        _discoveryService = discoveryService {
    _transferService.progressStream.listen((_) => _emitTask());
    _transferService.statusStream.listen((_) => _emitTask());
    _transferServiceV2.progressStream.listen((_) => _emitTask());
    _transferServiceV2.statusStream.listen((_) => _emitTask());
  }

  final TransferService _transferService;
  final TransferServiceV2 _transferServiceV2;
  final BackgroundTransferService _backgroundService;
  final DiscoveryService _discoveryService;

  final _taskController = StreamController<TransferTask>.broadcast();
  DeviceInfo? _lastDevice;

  bool get _useV2 => (_lastDevice?.protocolVersion ?? 1) >= 2;

  TransferTask? get _activeTask =>
      _useV2 ? _transferServiceV2.currentTask : _transferService.currentTask;

  void _emitTask() {
    final task = _activeTask;
    if (task != null && !_taskController.isClosed) {
      _taskController.add(task);
    }
  }

  DeviceInfo? _wifiDesktop() {
    for (final d in _discoveryService.discoveredDevices) {
      if (d.transferMode != TransferMode.usb &&
          d.ip.isNotEmpty &&
          d.ip != '127.0.0.1') {
        return d;
      }
    }
    return null;
  }

  /// 按发现层当前模式选择传输目标（USB 就绪时不再误走 WiFi）
  DeviceInfo resolveTransferDevice(DeviceInfo connected) =>
      _deviceForTransfer(connected);

  DeviceInfo? _usbDesktop() {
    if (!_discoveryService.isUsbReverseActive) return null;
    for (final d in _discoveryService.discoveredDevices) {
      if (d.transferMode == TransferMode.usb && d.ip == '127.0.0.1') {
        return d;
      }
    }
    return null;
  }

  DeviceInfo _deviceForTransfer(DeviceInfo connected) {
    final mode = _discoveryService.currentMode;
    final usb = _usbDesktop();
    final wifi = _wifiDesktop();

    switch (mode) {
      case TransferMode.usb:
        // 仅当 reverse 探活成功才走 USB，避免 pending 强制 127.0.0.1 导致 Connection refused
        if (usb != null) return usb;
        if (wifi != null) return wifi;
        return connected;
      case TransferMode.wifi:
        if (wifi != null) return wifi;
        if (connected.ip != '127.0.0.1' &&
            connected.transferMode != TransferMode.usb) {
          return connected;
        }
        return wifi ?? connected;
      case TransferMode.auto:
        if (usb != null) return usb;
        if (wifi != null) return wifi;
        if (connected.ip != '127.0.0.1' &&
            connected.transferMode != TransferMode.usb) {
          return connected;
        }
        // pending 残留 USB 地址但隧道未就绪：优先 WiFi，避免假连接
        return wifi ?? connected;
    }
  }

  DeviceInfo? _wifiFallbackFor(DeviceInfo transferDevice) {
    if (transferDevice.transferMode == TransferMode.usb ||
        transferDevice.ip == '127.0.0.1') {
      return _wifiDesktop();
    }
    return null;
  }

  @override
  Stream<TransferTask> watchCurrentTask() => _taskController.stream;

  @override
  Future<void> startTransfer(List<MediaItem> files) async {
    throw UnimplementedError('Use startTransferWithDevice');
  }

  void markTransferPrep(DeviceInfo device) {
    _lastDevice = _deviceForTransfer(device);
    if (_lastDevice!.protocolVersion >= PhotoMateV2Constants.protocolVersion) {
      _transferServiceV2.markTransferPrep();
    }
  }

  void endTransferPrep() {
    _transferServiceV2.endTransferPrep();
  }

  Future<void> startTransferWithDevice(
    List<MediaItem> files,
    DeviceInfo device,
  ) async {
    final transferDevice = _deviceForTransfer(device);
    final wifiFallback = _wifiFallbackFor(transferDevice);
    _lastDevice = transferDevice;
    if (transferDevice.protocolVersion >= PhotoMateV2Constants.protocolVersion) {
      await _transferServiceV2.startTransfer(
        files,
        transferDevice,
        wifiFallback: wifiFallback,
      );
    } else {
      await _transferService.startTransfer(files, transferDevice);
    }
    _emitTask();
    await _backgroundService.registerBackgroundTask();
  }

  Future<bool> resumePendingIfAny({
    required Future<List<MediaItem>> Function(List<String> ids) loadFiles,
    DeviceInfo? connectedDevice,
    List<MediaItem>? preparedFiles,
  }) async {
    final pending = await TransferStateStore.loadPendingTransfer();
    if (pending == null) return false;

    final ids = (pending['fileIds'] as List<dynamic>).cast<String>();
    if (ids.isEmpty) {
      await TransferStateStore.clearPendingTransfer();
      return false;
    }

    final files = preparedFiles ?? await loadFiles(ids);
    if (files.isEmpty) {
      await TransferStateStore.clearPendingTransfer();
      return false;
    }

    final device = connectedDevice ?? _deviceFromPending(pending) ?? _lastDevice;
    if (device == null) return false;

    var transferDevice = _deviceForTransfer(device);
    // 恢复上传：若目标仍是 USB，先探活；失败则切到 WiFi，避免 Connection refused 假连接
    if (transferDevice.transferMode == TransferMode.usb ||
        transferDevice.ip == '127.0.0.1') {
      final usbOk = await V2EndpointProbe.verify(
        ip: '127.0.0.1',
        port: PhotoMateV2Constants.signalPort,
        deviceId: transferDevice.deviceId,
        deviceName: transferDevice.deviceName,
        platform: transferDevice.platform,
        quiet: true,
        timeout: const Duration(seconds: 3),
      );
      if (!usbOk) {
        final wifi = _wifiDesktop();
        if (wifi != null) {
          transferDevice = wifi;
        }
      }
    }
    _lastDevice = transferDevice;
    final wifiFallback = _wifiFallbackFor(transferDevice);
    if (transferDevice.protocolVersion >= PhotoMateV2Constants.protocolVersion) {
      final batchId = pending['batchId'] as String?;
      if (batchId != null && batchId.isNotEmpty) {
        await _transferServiceV2.resumeBatch(
          files,
          transferDevice,
          batchId: batchId,
          wifiFallback: wifiFallback,
        );
      } else {
        await _transferServiceV2.startTransfer(
          files,
          transferDevice,
          wifiFallback: wifiFallback,
        );
      }
    } else {
      await _transferService.resumePendingTransfer(files, transferDevice);
    }
    _emitTask();
    await _backgroundService.registerBackgroundTask();
    return true;
  }

  DeviceInfo? _deviceFromPending(Map<String, dynamic> pending) {
    final mode =
        TransferMode.fromString(pending['transferMode'] as String? ?? 'wifi');
    final savedIp = pending['deviceIp'] as String? ?? '';
    // pending 里若是 USB 地址，优先用发现到的 WiFi PC，避免一恢复就打 127.0.0.1
    if (mode == TransferMode.usb || savedIp == '127.0.0.1') {
      final liveUsb = _usbDesktop();
      if (liveUsb != null) return liveUsb;
      final wifi = _wifiDesktop();
      if (wifi != null) return wifi;
      return DeviceInfo(
        deviceId: pending['deviceId'] as String? ?? 'pending-pc',
        deviceName: pending['deviceName'] as String? ?? '电脑',
        platform: pending['devicePlatform'] as String? ?? 'windows',
        ip: '127.0.0.1',
        port: pending['devicePort'] as int? ?? PhotoMateV2Constants.signalPort,
        protocolVersion: PhotoMateV2Constants.protocolVersion,
        transferMode: TransferMode.usb,
      );
    }
    if (savedIp.isEmpty) return null;

    return DeviceInfo(
      deviceId: pending['deviceId'] as String? ?? 'pending-pc',
      deviceName: pending['deviceName'] as String? ?? '电脑',
      platform: pending['devicePlatform'] as String? ?? 'windows',
      ip: savedIp,
      port: pending['devicePort'] as int? ?? PhotoMateV2Constants.signalPort,
      protocolVersion: PhotoMateV2Constants.protocolVersion,
      transferMode: mode,
    );
  }

  void setLastDevice(DeviceInfo device) => _lastDevice = device;

  @override
  Future<void> pauseTransfer() async {
    if (_useV2) {
      _transferServiceV2.pause();
    } else {
      _transferService.pause();
    }
  }

  @override
  Future<void> resumeTransfer() async {
    if (_useV2) {
      await _transferServiceV2.resumeTransfer();
    } else {
      await _transferService.resumeTransfer();
    }
  }

  @override
  Future<void> cancelTransfer() async {
    if (_transferServiceV2.isTransferring) {
      await _transferServiceV2.cancel();
    } else {
      await _transferService.cancel();
    }
    _emitTask();
  }

  @override
  Future<bool> enableBackgroundTransfer() async {
    return _backgroundService.registerBackgroundTask();
  }
}
