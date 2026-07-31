import 'dart:io';
import 'dart:typed_data';

import 'package:photomate_protocol/photomate_protocol.dart';

import '../../core/utils/transfer_logger.dart';

/// 根据链路透传能力选择 3 或 8 路并行数据通道
class TransferSpeedProbe {
  TransferSpeedProbe._();

  static const _probeBytes = 384 * 1024;

  /// 在独立数据连接上测速（Mbps）
  static Future<double> measureDataLinkMbps(
    String dataIp,
    String sessionToken,
  ) async {
    Socket? socket;
    try {
      final sw = Stopwatch()..start();
      socket = await Socket.connect(
        dataIp,
        PhotoMateV2Constants.dataPort,
        timeout: const Duration(seconds: 3),
      );
      try {
        socket.setOption(SocketOption.tcpNoDelay, true);
      } catch (_) {}

      socket.add(V2Codec.encodeFrame(
        V2MessageType.handshakeReq,
        V2Codec.encodeJson({'sessionToken': sessionToken}),
      ));

      final block = Uint8List(128 * 1024);
      final blockCount = _probeBytes ~/ block.length;
      for (var i = 0; i < blockCount; i++) {
        socket.add(block);
      }
      await socket.flush();
      sw.stop();

      final seconds = sw.elapsedMicroseconds / 1000000.0;
      if (seconds <= 0) return 0;
      return (_probeBytes * 8) / seconds / 1000000.0;
    } catch (e) {
      TransferLogger.instance.warn('V2', '链路测速失败', {'error': e.toString()});
      return 0;
    } finally {
      socket?.destroy();
    }
  }

  /// 返回目标并行流数量（受服务端 maxStreams 与传输模式限制）
  static Future<int> chooseParallelStreams({
    required String dataIp,
    required String? sessionToken,
    required int serverMaxStreams,
    required TransferMode transferMode,
  }) async {
    final cap = serverMaxStreams.clamp(1, PhotoMateV2Constants.wifiMaxStreams);

    // USB / 127.0.0.1：adb reverse 多路易堵，强制 ≤2
    if (transferMode == TransferMode.usb || dataIp == '127.0.0.1') {
      return PhotoMateV2Constants.usbParallelStreams.clamp(1, cap);
    }

    if (cap <= PhotoMateV2Constants.wifiParallelSlow) {
      return cap;
    }

    if (sessionToken == null || sessionToken.isEmpty) {
      return PhotoMateV2Constants.wifiParallelSlow;
    }

    final mbps = await measureDataLinkMbps(dataIp, sessionToken);
    TransferLogger.instance.info('V2', 'WiFi 链路测速', {
      'mbps': mbps.toStringAsFixed(1),
      'threshold': PhotoMateV2Constants.wifiFastThresholdMbps,
    });

    if (mbps >= PhotoMateV2Constants.wifiFastThresholdMbps) {
      return PhotoMateV2Constants.wifiParallelFast.clamp(1, cap);
    }
    return PhotoMateV2Constants.wifiParallelSlow.clamp(1, cap);
  }
}