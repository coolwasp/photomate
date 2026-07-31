import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:photomate_protocol/photomate_protocol.dart';

/// 文件可读流 → 编码为协议块流，供 [Socket.addStream] pipe 到发送端。
Stream<Uint8List> createFileChunkSendStream({
  required String fileId,
  required File file,
  required int startOffset,
  required int fileSize,
  required int chunkSize,
  required bool Function() isPaused,
  FutureOr<void> Function(int offset, int chunkLen, int sentTotal, bool isLast)? onChunk,
}) async* {
  if (startOffset >= fileSize) return;

  final raf = await file.open(mode: FileMode.read);
  try {
    if (startOffset > 0) {
      await raf.setPosition(startOffset);
    }

    var offset = startOffset;
    while (offset < fileSize) {
      while (isPaused()) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }

      final remaining = fileSize - offset;
      final readSize =
          remaining < chunkSize ? remaining : chunkSize;
      final chunk = await raf.read(readSize);
      if (chunk.isEmpty) {
        throw StateError('读取文件数据为空: ${file.path}');
      }

      final isLast = offset + chunk.length >= fileSize;
      await onChunk?.call(offset, chunk.length, offset + chunk.length, isLast);

      yield MessageCodec.encodeFileChunk(
        FileChunkHeader(
          fileId: fileId,
          offset: offset,
          length: chunk.length,
          isLast: isLast,
        ),
        chunk,
      );

      offset += chunk.length;
    }
  } finally {
    await raf.close();
  }
}
