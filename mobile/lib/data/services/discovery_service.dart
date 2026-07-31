import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:photomate_protocol/photomate_protocol.dart';

import '../../core/i18n/l10n.dart';
import '../../domain/entities/media_entity.dart';
import 'v2_connect_probe.dart';

/// UDP 设备发现 + 自动连接（WiFi / USB adb reverse 无感切换）
class DiscoveryService {
  DiscoveryService({
    required this.deviceId,
    required this.deviceName,
    required this.platform,
  });

  final String deviceId;
  final String deviceName;
  final String platform;

  RawDatagramSocket? _socket;
  Timer? _broadcastTimer;
  Timer? _probeTimer;
  String? _localIp;
  bool _usbProbeActive = false;
  int _usbFailStreak = 0;

  /// 连续失败多次才清 USB；过低会在 adb 瞬抖时「连上又断」
  static const _usbFailClearThreshold = 10;
  DateTime? _usbHoldUntil;
  static const _usbHoldAfterSuccess = Duration(seconds: 45);
  DateTime? _lastUsbHandshakeProbe;
  static const _usbHandshakeInterval = Duration(seconds: 20);
  DateTime? _lastWifiPresenceProbe;
  static const _wifiPresenceMinInterval = Duration(seconds: 4);

  /// adb reverse 是否可用（供连接策略判断）
  bool get isUsbReverseActive => _usbProbeActive;

  /// 传输进行中时为 true，此时跳过对传输端口的 TCP 探活，避免干扰传输连接
  bool Function()? isTransferActive;

  /// WiFi/USB 传输通道切换时通知传输层重置空闲连接
  void Function()? onTransportChanged;

  static const _usbLocalDeviceId = 'photomate-usb-localhost';
  static const _pcStaleMs = 45000;

  final _devicesController = StreamController<List<DeviceInfo>>.broadcast();
  final _statusController = StreamController<ConnectionStatus>.broadcast();

  final Map<String, DeviceInfo> _discoveredDevices = {};
  DeviceInfo? connectedDevice;
  TransferMode currentMode = TransferMode.auto;
  ConnectionStatus _currentStatus = ConnectionStatus.disconnected;

  Stream<List<DeviceInfo>> get devicesStream => _devicesController.stream;
  Stream<ConnectionStatus> get statusStream => _statusController.stream;
  ConnectionStatus get currentStatus => _currentStatus;
  List<DeviceInfo> get discoveredDevices =>
      List.unmodifiable(_discoveredDevices.values);

