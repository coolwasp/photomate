import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';

import 'discovery_service.dart';

/// 网络状态监听 + WiFi/USB 无感切换
class ConnectivityMonitor {
  ConnectivityMonitor({
    required DiscoveryService discoveryService,
    this.onNetworkRestored,
  }) : _discoveryService = discoveryService;

  final DiscoveryService _discoveryService;
  final void Function()? onNetworkRestored;
  final _connectivity = Connectivity();
  StreamSubscription<List<ConnectivityResult>>? _sub;

  bool _wifiAvailable = true;

  bool get wifiAvailable => _wifiAvailable;

  void start() {
    _sub = _connectivity.onConnectivityChanged.listen(_onChanged);
    _connectivity.checkConnectivity().then(_onChanged);
  }

  void _onChanged(List<ConnectivityResult> results) {
    final hadWifi = _wifiAvailable;
    final hasWifi = results.any(
      (r) => r == ConnectivityResult.wifi || r == ConnectivityResult.ethernet,
    );
    _wifiAvailable = hasWifi;

    _applyBestMode(hasWifi);
    _discoveryService.refreshConnection();
    if (hasWifi && !hadWifi) {
      onNetworkRestored?.call();
    }
  }

  void _applyBestMode(bool hasWifi) {
    // USB 已就绪时优先有线（即使 WiFi 仍连接）
    if (_discoveryService.isUsbReverseActive) {
      _discoveryService.switchToAuto();
      return;
    }
    if (!hasWifi) {
      _discoveryService.switchToUsb();
      return;
    }
    _discoveryService.switchToAuto();
  }

  void onUsbAttached() {
    _discoveryService.switchToAuto();
    _discoveryService.refreshConnection();
  }

  void onUsbDetached() {
    if (_wifiAvailable) {
      _discoveryService.switchToWifi();
    } else {
      _discoveryService.switchToUsb();
    }
  }

  void dispose() {
    _sub?.cancel();
  }
}
