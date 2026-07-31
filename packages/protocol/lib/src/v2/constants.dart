/// PhotoMate 协议 v2 常量
class PhotoMateV2Constants {
  PhotoMateV2Constants._();

  static const int protocolVersion = 2;
  static const int discoveryPort = 52888;
  static const int signalPort = 52889;
  static const int dataPort = 52892;
  static const int apkPort = 52891;

  static const String discoveryMagic = 'PHOTOMATE_DISCOVER_v2';

  static const int imageChunkSize = 256 * 1024;
  static const int videoChunkSize = 4 * 1024 * 1024;

  static const int heartbeatIntervalSec = 3;
  static const int heartbeatTimeoutSec = 45;

  /// batch init 等待 ACK 超时：文件越多、元数据越大，电脑端处理越久
  static Duration batchInitAckTimeout(int fileCount) {
    final extra = (fileCount ~/ 200) * 10;
    final sec = (30 + extra).clamp(30, 600);
    return Duration(seconds: sec);
  }

  /// 每路数据连接允许在途分片数（滑动窗口）
  static const int chunkWindowSize = 6;

  /// USB 窗口宜小，避免 adb reverse 堆积导致 ACK 超时
  static const int chunkWindowUsb = 3;

  /// 信令回退模式下单路窗口（避免挤占信令通道）
  static const int chunkWindowSignal = 2;

  /// 数据通道每 N 片 flush 一次，减少 syscall
  static const int chunkFlushBatch = 4;

  static const int wifiMaxStreams = 8;

  /// WiFi 并行流：慢速 3 路，快速 8 路
  static const int wifiParallelSlow = 3;
  static const int wifiParallelFast = 8;

  /// USB（adb reverse）并行上限：过高易 CHUNK_ACK 超时
  static const int usbParallelStreams = 2;

  /// 测速高于此值（Mbps）时使用 8 路并行
  static const double wifiFastThresholdMbps = 18.0;
}

class V2MessageType {
  V2MessageType._();

  static const int handshakeReq = 0x0101;
  static const int handshakeRsp = 0x0102;
  static const int batchInit = 0x0201;
  static const int batchInitAck = 0x0202;
  static const int chunkAck = 0x0301;
  static const int fileComplete = 0x0302;
  static const int batchComplete = 0x0303;
  static const int progress = 0x0401;
  static const int control = 0x0402;
  static const int heartbeat = 0x0501;
  static const int heartbeatAck = 0x0502;
  static const int dataChunk = 0x1001;
}
