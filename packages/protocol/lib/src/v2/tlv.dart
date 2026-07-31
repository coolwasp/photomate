import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'constants.dart';

class V2Frame {
  V2Frame({required this.type, required this.payload});

  final int type;
  final Uint8List payload;
}

class V2Codec {
  static const int headerSize = 6;
  static const int uuidSize = 16;
  static const int hashSize = 32;

  static Uint8List encodeFrame(int type, List<int> payload) {
    final out = BytesBuilder();
    final len = ByteData(4)..setUint32(0, payload.length, Endian.big);
    final typ = ByteData(2)..setUint16(0, type, Endian.big);
    out.add(len.buffer.asUint8List());
    out.add(typ.buffer.asUint8List());
    out.add(payload);
    return out.toBytes();
  }

  static (V2Frame?, Uint8List) decodeNext(Uint8List buffer) {
    if (buffer.length < headerSize) return (null, buffer);
    final view = ByteData.sublistView(buffer);
    final length = view.getUint32(0, Endian.big);
    final type = view.getUint16(4, Endian.big);
    if (buffer.length < headerSize + length) return (null, buffer);
    final payload = buffer.sublist(headerSize, headerSize + length);
    final rest = buffer.sublist(headerSize + length);
    return (V2Frame(type: type, payload: payload), rest);
  }

  static Uint8List encodeJson(Map<String, dynamic> json) {
    return utf8.encode(jsonEncode(json));
  }

  static Map<String, dynamic> decodeJson(Uint8List data) {
    return jsonDecode(utf8.decode(data)) as Map<String, dynamic>;
  }

  static Uint8List idToBytes(String id) {
    final digest = sha256.convert(utf8.encode(id)).bytes;
    return Uint8List.fromList(digest.sublist(0, uuidSize));
  }

  static Uint8List buildDataChunk({
    required String batchId,
    required String fileId,
    required int chunkIndex,
    required Uint8List hash,
    required Uint8List data,
  }) {
    final out = BytesBuilder();
    out.add(idToBytes(batchId));
    out.add(idToBytes(fileId));
    final idx = ByteData(4)..setUint32(0, chunkIndex, Endian.big);
    out.add(idx.buffer.asUint8List());
    out.add(hash);
    out.add(data);
    return out.toBytes();
  }

  static int chunkSizeFor(String mime, int fileSize) {
    if (mime.startsWith('video/') || fileSize > 10 * 1024 * 1024) {
      return PhotoMateV2Constants.videoChunkSize;
    }
    return PhotoMateV2Constants.imageChunkSize;
  }

  static int chunkCount(int fileSize, int chunkSize) {
    if (fileSize <= 0) return 0;
    final n = fileSize ~/ chunkSize;
    return fileSize % chunkSize == 0 ? n : n + 1;
  }
}
