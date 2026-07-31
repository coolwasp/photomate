import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/i18n/l10n.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/transfer_logger.dart';

/// 传输日志查看 / 复制
class TransferLogScreen extends StatefulWidget {
  const TransferLogScreen({super.key});

  static Future<void> open(BuildContext context) {
    return Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => const TransferLogScreen()),
    );
  }

  @override
  State<TransferLogScreen> createState() => _TransferLogScreenState();
}

class _TransferLogScreenState extends State<TransferLogScreen> {
  static const _maxLines = 500;

  String _content = '';
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadLog();
  }

  Future<void> _loadLog() async {
    setState(() => _loading = true);
    final text = await TransferLogger.instance.readTail(maxLines: _maxLines);
    if (!mounted) return;
    setState(() {
      _content = text;
      _loading = false;
    });
  }

  Future<void> _copyAll() async {
    if (_content.trim().isEmpty) {
      _showSnack(L10n.t('transfer.no_log'));
      return;
    }
    await Clipboard.setData(ClipboardData(text: _content));
    _showSnack(L10n.t('log.copied_lines', {
      'Count': _content.split('\n').length,
    }));
  }

  Future<void> _clearLog() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(L10n.t('log.clear_title')),
        content: Text(L10n.t('log.clear_body')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(L10n.t('log.cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              L10n.t('log.clear'),
              style: const TextStyle(color: Colors.red),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await TransferLogger.instance.clearLogFile();
    await _loadLog();
    if (!mounted) return;
    _showSnack(L10n.t('log.cleared'));
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final logPath = TransferLogger.instance.logPath;

    return Scaffold(
      appBar: AppBar(
        title: Text(L10n.t('log.title')),
        actions: [
          IconButton(
            tooltip: L10n.t('log.refresh'),
            onPressed: _loading ? null : _loadLog,
            icon: const Icon(Icons.refresh),
          ),
          IconButton(
            tooltip: L10n.t('log.copy_all'),
            onPressed: _loading ? null : _copyAll,
            icon: const Icon(Icons.copy_all_outlined),
          ),
          IconButton(
            tooltip: L10n.t('log.clear'),
            onPressed: _loading ? null : _clearLog,
            icon: const Icon(Icons.delete_outline),
          ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (logPath != null)
            Material(
              color: AppTheme.dividerWarm.withOpacity(0.35),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                child: Text(
                  logPath,
                  style: const TextStyle(
                    fontSize: 11,
                    color: AppTheme.textSecondary,
                  ),
                ),
              ),
            ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _content.trim().isEmpty
                    ? Center(
                        child: Text(
                          L10n.t('log.empty'),
                          style: const TextStyle(color: AppTheme.textSecondary),
                        ),
                      )
                    : Scrollbar(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.all(12),
                          child: SelectableText(
                            _content,
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 11,
                              height: 1.45,
                              color: AppTheme.textPrimary,
                            ),
                          ),
                        ),
                      ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _loading ? null : _copyAll,
                      icon: const Icon(Icons.copy, size: 18),
                      label: Text(L10n.t('log.copy_all')),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: _loading ? null : _loadLog,
                      icon: const Icon(Icons.refresh, size: 18),
                      label: Text(L10n.t('log.refresh')),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 快捷复制传输日志到剪贴板
Future<bool> copyTransferLogToClipboard({int maxLines = 500}) async {
  final text = await TransferLogger.instance.readTail(maxLines: maxLines);
  if (text.trim().isEmpty) return false;
  await Clipboard.setData(ClipboardData(text: text));
  return true;
}
