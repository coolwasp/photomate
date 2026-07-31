import 'dart:async';

import 'dart:io';

import 'dart:typed_data';



import 'package:photomate_protocol/photomate_protocol.dart';



import '../../core/utils/transfer_logger.dart';



/// 轻量 v2 端点探测（发现服务 / 传输前校验）

class V2EndpointProbe {

  V2EndpointProbe._();



  static DateTime? _lastUsbProbeFailLog;

  static DateTime? _lastUsbHandshakeFailLog;

  static const _usbProbeFailLogInterval = Duration(seconds: 30);



  static Future<bool> verify({

    required String ip,

    required int port,

    required String deviceId,

    required String deviceName,

    required String platform,

    Duration timeout = const Duration(seconds: 8),

    bool quiet = false,

  }) async {

    Socket? socket;

    StreamSubscription<Uint8List>? sub;

    try {

      final host = ip == '127.0.0.1' || ip == 'localhost'

          ? InternetAddress.loopbackIPv4

          : InternetAddress.tryParse(ip);

      if (host == null) {

        _logUsbFail(

          quiet: quiet,

          stage: 'resolve',

          ip: ip,

          port: port,

          error: 'invalid ip',

        );

        return false;

      }



      socket = await Socket.connect(

        host,

        port,

        timeout: timeout,

      );

      final buf = BytesBuilder(copy: false);

      final done = Completer<bool>();



      sub = socket.listen(

        (data) {

          buf.add(data);

          final bytes = buf.toBytes();

          final (frame, _) = V2Codec.decodeNext(Uint8List.fromList(bytes));

          if (frame != null && frame.type == V2MessageType.handshakeRsp) {

            final json = V2Codec.decodeJson(frame.payload);

            if (!done.isCompleted) {

              done.complete(json['sessionToken'] != null);

            }

          }

        },

        onError: (Object e) {

          if (!done.isCompleted) done.complete(false);

          _logUsbFail(

            quiet: quiet,

            stage: 'socket',

            ip: ip,

            port: port,

            error: e.toString(),

          );

        },

        onDone: () {

          if (!done.isCompleted) done.complete(false);

        },

      );



      final req = {

        'protocolVersion': PhotoMateV2Constants.protocolVersion,

        'deviceId': deviceId,

        'deviceName': deviceName,

        'platform': platform,

        'sessionId': 'probe-${DateTime.now().millisecondsSinceEpoch}',

        'networkType': ip == '127.0.0.1' ? 'usb' : 'wifi',

        'freeBytes': 0,

      };

      socket.add(

        V2Codec.encodeFrame(V2MessageType.handshakeReq, V2Codec.encodeJson(req)),

      );

      await socket.flush();



      final ok = await done.future.timeout(timeout, onTimeout: () {

        _logUsbHandshakeFail(quiet: quiet, ip: ip, port: port);

        return false;

      });

      if (!ok && !done.isCompleted) {

        _logUsbHandshakeFail(quiet: quiet, ip: ip, port: port);

      }

      return ok;

    } catch (e) {

      _logUsbFail(

        quiet: quiet,

        stage: 'connect',

        ip: ip,

        port: port,

        error: e.toString(),

      );

      return false;

    } finally {

      await sub?.cancel();

      await socket?.close();

    }

  }



  static void _logUsbFail({

    required bool quiet,

    required String stage,

    required String ip,

    required int port,

    required String error,

  }) {

    if (!quiet) {

      TransferLogger.instance.error('V2', '端点探测失败', {

        'stage': stage,

        'ip': ip,

        'port': port,

        'error': error,

      });

      return;

    }

    // quiet：WiFi 存在探活失败不刷日志；仅 USB 反向通道失败才节流告警
    if (ip != '127.0.0.1' && ip != 'localhost') return;
    if (!_shouldLog(_lastUsbProbeFailLog)) return;
    _lastUsbProbeFailLog = DateTime.now();
    final refused = error.contains('Connection refused');
    TransferLogger.instance.warn('V2', 'USB 反向通道连接失败', {
      'stage': stage,
      'ip': ip,
      'port': port,
      'error': error,
      'hint': refused
          ? 'Connection refused：电脑 network 详情 USB 须为「已就绪」；若仍显示未连接手机须开 USB 调试；关闭旧 Electron 影伴（占 52889）；点「重启 adb 服务」'
          : '请确认 desktop-go 已打开且 USB 状态为「已就绪」',
    });
  }



  static void _logUsbHandshakeFail({

    required bool quiet,

    required String ip,

    required int port,

  }) {

    if (!quiet) {

      TransferLogger.instance.error('V2', '端点探测握手超时', {'ip': ip, 'port': port});

      return;

    }

    if (ip != '127.0.0.1' && ip != 'localhost') return;
    if (!_shouldLog(_lastUsbHandshakeFailLog)) return;

    _lastUsbHandshakeFailLog = DateTime.now();

    TransferLogger.instance.warn('V2', 'USB 通道已连通但 V2 握手失败', {

      'ip': ip,

      'port': port,

      'hint': '请使用 desktop-go 版电脑端（V2 协议）；旧版 Electron 不支持 USB V2 传输',

    });

  }



  static bool _shouldLog(DateTime? last) {
    final now = DateTime.now();
    if (last != null && now.difference(last) < _usbProbeFailLogInterval) {
      return false;
    }
    return true;
  }

  /// 仅检测 TCP 是否可连（用于 USB 数据口 52892，无需 V2 握手）
  static Future<bool> tcpReachable({
    required String ip,
    required int port,
    Duration timeout = const Duration(seconds: 2),
  }) async {
    Socket? socket;
    try {
      final host = ip == '127.0.0.1' || ip == 'localhost'
          ? InternetAddress.loopbackIPv4
          : InternetAddress.tryParse(ip);
      if (host == null) return false;
      socket = await Socket.connect(host, port, timeout: timeout);
      return true;
    } catch (_) {
      return false;
    } finally {
      await socket?.close();
    }
  }
}



class V2ConnectTarget {

  const V2ConnectTarget({required this.ip, required this.port, required this.label});



  final String ip;

  final int port;

  final String label;

}



List<V2ConnectTarget> buildV2ConnectTargets(

  DeviceInfo device, {

  DeviceInfo? wifiFallback,

}) {

  final port = device.protocolVersion >= PhotoMateV2Constants.protocolVersion

      ? device.port

      : PhotoMateV2Constants.signalPort;

  final signalPort = port == PhotoMateConstants.transferPort ||

          port == PhotoMateV2Constants.signalPort

      ? PhotoMateV2Constants.signalPort

      : port;



  final targets = <V2ConnectTarget>[];



  void addWifi(String ip, String label) {

    if (ip.isEmpty || ip == '127.0.0.1') return;

    if (targets.any((t) => t.ip == ip && t.port == signalPort)) return;

    targets.add(V2ConnectTarget(ip: ip, port: signalPort, label: label));

  }



  if (device.transferMode == TransferMode.usb || device.ip == '127.0.0.1') {
    // USB 优先，但务必附带 WiFi 回退；reverse 未就绪时不应只卡在 127.0.0.1
    targets.add(
      V2ConnectTarget(
        ip: '127.0.0.1',
        port: signalPort,
        label: 'usb-localhost',
      ),
    );
    addWifi(wifiFallback?.ip ?? '', 'wifi-fallback');
  } else {

    addWifi(device.ip, 'wifi-primary');

    if (wifiFallback != null) {

      addWifi(wifiFallback.ip, 'wifi-alt');

    }

  }



  return targets;

}