  Future<void> start() async {
    _setStatus(ConnectionStatus.discovering);
    await _resolveLocalIp();

    _socket = await RawDatagramSocket.bind(
      InternetAddress.anyIPv4,
      PhotoMateConstants.discoveryPort,
      reuseAddress: true,
      reusePort: true,
    );

    _socket!.broadcastEnabled = true;
    _socket!.listen(_onDatagram);

    _broadcastTimer = Timer.periodic(
      const Duration(milliseconds: PhotoMateConstants.discoveryIntervalMs),
      (_) => _broadcastPresence(),
    );

    _probeTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) async {
        if (isTransferActive?.call() == true) return;
        await _probeUsbReverse();
        // 向已发现的 WiFi 电脑做 TCP 探活，弥补「手机收到广播、电脑收不到手机 UDP」的单向发现
        await _probeWifiPresence();
        await _refreshConnectionState();
      },
    );

    _broadcastPresence();
    await _probeUsbReverse();
    await _probeWifiPresence();
  }

  Future<void> stop() async {
    _broadcastTimer?.cancel();
    _probeTimer?.cancel();
    _socket?.close();
    _setStatus(ConnectionStatus.disconnected);
    connectedDevice = null;
    _usbProbeActive = false;
    _usbFailStreak = 0;
    _usbHoldUntil = null;
  }

  void _setStatus(ConnectionStatus status) {
    _currentStatus = status;
    if (!_statusController.isClosed) {
      _statusController.add(status);
    }
  }

  /// 传输断线重连时刷新本机 IP 并广播，便于电脑重新发现手机
  Future<void> refreshForReconnect() async {
    await _resolveLocalIp();
    _broadcastPresence();
  }

  Future<void> _resolveLocalIp() async {
    try {
      for (final interface in await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLinkLocal: false,
      )) {
        for (final addr in interface.addresses) {
          if (!addr.isLoopback) {
            _localIp = addr.address;
            return;
          }
        }
      }
    } catch (_) {
      // fallback
    }
    _localIp ??= '127.0.0.1';
  }

  void _broadcastPresence() {
    if (_socket == null) return;

    final packet = DiscoveryPacket(
      deviceId: deviceId,
      deviceName: deviceName,
      platform: platform,
      ip: _localIp ?? '127.0.0.1',
      port: PhotoMateV2Constants.signalPort,
      dataPort: PhotoMateV2Constants.dataPort,
      protocolVersion: PhotoMateV2Constants.protocolVersion,
      transferMode:
          currentMode == TransferMode.auto ? TransferMode.wifi : currentMode,
    );

    final data = utf8.encode(packet.encode());
    for (final target in _broadcastTargets(_localIp)) {
      try {
        _socket!.send(
          data,
          InternetAddress(target),
          PhotoMateConstants.discoveryPort,
        );
      } catch (_) {}
    }
  }

  List<String> _broadcastTargets(String? ip) {
    final targets = <String>[PhotoMateConstants.broadcastAddress];
    if (ip != null && ip.isNotEmpty) {
      final parts = ip.split('.');
      if (parts.length == 4) {
        targets.add('${parts[0]}.${parts[1]}.${parts[2]}.255');
      }
    }
    return targets;
  }

  void _onDatagram(RawSocketEvent event) {
    if (event != RawSocketEvent.read) return;

    final datagram = _socket!.receive();
    if (datagram == null) return;

    final senderIp = datagram.address.address;
    final data = utf8.decode(datagram.data);
    final packet = DiscoveryPacket.decode(data);
    if (packet == null || packet.deviceId == deviceId) return;

    if (!_isDesktopPlatform(packet.platform)) return;

    final base = packet.toDeviceInfo();
    // 使用 UDP 来源 IP，避免 PC 广播包内 IP（虚拟网卡）不正确
    final device = DeviceInfo(
      deviceId: base.deviceId,
      deviceName: base.deviceName,
      platform: base.platform,
      ip: senderIp,
      port: base.port,
      dataPort: base.dataPort,
      protocolVersion: base.protocolVersion,
      transferMode: TransferMode.wifi,
      lastSeen: DateTime.now(),
    );
    _discoveredDevices[device.deviceId] = device;
    _publishDevices();
    _selectBestDevice();

    _unicastPresenceTo(senderIp);
    // 尽快 TCP 探活，让电脑立刻显示手机在线（不等 5 秒定时器）
    unawaited(_probeWifiPresence());
  }

  void _unicastPresenceTo(String targetIp) {
    if (_socket == null || targetIp.isEmpty) return;

    final packet = DiscoveryPacket(
      deviceId: deviceId,
      deviceName: deviceName,
      platform: platform,
      ip: _localIp ?? '127.0.0.1',
      port: PhotoMateV2Constants.signalPort,
      dataPort: PhotoMateV2Constants.dataPort,
      protocolVersion: PhotoMateV2Constants.protocolVersion,
      transferMode:
          currentMode == TransferMode.auto ? TransferMode.wifi : currentMode,
    );

    try {
      _socket!.send(
        utf8.encode(packet.encode()),
        InternetAddress(targetIp),
        PhotoMateConstants.discoveryPort,
      );
    } catch (_) {
      // 单播失败时仍依赖周期广播
    }
  }

  /// Android adb reverse：探测 127.0.0.1 信令/数据端口是否可达
  Future<void> _probeUsbReverse() async {
    if (isTransferActive?.call() == true) return;

    // 纯 WiFi 模式且已有 WiFi 电脑时跳过 USB 探活；auto/usb 模式仍需探测以便插线后切换
    final hasWifiPc = _discoveredDevices.values.any(
      (d) => d.transferMode != TransferMode.usb && d.ip != '127.0.0.1',
    );
    if (hasWifiPc && currentMode == TransferMode.wifi) {
      if (_usbProbeActive) {
        _usbProbeActive = false;
        _usbFailStreak = 0;
        _usbHoldUntil = null;
        _discoveredDevices.remove(_usbLocalDeviceId);
        _publishDevices();
      }
      return;
    }

    final ready = await _isUsbReverseReady();
    if (ready) {
      _usbFailStreak = 0;
      _usbProbeActive = true;
      _usbHoldUntil = DateTime.now().add(_usbHoldAfterSuccess);

      final wifiPc = _discoveredDevices.values
          .where((d) => d.transferMode != TransferMode.usb)
          .firstOrNull;

      // USB 设备使用独立 ID，避免覆盖 WiFi 发现条目
      final usbDevice = DeviceInfo(
        deviceId: _usbLocalDeviceId,
        deviceName: wifiPc?.deviceName != null
            ? '${wifiPc!.deviceName} (USB)'
            : L10n.t('device.pc_usb'),
        platform: wifiPc?.platform ?? 'windows',
        ip: '127.0.0.1',
        port: wifiPc?.port ?? PhotoMateV2Constants.signalPort,
        dataPort: wifiPc?.dataPort ?? PhotoMateV2Constants.dataPort,
        protocolVersion:
            wifiPc?.protocolVersion ?? PhotoMateV2Constants.protocolVersion,
        transferMode: TransferMode.usb,
        lastSeen: DateTime.now(),
      );

      _discoveredDevices[_usbLocalDeviceId] = usbDevice;
      _publishDevices();
      _selectBestDevice();
      return;
    }

    // 传输刚结束或 adb 瞬抖时，不要一次失败就清 USB，避免「连上又断」
    if (_usbProbeActive) {
      final hold = _usbHoldUntil;
      if (hold != null && DateTime.now().isBefore(hold)) {
        return;
      }
      _usbFailStreak++;
      if (_usbFailStreak < _usbFailClearThreshold) {
        return;
      }
      _usbProbeActive = false;
      _usbFailStreak = 0;
      _usbHoldUntil = null;
      _discoveredDevices.remove(_usbLocalDeviceId);
      if (connectedDevice?.deviceId == _usbLocalDeviceId ||
          (connectedDevice?.ip == '127.0.0.1' &&
              connectedDevice?.transferMode == TransferMode.usb)) {
        connectedDevice = null;
        // 有 WiFi PC 时直接切过去，不要落到「发现中」闪断
        _publishDevices();
        _selectBestDevice();
        if (connectedDevice == null) {
          _setStatus(ConnectionStatus.discovering);
        }
        return;
      }
      _publishDevices();
      _selectBestDevice();
    }
  }

  Future<bool> _isUsbReverseReady() async {
    // 连接状态以 TCP 可达为准，避免握手超时造成「有线已连接 → 正在寻找电脑」。
    // V2 握手降频执行，用于通知电脑端「手机在线」并校验协议。
    final tcpOk = await V2EndpointProbe.tcpReachable(
      ip: '127.0.0.1',
      port: PhotoMateV2Constants.signalPort,
      timeout: const Duration(seconds: 2),
    );
    if (!tcpOk) return false;

    final now = DateTime.now();
    final due = _lastUsbHandshakeProbe == null ||
        now.difference(_lastUsbHandshakeProbe!) >= _usbHandshakeInterval;
    if (due) {
      _lastUsbHandshakeProbe = now;
      unawaited(
        V2EndpointProbe.verify(
          ip: '127.0.0.1',
          port: PhotoMateV2Constants.signalPort,
          deviceId: deviceId,
          deviceName: deviceName,
          platform: platform,
          quiet: true,
          timeout: const Duration(seconds: 3),
        ),
      );
    }
    return true;
  }

  /// 对 WiFi 发现到的电脑发 probe 握手，让电脑 UI 能显示「手机在线」
  /// （UDP 手机→电脑常被防火墙/AP 隔离拦截，TCP 52889 通常已放行）
  Future<void> _probeWifiPresence() async {
    if (isTransferActive?.call() == true) return;

    final now = DateTime.now();
    if (_lastWifiPresenceProbe != null &&
        now.difference(_lastWifiPresenceProbe!) < _wifiPresenceMinInterval) {
      return;
    }

    final wifiPcs = _discoveredDevices.values
        .where(
          (d) =>
              d.transferMode != TransferMode.usb &&
              d.ip.isNotEmpty &&
              d.ip != '127.0.0.1',
        )
        .toList();
    if (wifiPcs.isEmpty) return;

    _lastWifiPresenceProbe = now;
    for (final pc in wifiPcs) {
      final port = pc.port > 0 ? pc.port : PhotoMateV2Constants.signalPort;
      // 忽略结果：成功时电脑会收到 probe 并更新「手机在线」；失败不影响本机已连接状态
      await V2EndpointProbe.verify(
        ip: pc.ip,
        port: port,
        deviceId: deviceId,
        deviceName: deviceName,
        platform: platform,
        timeout: const Duration(seconds: 3),
        quiet: true,
      );
    }
  }

  bool _isDesktopPlatform(String platform) {
    final p = platform.toLowerCase();
    return p == 'windows' ||
        p == 'win32' ||
        p == 'macos' ||
        p == 'darwin' ||
        p == 'linux';
  }

  void _publishDevices() {
    _pruneStaleDevices();
    if (!_devicesController.isClosed) {
      _devicesController.add(_discoveredDevices.values.toList());
    }
  }

  void _pruneStaleDevices() {
    final now = DateTime.now();
    _discoveredDevices.removeWhere((id, device) {
      if (id == _usbLocalDeviceId) return false;
      if (device.ip == '127.0.0.1' && device.transferMode == TransferMode.usb) {
        return false;
      }
      final lastSeen = device.lastSeen ?? now;
      final age = now.difference(lastSeen).inMilliseconds;
      return age > _pcStaleMs;
    });
  }

  void _selectBestDevice() {
    _pruneStaleDevices();
    if (_discoveredDevices.isEmpty) {
      if (connectedDevice == null) {
        _setStatus(ConnectionStatus.discovering);
      }
      return;
    }

    DeviceInfo? bestWifi;
    DeviceInfo? bestUsbAndroid;
    DeviceInfo? bestUsbIos;

    for (final d in _discoveredDevices.values) {
      if (d.transferMode != TransferMode.usb) {
        bestWifi ??= d;
        continue;
      }

      if (d.ip == '127.0.0.1') {
        bestUsbAndroid = d;
      } else {
        bestUsbIos = d;
      }
    }

    DeviceInfo? best;

    switch (currentMode) {
      case TransferMode.wifi:
        // 无 WiFi 电脑时回退到 USB，避免线已插好却一直「寻找电脑」
        best = bestWifi ?? bestUsbIos ?? bestUsbAndroid;
        break;
      case TransferMode.usb:
        if (bestUsbAndroid != null) {
          best = bestUsbAndroid;
        } else {
          best = bestUsbIos;
        }
        break;
      case TransferMode.auto:
        if (bestUsbAndroid != null) {
          best = bestUsbAndroid;
        } else {
          best = bestUsbIos ?? bestWifi;
        }
        break;
    }
    if (best == null && currentMode != TransferMode.usb) {
      best = _discoveredDevices.values.firstOrNull;
    }

    if (best == null) {
      if (connectedDevice == null) {
        _setStatus(ConnectionStatus.discovering);
      }
      return;
    }

    final prev = connectedDevice;
    connectedDevice = best;
    // 保持 auto，勿固化为 wifi/usb，否则插线后会被「纯 WiFi」分支跳过 USB 探活

    final prevUsb = prev != null &&
        (prev.transferMode == TransferMode.usb || prev.ip == '127.0.0.1');
    final nowUsb =
        best.transferMode == TransferMode.usb || best.ip == '127.0.0.1';
    if (prev?.deviceId != best.deviceId ||
        prev?.ip != best.ip ||
        prevUsb != nowUsb) {
      _notifyTransportChanged();
    }

    _setStatus(
      best.transferMode == TransferMode.usb
          ? ConnectionStatus.usbConnected
          : ConnectionStatus.connected,
    );
  }

  Future<void> _refreshConnectionState() async {
    if (isTransferActive?.call() == true) return;
    // USB 探活由周期定时器单独调用，避免同一轮双重探测放大失败误判
    _pruneStaleDevices();

    if (_discoveredDevices.isEmpty) {
      if (connectedDevice == null) {
        _setStatus(ConnectionStatus.discovering);
      }
      return;
    }

    if (connectedDevice == null) {
      _selectBestDevice();
      return;
    }

    final device = connectedDevice!;
    final lastSeen = device.lastSeen;
    if (lastSeen != null &&
        DateTime.now().difference(lastSeen).inMilliseconds > _pcStaleMs) {
      if (_discoveredDevices.containsKey(device.deviceId)) {
        _selectBestDevice();
      } else {
        connectedDevice = null;
        _setStatus(ConnectionStatus.discovering);
      }
      return;
    }

    _setStatus(
      device.transferMode == TransferMode.usb
          ? ConnectionStatus.usbConnected
          : ConnectionStatus.connected,
    );
  }

  void markTcpConnected(DeviceInfo device) {
    connectedDevice = device;
    currentMode = device.transferMode;
    _discoveredDevices[device.deviceId] = device;
    _setStatus(
      device.transferMode == TransferMode.usb
          ? ConnectionStatus.usbConnected
          : ConnectionStatus.connected,
    );
    _publishDevices();
  }

  void switchToUsb() {
    currentMode = TransferMode.usb;
    _broadcastPresence();
    _probeUsbReverse().then((_) {
      _selectBestDevice();
      _notifyTransportChanged();
    });
  }

  void switchToAuto() {
    currentMode = TransferMode.auto;
    _broadcastPresence();
    _probeUsbReverse().then((_) {
      _selectBestDevice();
      _notifyTransportChanged();
    });
  }

  void switchToWifi() {
    currentMode = TransferMode.wifi;
    _resolveLocalIp().then((_) {
      _broadcastPresence();
      _selectBestDevice();
      _notifyTransportChanged();
    });
  }

  void _notifyTransportChanged() {
    onTransportChanged?.call();
  }

  void refreshConnection() {
    _refreshConnectionState();
  }

  void dispose() {
    _broadcastTimer?.cancel();
    _probeTimer?.cancel();
    _socket?.close();
    _devicesController.close();
    _statusController.close();
  }
}

extension _FirstOrNull<E> on Iterable<E> {
  E? get firstOrNull {
    final it = iterator;
    return it.moveNext() ? it.current : null;
  }
}
