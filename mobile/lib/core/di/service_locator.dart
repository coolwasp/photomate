import '../../data/repositories/device_repository_impl.dart';
import '../../data/repositories/media_repository_impl.dart';
import '../../data/repositories/transfer_repository_impl.dart';
import '../../data/services/background_transfer_service.dart';
import '../../data/services/connectivity_monitor.dart';
import '../../data/services/discovery_service.dart';
import '../../data/services/transfer_service.dart';
import '../../data/services/transfer_service_v2.dart';
import '../../domain/repositories/device_repository.dart';
import '../device_info_helper.dart';
import '../utils/transfer_logger.dart';

/// 简易依赖注入容器
class ServiceLocator {
  ServiceLocator._();

  static late DeviceRepository deviceRepository;
  static late MediaRepository mediaRepository;
  static late TransferRepository transferRepository;
  static late DiscoveryService discoveryService;
  static late TransferService transferService;
  static late TransferServiceV2 transferServiceV2;
  static late BackgroundTransferService backgroundTransferService;
  static late ConnectivityMonitor connectivityMonitor;

  static Future<void> init() async {
    final deviceId = await DeviceInfoHelper.getDeviceId();
    final deviceName = await DeviceInfoHelper.getDeviceName();
    final platform = DeviceInfoHelper.getPlatform();

    discoveryService = DiscoveryService(
      deviceId: deviceId,
      deviceName: deviceName,
      platform: platform,
    );

    transferService = TransferService(
      deviceId: deviceId,
      deviceName: deviceName,
      platform: platform,
    );

    transferServiceV2 = TransferServiceV2(
      deviceId: deviceId,
      deviceName: deviceName,
      platform: platform,
    );

    discoveryService.isTransferActive = () =>
        transferService.isTransferring || transferServiceV2.isTransferring;

    discoveryService.onTransportChanged = () {
      transferServiceV2.onDiscoveryTransportChanged();
      transferService.onDiscoveryTransportChanged();
    };

    transferServiceV2.attachDiscovery(discoveryService);

    connectivityMonitor = ConnectivityMonitor(
      discoveryService: discoveryService,
      onNetworkRestored: transferServiceV2.onNetworkRestored,
    );

    backgroundTransferService = BackgroundTransferService(
      transferService: transferService,
    );

    deviceRepository = DeviceRepositoryImpl(discoveryService: discoveryService);
    mediaRepository = MediaRepositoryImpl();
    transferRepository = TransferRepositoryImpl(
      transferService: transferService,
      transferServiceV2: transferServiceV2,
      backgroundTransferService: backgroundTransferService,
      discoveryService: discoveryService,
    );

    await backgroundTransferService.init();
    await TransferLogger.instance.init();
    connectivityMonitor.start();
  }
}
