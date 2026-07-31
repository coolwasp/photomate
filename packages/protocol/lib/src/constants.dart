/// PhotoMate 协议常量
class PhotoMateConstants {
  PhotoMateConstants._();

  static const int protocolVersion = 1;
  static const String appName = 'PhotoMate';
  static const String appNameCn = '影伴';

  /// UDP 设备发现端口
  static const int discoveryPort = 52888;

  /// TCP 文件传输端口
  static const int transferPort = 52889;

  /// USB MTP 备用端口
  static const int mtpPort = 52890;

  /// UDP 广播地址
  static const String broadcastAddress = '255.255.255.255';

  /// 发现广播间隔 (毫秒)
  static const int discoveryIntervalMs = 2000;

  /// 心跳间隔 (毫秒)
  static const int heartbeatIntervalMs = 5000;

  /// 文件块大小 256KB
  static const int chunkSize = 256 * 1024;

  /// 消息分隔符
  static const String messageDelimiter = '\n';

  /// 发现魔数
  static const String discoveryMagic = 'PHOTOMATE_DISCOVER_v1';
}

/// 传输模式
enum TransferMode {
  wifi('wifi', '无线传输'),
  usb('usb', '有线传输'),
  auto('auto', '自动切换');

  const TransferMode(this.value, this.label);
  final String value;
  final String label;

  static TransferMode fromString(String s) {
    return TransferMode.values.firstWhere(
      (e) => e.value == s,
      orElse: () => TransferMode.auto,
    );
  }
}

/// 设备平台
enum DevicePlatform {
  android('android'),
  ios('ios'),
  windows('windows'),
  macos('macos'),
  linux('linux');

  const DevicePlatform(this.value);
  final String value;

  static DevicePlatform fromString(String s) {
    return DevicePlatform.values.firstWhere(
      (e) => e.value == s,
      orElse: () => DevicePlatform.android,
    );
  }
}

/// 消息类型
class MessageType {
  MessageType._();

  static const String handshake = 'handshake';
  static const String deviceList = 'device_list';
  static const String fileList = 'file_list';
  static const String fileStart = 'file_start';
  static const String fileChunk = 'file_chunk';
  static const String fileComplete = 'file_complete';
  static const String resumeRequest = 'resume_request';
  static const String transferProgress = 'transfer_progress';
  static const String ping = 'ping';
  static const String pong = 'pong';
  static const String archiveNotify = 'archive_notify';
  static const String error = 'error';
  static const String transferComplete = 'transfer_complete';
  static const String transferCancel = 'transfer_cancel';
  static const String fileListAck = 'file_list_ack';
}
