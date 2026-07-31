import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

enum TransferLogLevel { info, warn, error }

class TransferLogEntry {
  TransferLogEntry({
    required this.time,
    required this.level,
    required this.tag,
    required this.message,
    this.data,
  });

  final String time;
  final TransferLogLevel level;
  final String tag;
  final String message;
  final Map<String, dynamic>? data;
}

/// 移动端传输日志（写入应用文档目录 photomate_transfer.log）
class TransferLogger {
  TransferLogger._();
  static final TransferLogger instance = TransferLogger._();

  /// 传输模块构建标识（重装 APK 后可在日志 INIT 行核对）
  static const transferBuild = '20250615-v2o';

  static const _maxMemoryEntries = 300;
  static const _fileName = 'photomate_transfer.log';

  final List<TransferLogEntry> _memory = [];
  File? _logFile;
  bool _initialized = false;

  Future<void> init() async {
    if (_initialized) return;
    try {
      final dir = await getApplicationDocumentsDirectory();
      _logFile = File('${dir.path}/$_fileName');
      if (!await _logFile!.exists()) {
        await _logFile!.create(recursive: true);
      }
      _initialized = true;
      info('INIT', '传输日志已就绪', {
        'path': _logFile!.path,
        'build': transferBuild,
      });
    } catch (e) {
      // ignore: avoid_print
      print('[TransferLogger] init failed: $e');
    }
  }

  String? get logPath => _logFile?.path;

  List<TransferLogEntry> recentEntries([int limit = 100]) {
    if (_memory.length <= limit) return List.unmodifiable(_memory);
    return List.unmodifiable(_memory.sublist(_memory.length - limit));
  }

  void info(String tag, String message, [Map<String, dynamic>? data]) {
    _write(TransferLogLevel.info, tag, message, data);
  }

  void warn(String tag, String message, [Map<String, dynamic>? data]) {
    _write(TransferLogLevel.warn, tag, message, data);
  }

  void error(String tag, String message, [Map<String, dynamic>? data]) {
    _write(TransferLogLevel.error, tag, message, data);
  }

  void _write(
    TransferLogLevel level,
    String tag,
    String message, [
    Map<String, dynamic>? data,
  ]) {
    final entry = TransferLogEntry(
      time: DateTime.now().toIso8601String(),
      level: level,
      tag: tag,
      message: message,
      data: data,
    );

    _memory.add(entry);
    if (_memory.length > _maxMemoryEntries) {
      _memory.removeRange(0, _memory.length - _maxMemoryEntries);
    }

    final levelLabel = switch (level) {
      TransferLogLevel.info => 'INFO',
      TransferLogLevel.warn => 'WARN',
      TransferLogLevel.error => 'ERROR',
    };
    final dataStr = data != null && data.isNotEmpty ? ' | ${jsonEncode(data)}' : '';
    final line = '[${entry.time}] [$levelLabel] [$tag] $message$dataStr\n';

    // ignore: avoid_print
    print('[Transfer/$tag] $message${data != null ? ' $data' : ''}');

    final file = _logFile;
    if (file != null) {
      try {
        file.writeAsStringSync(line, mode: FileMode.append, flush: true);
      } catch (_) {
        // 静默
      }
    }
  }

  Future<String> readTail({int maxLines = 200}) async {
    final file = _logFile;
    if (file != null && await file.exists()) {
      try {
        final lines = await file.readAsLines();
        final trimmed =
            lines.where((l) => l.trim().isNotEmpty).toList(growable: false);
        if (trimmed.isNotEmpty) {
          final start =
              trimmed.length > maxLines ? trimmed.length - maxLines : 0;
          return trimmed.sublist(start).join('\n');
        }
      } catch (_) {
        // fallback to memory
      }
    }
    return formatRecentEntries(maxLines);
  }

  String formatRecentEntries([int limit = 200]) {
    final entries = recentEntries(limit);
    if (entries.isEmpty) return '';
    return entries.map(_formatEntry).join('\n');
  }

  String _formatEntry(TransferLogEntry entry) {
    final levelLabel = switch (entry.level) {
      TransferLogLevel.info => 'INFO',
      TransferLogLevel.warn => 'WARN',
      TransferLogLevel.error => 'ERROR',
    };
    final dataStr = entry.data != null && entry.data!.isNotEmpty
        ? ' | ${jsonEncode(entry.data)}'
        : '';
    return '[${entry.time}] [$levelLabel] [${entry.tag}] ${entry.message}$dataStr';
  }

  Future<void> clearLogFile() async {
    _memory.clear();
    final file = _logFile;
    if (file == null) return;
    try {
      if (await file.exists()) {
        await file.writeAsString('');
      }
      info('INIT', '传输日志已清空');
    } catch (_) {
      // 静默
    }
  }
}
