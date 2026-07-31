import 'dart:convert';

import 'constants.dart';
import 'messages.dart';
import 'v2/constants.dart';

/// UDP 发现广播包
class DiscoveryPacket {
  DiscoveryPacket({
    required this.deviceId,
    required this.deviceName,
    required this.platform,
    required this.ip,
    this.port = PhotoMateConstants.transferPort,
    this.dataPort = PhotoMateV2Constants.dataPort,
    this.protocolVersion = 1,
    this.transferMode = TransferMode.wifi,
  });

  final String deviceId;
  final String deviceName;
  final String platform;
  final String ip;
  final int port;
  final int dataPort;
  final int protocolVersion;
  final TransferMode transferMode;

  Map<String, dynamic> toJson() {
    final isV2 = protocolVersion >= PhotoMateV2Constants.protocolVersion;
    return {
      'magic': isV2
          ? PhotoMateV2Constants.discoveryMagic
          : PhotoMateConstants.discoveryMagic,
      'version': PhotoMateConstants.protocolVersion,
      'deviceId': deviceId,
      'deviceName': deviceName,
      'platform': platform,
      'ip': ip,
      if (isV2) ...{
        'signalPort': port,
        'dataPort': dataPort,
        'protocolVersion': protocolVersion,
      } else ...{
        'port': port,
      },
      'transferMode': transferMode.value,
      'timestamp': DateTime.now().millisecondsSinceEpoch,
      'online': true,
    };
  }

  String encode() => jsonEncode(toJson());

  static DiscoveryPacket? decode(String data) {
    try {
      final json = jsonDecode(data) as Map<String, dynamic>;
      final magic = json['magic'] as String?;
      final isV2 = magic == PhotoMateV2Constants.discoveryMagic;
      if (magic != PhotoMateConstants.discoveryMagic && !isV2) return null;

      return DiscoveryPacket(
        deviceId: json['deviceId'] as String,
        deviceName: json['deviceName'] as String,
        platform: json['platform'] as String,
        ip: json['ip'] as String,
        port: json['signalPort'] as int? ??
            json['port'] as int? ??
            PhotoMateConstants.transferPort,
        dataPort: json['dataPort'] as int? ?? PhotoMateV2Constants.dataPort,
        protocolVersion: json['protocolVersion'] as int? ?? (isV2 ? 2 : 1),
        transferMode: TransferMode.fromString(
          json['transferMode'] as String? ?? 'wifi',
        ),
      );
    } catch (_) {
      return null;
    }
  }

  DeviceInfo toDeviceInfo() => DeviceInfo(
        deviceId: deviceId,
        deviceName: deviceName,
        platform: platform,
        ip: ip,
        port: port,
        dataPort: dataPort,
        protocolVersion: protocolVersion,
        transferMode: transferMode,
        lastSeen: DateTime.now(),
      );
}
