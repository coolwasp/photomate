import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// 文件 SHA256：小文件全量，大文件（>48MB）五段采样。
class FileHash {
  FileHash._();

  /// 超过此大小启用采样哈希（48MB）
  static const int largeFileThreshold = 48 * 1024 * 1024;

  /// 每段采样大小（8MB）
  static const int sampleSize = 8 * 1024 * 1024;

  /// 计算文件 SHA256 十六进制字符串（与 desktop-go 一致）
  static Future<String> sha256Hex(String path) async {
    final file = File(path);
    final size = await file.length();
    if (size <= largeFileThreshold) {
      final digest = await sha256.bind(file.openRead()).first;
      return digest.toString();
    }
    return _sampledSha256Hex(file, size);
  }

  static Future<String> _sampledSha256Hex(File file, int size) async {
    final offsets = sampleOffsets(size);
    final partDigests = <List<int>>[];
    final raf = await file.open(mode: FileMode.read);
    try {
      for (final offset in offsets) {
        final start = offset.clamp(0, max(0, size - 1)).toInt();
        if (start >= size) continue;
        final readLen = min(sampleSize, size - start);
        await raf.setPosition(start);
        final chunk = await raf.read(readLen);
        partDigests.add(sha256.convert(chunk).bytes);
      }
    } finally {
      await raf.close();
    }

    final totalLen = partDigests.fold<int>(0, (sum, d) => sum + d.length);
    final combined = Uint8List(totalLen);
    var pos = 0;
    for (final d in partDigests) {
      combined.setRange(pos, pos + d.length, d);
      pos += d.length;
    }
    return sha256.convert(combined).toString();
  }

  /// 大文件五段起始偏移：首 / 尾 / 25% / 50% / 75%
  static List<int> sampleOffsets(int fileSize) {
    return [
      0,
      max(0, fileSize - sampleSize),
      (fileSize * 0.25).floor(),
      (fileSize * 0.50).floor(),
      (fileSize * 0.75).floor(),
    ];
  }
}
