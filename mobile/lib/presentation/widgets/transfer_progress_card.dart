import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/i18n/l10n.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/transfer_logger.dart';
import '../../domain/entities/media_entity.dart';
import '../providers/transfer_provider.dart';
import '../screens/transfer_log_screen.dart';
import 'smooth_progress_bar.dart';

class TransferProgressCard extends StatelessWidget {
  const TransferProgressCard({super.key});

  @override
  Widget build(BuildContext context) {
    final transfer = context.watch<TransferProvider>();
    final task = transfer.currentTask;

    if (task == null || task.status == TransferStatus.idle) {
      return const SizedBox.shrink();
    }

    if (task.status == TransferStatus.completed) {
      if (task.currentFileName.isNotEmpty) {
        return _DoneCard(message: task.currentFileName);
      }
      return const SizedBox.shrink();
    }

    if (task.status == TransferStatus.preparing && task.isIncrementalScan) {
      return _ScanCard(task: task);
    }

    if (task.status == TransferStatus.preparing) {
      return _PreparingCard(task: task);
    }

    if (task.status == TransferStatus.failed) {
      return _FailedCard(task: task, transfer: transfer);
    }

    return _TransferCard(task: task, transfer: transfer);
  }
}

class _DoneCard extends StatelessWidget {
  const _DoneCard({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Row(
          children: [
            const Icon(Icons.check_circle,
                color: AppTheme.successGreen, size: 32),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                message,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.successGreen,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ScanCard extends StatelessWidget {
  const _ScanCard({required this.task});

  final TransferTask task;

  @override
  Widget build(BuildContext context) {
    final progress = task.scanTotal > 0
        ? (task.scanChecked / task.scanTotal).clamp(0.0, 1.0)
        : null;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.search, color: AppTheme.primaryWarm),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    L10n.t('transfer.scanning'),
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.w600),
                  ),
                ),
                if (task.scanPendingCount > 0)
                  Text(
                    L10n.t('transfer.pending_count', {
                      'Count': task.scanPendingCount,
                    }),
                    style: const TextStyle(
                      color: AppTheme.primaryWarm,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            if (progress != null)
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 8,
                  backgroundColor: AppTheme.dividerWarm,
                ),
              ),
            const SizedBox(height: 8),
            Text(
              task.scanPhaseLabel.isNotEmpty
                  ? task.scanPhaseLabel
                  : L10n.t('transfer.comparing'),
              style:
                  const TextStyle(color: AppTheme.textSecondary, fontSize: 12),
            ),
            if (task.currentFileName.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                L10n.t('transfer.current', {'Name': task.currentFileName}),
                style: const TextStyle(
                    color: AppTheme.textSecondary, fontSize: 12),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ],
            if (task.scanTotal > 0) ...[
              const SizedBox(height: 4),
              Text(
                L10n.t('transfer.scan_progress', {
                  'Checked': task.scanChecked,
                  'Total': task.scanTotal,
                }),
                style: const TextStyle(
                    color: AppTheme.textSecondary, fontSize: 12),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _PreparingCard extends StatelessWidget {
  const _PreparingCard({required this.task});

  final TransferTask task;

  @override
  Widget build(BuildContext context) {
    final progress = task.prepTotal > 0
        ? (task.prepChecked / task.prepTotal).clamp(0.0, 1.0)
        : null;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.hourglass_top, color: AppTheme.primaryWarm),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    L10n.t('transfer.preparing'),
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.w600),
                  ),
                ),
                if (task.prepTotal > 0)
                  Text(
                    '${task.prepChecked} / ${task.prepTotal}',
                    style: const TextStyle(
                      color: AppTheme.primaryWarm,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            if (progress != null)
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 8,
                ),
              )
            else
              const ClipRRect(
                borderRadius: BorderRadius.all(Radius.circular(8)),
                child: LinearProgressIndicator(minHeight: 8),
              ),
            const SizedBox(height: 8),
            Text(
              task.currentFileName.isNotEmpty
                  ? task.currentFileName
                  : L10n.t('transfer.verifying'),
              style:
                  const TextStyle(color: AppTheme.textSecondary, fontSize: 12),
            ),
            if (task.prepTotal > 0) ...[
              const SizedBox(height: 4),
              Text(
                L10n.t('transfer.prepared', {
                  'Checked': task.prepChecked,
                  'Total': task.prepTotal,
                }),
                style: const TextStyle(
                    color: AppTheme.textSecondary, fontSize: 12),
              ),
            ] else if (task.filesTotal > 0) ...[
              const SizedBox(height: 4),
              Text(
                L10n.t('transfer.files_total', {'Total': task.filesTotal}),
                style: const TextStyle(
                    color: AppTheme.textSecondary, fontSize: 12),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _FailedCard extends StatelessWidget {
  const _FailedCard({required this.task, required this.transfer});

  final TransferTask task;
  final TransferProvider transfer;

  @override
  Widget build(BuildContext context) {
    final message = task.errorMessage ?? task.currentFileName;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.error_outline, color: Colors.red, size: 28),
                const SizedBox(width: 8),
                Text(
                  L10n.t('transfer.failed'),
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: Colors.red,
                  ),
                ),
              ],
            ),
            if (message.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                message,
                style: const TextStyle(
                  color: AppTheme.textSecondary,
                  fontSize: 13,
                ),
              ),
            ],
            if (TransferLogger.instance.logPath != null) ...[
              const SizedBox(height: 12),
              const _TransferLogActions(compact: true),
            ],
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (transfer.hasPendingResume)
                  TextButton(
                    onPressed: () => transfer.resumePendingTransfer(),
                    child: Text(L10n.t('transfer.retry')),
                  ),
                TextButton(
                  onPressed: () => transfer.dismissPendingResume(),
                  child: Text(
                    L10n.t('home.discard'),
                    style: const TextStyle(color: Colors.red),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _TransferCard extends StatefulWidget {
  const _TransferCard({required this.task, required this.transfer});

  final TransferTask task;
  final TransferProvider transfer;

  @override
  State<_TransferCard> createState() => _TransferCardState();
}

class _TransferCardState extends State<_TransferCard> {
  double _displayProgress = 0;

  @override
  void initState() {
    super.initState();
    _displayProgress = widget.task.progress;
  }

  @override
  void didUpdateWidget(covariant _TransferCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.task.progress > _displayProgress) {
      _displayProgress = widget.task.progress;
    }
    if (widget.task.progress >= 1.0) {
      _displayProgress = 1.0;
    }
  }

  @override
  Widget build(BuildContext context) {
    final task = widget.task;
    final transfer = widget.transfer;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.cloud_upload, color: AppTheme.primaryWarm),
                const SizedBox(width: 8),
                Text(
                  task.status == TransferStatus.paused
                      ? L10n.t('transfer.paused')
                      : task.status == TransferStatus.reconnecting
                          ? L10n.t('transfer.reconnecting')
                          : L10n.t('transfer.backing_up'),
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Spacer(),
                Text(
                  '${(task.progress * 100).toStringAsFixed(0)}%',
                  style: const TextStyle(
                    color: AppTheme.primaryWarm,
                    fontWeight: FontWeight.bold,
                    fontSize: 18,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            SmoothProgressBar(
              value: task.progress,
              onDisplayValueChanged: (value) {
                if ((_displayProgress - value).abs() < 0.001) return;
                setState(() => _displayProgress = value);
              },
            ),
            const SizedBox(height: 10),
            if (task.filesTotal > 0)
              Text(
                L10n.t('transfer.files_progress', {
                  'Done': task.filesCompleted,
                  'Total': task.filesTotal,
                }),
                style: const TextStyle(
                  color: AppTheme.textSecondary,
                  fontSize: 12,
                ),
              ),
            if (task.currentFileName.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                L10n.t('transfer.uploading', {'Name': task.currentFileName}),
                style: const TextStyle(
                  color: AppTheme.textSecondary,
                  fontSize: 12,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ],
            if (task.archiveRootPath != null &&
                task.archiveRootPath!.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                L10n.t('transfer.archive_dir', {'Path': task.archiveRootPath!}),
                style: const TextStyle(
                  color: AppTheme.textSecondary,
                  fontSize: 12,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ],
            if (task.lastSavedPath != null &&
                task.lastSavedPath!.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                L10n.t('transfer.last_saved', {'Path': task.lastSavedPath!}),
                style: const TextStyle(
                  color: AppTheme.successGreen,
                  fontSize: 12,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ],
            const SizedBox(height: 4),
            Text(
              '${transfer.formatSize(task.transferredBytes)} / ${transfer.formatSize(task.totalBytes)}',
              style: const TextStyle(
                color: AppTheme.textSecondary,
                fontSize: 12,
              ),
            ),
            if (task.backedUpFiles.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                L10n.t('transfer.recent_backed'),
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.textPrimary,
                ),
              ),
              const SizedBox(height: 6),
              ...task.backedUpFiles.reversed.take(5).map(
                    (entry) => Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            entry.isVideo ? Icons.videocam : Icons.image,
                            size: 14,
                            color: AppTheme.textSecondary,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  entry.name,
                                  style: const TextStyle(fontSize: 11),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                Text(
                                  entry.savedPath,
                                  style: TextStyle(
                                    fontSize: 10,
                                    color: AppTheme.textSecondary
                                        .withOpacity(0.85),
                                  ),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
            ],
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (task.status == TransferStatus.transferring)
                  TextButton(
                    onPressed: () => transfer.pauseTransfer(),
                    child: Text(L10n.t('transfer.pause')),
                  ),
                if (task.status == TransferStatus.paused)
                  TextButton(
                    onPressed: () => transfer.resumeTransfer(),
                    child: Text(L10n.t('transfer.resume')),
                  ),
                TextButton(
                  onPressed: () => _confirmCancelTransfer(context, transfer),
                  child: Text(
                    L10n.t('transfer.cancel'),
                    style: const TextStyle(color: Colors.red),
                  ),
                ),
              ],
            ),
            const Align(
              alignment: Alignment.centerLeft,
              child: _TransferLogActions(),
            ),
          ],
        ),
      ),
    );
  }
}

class _TransferLogActions extends StatelessWidget {
  const _TransferLogActions({this.compact = false});

  final bool compact;

  Future<void> _copyLog(BuildContext context) async {
    final ok = await copyTransferLogToClipboard();
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok ? L10n.t('transfer.copied') : L10n.t('transfer.no_log'),
        ),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (compact) {
      return Wrap(
        spacing: 4,
        children: [
          TextButton.icon(
            onPressed: () => TransferLogScreen.open(context),
            icon: const Icon(Icons.article_outlined, size: 16),
            label: Text(L10n.t('transfer.view_log')),
          ),
          TextButton.icon(
            onPressed: () => _copyLog(context),
            icon: const Icon(Icons.copy, size: 16),
            label: Text(L10n.t('transfer.copy')),
          ),
        ],
      );
    }

    return Wrap(
      spacing: 4,
      children: [
        TextButton.icon(
          onPressed: () => TransferLogScreen.open(context),
          icon: const Icon(Icons.article_outlined, size: 18),
          label: Text(L10n.t('transfer.view_log')),
        ),
        TextButton.icon(
          onPressed: () => _copyLog(context),
          icon: const Icon(Icons.copy, size: 18),
          label: Text(L10n.t('transfer.copy_log')),
        ),
      ],
    );
  }
}

Future<void> _confirmCancelTransfer(
  BuildContext context,
  TransferProvider transfer,
) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(L10n.t('transfer.cancel_title')),
      content: Text(L10n.t('transfer.cancel_body')),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: Text(L10n.t('transfer.continue')),
        ),
        TextButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(
            L10n.t('transfer.cancel_confirm'),
            style: const TextStyle(color: Colors.red),
          ),
        ),
      ],
    ),
  );
  if (confirmed == true && context.mounted) {
    await transfer.cancelTransfer();
  }
}
