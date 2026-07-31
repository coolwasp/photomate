import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:photomate_protocol/photomate_protocol.dart';
import 'package:test/test.dart';

void main() {
  test('small file uses full sha256', () async {
    final dir = await Directory.systemTemp.createTemp('photomate_hash_');
    final file = File('${dir.path}/small.bin');
    await file.writeAsBytes(List<int>.generate(1024, (i) => i % 256));

    final expected = sha256.convert(await file.readAsBytes()).toString();
    expect(await FileHash.sha256Hex(file.path), expected);

    await dir.delete(recursive: true);
  });

  test('large file uses sampled sha256', () async {
    final dir = await Directory.systemTemp.createTemp('photomate_hash_');
    final file = File('${dir.path}/large.bin');
    const size = FileHash.largeFileThreshold + 1024;
    final data = Uint8List(size);
    for (var i = 0; i < size; i++) {
      data[i] = (i * 7 + 42) & 0xff;
    }
    await file.writeAsBytes(data);

    final hash = await FileHash.sha256Hex(file.path);
    expect(hash, hasLength(64));
    expect(hash, isNot(equals(sha256.convert(data).toString())));
    expect(await FileHash.sha256Hex(file.path), hash);

    await dir.delete(recursive: true);
  });

  test('cross-platform golden hash matches Go', () async {
    final dir = await Directory.systemTemp.createTemp('photomate_hash_');
    final file = File('${dir.path}/cross.bin');
    const size = FileHash.largeFileThreshold + 1024;
    final data = Uint8List(size);
    for (var i = 0; i < size; i++) {
      data[i] = (i * 7 + 42) & 0xff;
    }
    await file.writeAsBytes(data);

    const golden =
        '76173053327e9d15e647c22346e3405d00be95138dc1f3ec6ea7fab55501a2aa';
    expect(await FileHash.sha256Hex(file.path), golden);

    await dir.delete(recursive: true);
  });

  test('sampleOffsets returns five positions', () {
    const size = 100 * 1024 * 1024;
    final offsets = FileHash.sampleOffsets(size);
    expect(offsets, [
      0,
      size - FileHash.sampleSize,
      size ~/ 4,
      size ~/ 2,
      size * 3 ~/ 4,
    ]);
  });
}
