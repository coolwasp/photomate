import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/i18n/l10n.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/entities/media_entity.dart';
import '../providers/app_state_provider.dart';
import '../providers/transfer_provider.dart';
import '../widgets/connection_status_card.dart';
import '../widgets/media_grid.dart';
import '../widgets/transfer_progress_card.dart';
import 'gallery_screen.dart';
import 'settings_screen.dart';
import 'transfer_log_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _bootstrap());
  }

  Future<void> _bootstrap() async {
    final appState = context.read<AppStateProvider>();
    final transfer = context.read<TransferProvider>();
    transfer.bindConnectionResume(appState);

    await appState.initialize();
    if (!mounted) return;
    await transfer.loadPreview();
    if (!mounted) return;
    await transfer.checkResumePending();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.photo_camera_front, color: AppTheme.primaryWarm),
            const SizedBox(width: 8),
            Text(L10n.t('app.name')),
          ],
        ),
        actions: [
          IconButton(
            tooltip: L10n.t('btn.transfer_log'),
            icon: const Icon(Icons.article_outlined),
            onPressed: () => TransferLogScreen.open(context),
          ),
          IconButton(
            tooltip: L10n.t('settings.title'),
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => SettingsScreen.open(context),
          ),
        ],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                L10n.t('app.subtitle_line1'),
                style: const TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.bold,
                  color: AppTheme.textPrimary,
                  height: 1.3,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                L10n.t('app.tagline'),
                style: const TextStyle(
                  color: AppTheme.textSecondary,
                  fontSize: 14,
                ),
              ),
              const SizedBox(height: 24),
              const ConnectionStatusCard(),
              const SizedBox(height: 16),
              const _PendingResumeBanner(),
              const TransferProgressCard(),
              const SizedBox(height: 24),
              _buildQuickActions(context),
              const SizedBox(height: 24),
              _buildRecentPreview(context),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildQuickActions(BuildContext context) {
    final appState = context.watch<AppStateProvider>();
    final transfer = context.watch<TransferProvider>();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ElevatedButton.icon(
          onPressed: appState.isConnected && !transfer.isTransferBusy
              ? () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const GalleryScreen()),
                  )
              : null,
          icon: const Icon(Icons.photo_library_outlined, size: 24),
          label: Text(L10n.t('btn.select_media')),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: appState.isConnected &&
                  transfer.selectedCount > 0 &&
                  !transfer.isTransferBusy
              ? () async {
                  await transfer.startTransfer();
                }
              : null,
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(double.infinity, 56),
            side: const BorderSide(color: AppTheme.primaryWarm, width: 2),
            foregroundColor: AppTheme.primaryWarm,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(28),
            ),
          ),
          icon: const Icon(Icons.cloud_upload_outlined),
          label: Text(
            transfer.selectedCount > 0
                ? L10n.t('btn.one_tap_transfer_count', {
                    'Count': transfer.selectedCount,
                  })
                : L10n.t('btn.one_tap_transfer'),
          ),
        ),
        const SizedBox(height: 12),
        _IncrementalBackupSection(
          enabled: appState.isConnected && !transfer.isTransferBusy,
        ),
      ],
    );
  }

  Widget _buildRecentPreview(BuildContext context) {
    final transfer = context.watch<TransferProvider>();

    if (transfer.isLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (transfer.allMedia.isEmpty) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            children: [
              Icon(Icons.photo_outlined,
                  size: 48, color: AppTheme.textSecondary.withOpacity(0.5)),
              const SizedBox(height: 12),
              Text(
                L10n.t('home.empty_album'),
                style: const TextStyle(color: AppTheme.textSecondary),
              ),
            ],
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              transfer.loadedCount > 0
                  ? L10n.t('home.recent_files', {'Count': transfer.loadedCount})
                  : L10n.t('home.loading_album'),
              style: Theme.of(context).textTheme.labelLarge,
            ),
            TextButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const GalleryScreen()),
              ),
              child: Text(L10n.t('home.view_all')),
            ),
          ],
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 100,
          child: MediaGrid(
            items: transfer.allMedia.take(20).toList(),
            compact: true,
          ),
        ),
      ],
    );
  }
}

class _IncrementalBackupSection extends StatelessWidget {
  const _IncrementalBackupSection({required this.enabled});

  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final transfer = context.watch<TransferProvider>();
    final album = transfer.incrementalAlbum;

    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap:
                  enabled ? () => transfer.pickIncrementalAlbum(context) : null,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    const Icon(
                      Icons.photo_camera_outlined,
                      color: AppTheme.primaryWarm,
                      size: 22,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            L10n.t('home.incremental_dir'),
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            album?.displayName ?? L10n.t('home.pick_album'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: AppTheme.textPrimary,
                            ),
                          ),
                          if (album != null)
                            Text(
                              L10n.t('home.album_scan_only', {
                                'Count': album.assetCount,
                              }),
                              style: const TextStyle(
                                fontSize: 12,
                                color: AppTheme.textSecondary,
                              ),
                            ),
                        ],
                      ),
                    ),
                    Icon(
                      Icons.expand_more,
                      color: enabled
                          ? AppTheme.textSecondary
                          : AppTheme.textSecondary.withOpacity(0.4),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
            TextButton.icon(
              onPressed: enabled && album != null
                  ? () => transfer.loadIncrementalAndTransfer()
                  : null,
              icon: const Icon(Icons.auto_awesome),
              label: Text(L10n.t('home.incremental_backup')),
            ),
          ],
        ),
      ),
    );
  }
}

class _PendingResumeBanner extends StatelessWidget {
  const _PendingResumeBanner();

  @override
  Widget build(BuildContext context) {
    final transfer = context.watch<TransferProvider>();
    if (!transfer.hasPendingResume ||
        transfer.isTransferring ||
        transfer.currentTask?.status == TransferStatus.failed) {
      return const SizedBox.shrink();
    }

    return Card(
      color: AppTheme.primaryWarm.withOpacity(0.08),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              L10n.t('home.resume_title', {
                'Count': transfer.pendingResumeCount,
              }),
              style: const TextStyle(
                fontWeight: FontWeight.w600,
                color: AppTheme.textPrimary,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              L10n.t('home.resume_hint'),
              style: const TextStyle(
                fontSize: 13,
                color: AppTheme.textSecondary,
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: transfer.isResuming
                        ? null
                        : () => transfer.resumePendingTransfer(),
                    child: Text(
                      transfer.isResuming
                          ? L10n.t('home.resuming')
                          : L10n.t('home.resume'),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                TextButton(
                  onPressed: transfer.isResuming
                      ? null
                      : () => transfer.dismissPendingResume(),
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
