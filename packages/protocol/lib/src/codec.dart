import 'dart:convert';
import 'dart:typed_data';

import 'constants.dart';
import 'messages.dart';

/// JSON 消息编解码
class MessageCodec {
  /// 编码 JSON 消息为字节 (带换行分隔符)
  static Uint8List encodeJson(Map<String, dynamic> json) {
    return Uint8List.fromList(
      utf8.encode('${jsonEncode(json)}${PhotoMateConstants.messageDelimiter}'),
    );
  }

  /// 编码 PhotoMateMessage
  static Uint8List encodeMessage(PhotoMateMessage message) {
    return encodeJson(message.toJson());
  }

  /// 从缓冲区解析 JSON 消息
  static (Map<String, dynamic>?, String) decodeNext(String buffer) {
    final idx = buffer.indexOf(PhotoMateConstants.messageDelimiter);
    if (idx == -1) return (null, buffer);

    final line = buffer.substring(0, idx);
    final remaining = buffer.substring(idx + 1);
    if (line.isEmpty) return (null, remaining);

    try {
      return (jsonDecode(line) as Map<String, dynamic>, remaining);
    } catch (_) {
      return (null, remaining);
    }
  }

  /// 解析消息类型
  static PhotoMateMessage? parseMessage(Map<String, dynamic> json) {
    final type = json['type'] as String?;
    if (type == null) return null;

    switch (type) {
      case MessageType.handshake:
        return HandshakeMessage.fromJson(json);
      case MessageType.fileList:
        return FileListMessage.fromJson(json);
      case MessageType.fileStart:
        return FileStartMessage.fromJson(json);
      case MessageType.transferProgress:
        return TransferProgressMessage.fromJson(json);
      case MessageType.resumeRequest:
        return ResumeRequestMessage.fromJson(json);
      case MessageType.fileListAck:
        return FileListAckMessage.fromJson(json);
      case MessageType.fileComplete:
        return FileCompleteMessage.fromJson(json);
      case MessageType.archiveNotify:
        return ArchiveNotifyMessage.fromJson(json);
      case MessageType.transferComplete:
        return TransferCompleteMessage.fromJson(json);
      case MessageType.transferCancel:
        return TransferCancelMessage.fromJson(json);
      default:
        return null;
    }
  }

  /// 编码文件块: [4字节头长度][JSON头][二进制数据]
  static Uint8List encodeFileChunk(FileChunkHeader header, Uint8List data) {
    final headerBytes = utf8.encode(jsonEncode(header.toJson()));
    final headerLen = headerBytes.length;
    final result = Uint8List(4 + headerLen + data.length);
    final view = ByteData.view(result.buffer);

    view.setUint32(0, headerLen, Endian.big);
    result.setRange(4, 4 + headerLen, headerBytes);
    result.setRange(4 + headerLen, 4 + headerLen + data.length, data);
    return result;
  }

  /// 解码文件块头
  static (FileChunkHeader?, int) decodeFileChunkHeader(
    Uint8List buffer,
    int offset,
  ) {
    if (buffer.length - offset < 4) return (null, 0);

    final view = ByteData.view(buffer.buffer, buffer.offsetInBytes + offset);
    final headerLen = view.getUint32(0, Endian.big);

    if (buffer.length - offset < 4 + headerLen) return (null, 0);

    final headerJson = utf8.decode(buffer.sublist(offset + 4, offset + 4 + headerLen));
    final json = jsonDecode(headerJson) as Map<String, dynamic>;
    return (FileChunkHeader.fromJson(json), 4 + headerLen);
  }
}
