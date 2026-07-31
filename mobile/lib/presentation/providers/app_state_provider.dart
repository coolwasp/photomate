import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:photomate_protocol/photomate_protocol.dart';

import '../../core/di/service_locator.dart';
import '../../data/repositories/transfer_repository_impl.dart';
import '../../domain/entities/media_entity.dart';

class AppStateProvider extends ChangeNotifier {
  ConnectionStatus _connectionStatus = ConnectionStatus.disconnected;
  List<DeviceInfo> _devices = [];
  TransferMode _transferMode = TransferMode.auto;
  bool _permissionsGranted = false;

  StreamSubscription? _deviceSub;
  StreamSubscription? _statusSub;

  ConnectionStatus get connectionStatus => _connectionStatus;
  List<DeviceInfo> get devices => _devices;
  TransferMode get transferMode => _transferMode;
  bool get permissionsGranted => _permissionsGranted;
  DeviceInfo? get connectedDevice =>
      ServiceLocator.deviceRepository.connectedDevice;

  bool get isConnected =>
      connectedDevice != null ||
      _connectionStatus == ConnectionStatus.connected ||
      _connectionStatus == ConnectionStatus.usbConnected;

  Future<void> initialize() async {
    _permissionsGranted =
        await ServiceLocator.mediaRepository.requestPermissions();

    if (await Permission.notification.isDenied) {
      await Permission.notification.request();
    }

    final deviceRepo = ServiceLocator.deviceRepository;
    _connectionStatus = deviceRepo.connectionStatus;

    _deviceSub = deviceRepo.watchDiscoveredDevices().listen((devices) {
      _devices = devices;
      notifyListeners();
    });

    _statusSub = deviceRepo.watchConnectionStatus().listen((status) {
      _connectionStatus = status;
      notifyListeners();

      if (isConnected && connectedDevice != null) {
        final repo =
            ServiceLocator.transferRepository as TransferRepositoryImpl;
        repo.setLastDevice(connectedDevice!);
      }

      for (final listener in _connectionResumeListeners) {
        listener();
      }
    });

    await deviceRepo.startDiscovery();
    _connectionStatus = deviceRepo.connectionStatus;
    notifyListeners();
  }

  final List<VoidCallback> _connectionResumeListeners = [];

  void watchConnectionForResume(VoidCallback onConnected) {
    if (!_connectionResumeListeners.contains(onConnected)) {
      _connectionResumeListeners.add(onConnected);
    }
  }

  void unwatchConnectionForResume(VoidCallback onConnected) {
    _connectionResumeListeners.remove(onConnected);
  }

  @override
  void dispose() {
    _deviceSub?.cancel();
    _statusSub?.cancel();
    super.dispose();
  }
}
