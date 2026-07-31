import 'package:photomate_protocol/photomate_protocol.dart';

import '../../domain/entities/media_entity.dart';
import '../../domain/repositories/device_repository.dart';
import '../services/discovery_service.dart';

class DeviceRepositoryImpl implements DeviceRepository {
  DeviceRepositoryImpl({required DiscoveryService discoveryService})
      : _discoveryService = discoveryService;

  final DiscoveryService _discoveryService;

  @override
  Stream<List<DeviceInfo>> watchDiscoveredDevices() =>
      _discoveryService.devicesStream;

  @override
  Stream<ConnectionStatus> watchConnectionStatus() =>
      _discoveryService.statusStream;

  @override
  Future<void> startDiscovery() => _discoveryService.start();

  @override
  Future<void> stopDiscovery() => _discoveryService.stop();

  @override
  DeviceInfo? get connectedDevice => _discoveryService.connectedDevice;

  @override
  TransferMode get currentMode => _discoveryService.currentMode;

  @override
  ConnectionStatus get connectionStatus => _discoveryService.currentStatus;
}
