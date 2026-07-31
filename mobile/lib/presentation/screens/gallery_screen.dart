import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/i18n/l10n.dart';
import '../../core/theme/app_theme.dart';
import '../providers/app_state_provider.dart';
import '../providers/transfer_provider.dart';
import '../widgets/album_picker_sheet.dart';
import '../widgets/media_grid.dart';

class GalleryScreen extends StatefulWidget {
  const GalleryScreen({super.key});

  @override
  State<GalleryScreen> createState() => _GalleryScreenState();
}

class _GalleryScreenState extends State<GalleryScreen> {
  final _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<TransferProvider>().initializeGallery();
    });
  }

  Future<void> _openAlbumPicker(TransferProvider transfer) async {
    if (transfer.albums.isEmpty) return;
    final picked = await showAlbumPickerSheet(
      context: context,
      albums: transfer.albums,
      selected: transfer.selectedAlbum,
    );
    if (picked != null && mounted) {
      await transfer.selectAlbum(picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(L10n.t('gallery.title')),
        actions: [
          Consumer<TransferProvider>(
            builder: (context, transfer, _) {
              return TextButton(
                onPressed: transfer.selectedAlbum != null
                    ? () => transfer.toggleSelectAll()
                    : null,
                child: Text(
                  transfer.selectAll
                      ? L10n.t('gallery.deselect_all')
                      : L10n.t('gallery.select_all'),
                ),
              );
            },
          ),
        ],
      ),
      body: Consumer<TransferProvider>(
        builder: (context, transfer, _) {
          if (transfer.isLoading && transfer.albums.isEmpty) {
            return const Center(child: CircularProgressIndicator());
          }

          if (transfer.albums.isEmpty) {
            return Center(
              child: Text(
                L10n.t('gallery.no_albums'),
                style: const TextStyle(color: AppTheme.textSecondary),
              ),
            );
          }

          return Column(
            children: [
              AlbumSelectorBar(
                album: transfer.selectedAlbum,
                albumCount: transfer.albums.length,
                onTap: () => _openAlbumPicker(transfer),
              ),
              _FilterBar(transfer: transfer),
              _ScanProgress(transfer: transfer),
              Expanded(
                child: transfer.loadedCount == 0 && transfer.isLoadingPage
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const CircularProgressIndicator(),
                            const SizedBox(height: 12),
                            Text(
                              L10n.t('gallery.loading_latest'),
                              style: const TextStyle(
                                  color: AppTheme.textSecondary),
                            ),
                          ],
                        ),
                      )
                    : MediaGrid(
                        items: transfer.allMedia,
                        dateGroups: transfer.dateGroups,
                        onSelectDateGroup: transfer.selectDateGroup,
                        isDateGroupSelected: transfer.isDateGroupSelected,
                        scrollController: _scrollController,
                        onLoadMore: () => transfer.loadNextPage(),
                        hasMore: transfer.hasMore,
                        isLoadingMore: transfer.isLoadingPage,
                      ),
              ),
              _buildBottomBar(context, transfer),
            ],
          );
        },
      ),
    );
  }

  Widget _buildBottomBar(BuildContext context, TransferProvider transfer) {
    final appState = context.read<AppStateProvider>();

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppTheme.cardWhite,
        boxShadow: [
          BoxShadow(
            color: AppTheme.primaryWarm.withOpacity(0.1),
            blurRadius: 10,
            offset: const Offset(0, -2),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              transfer.selectAll
                  ? L10n.t('gallery.selected_all', {
                      'Count': transfer.selectedCount,
                      'Size': transfer.formatSize(transfer.totalSize),
                    })
                  : L10n.t('gallery.selected', {
                      'Count': transfer.selectedCount,
                      'Size': transfer.formatSize(transfer.totalSize),
                    }),
              style: const TextStyle(
                color: AppTheme.textSecondary,
                fontSize: 14,
              ),
            ),
            const SizedBox(height: 12),
            ElevatedButton(
              onPressed: (transfer.selectAll || transfer.selectedCount > 0) &&
                      appState.isConnected &&
                      !transfer.isTransferBusy
                  ? () async {
                      final started = await transfer.startTransfer();
                      if (!context.mounted || !started) return;
                      Navigator.popUntil(context, (route) => route.isFirst);
                    }
                  : null,
              child: Text(L10n.t('gallery.start_transfer')),
            ),
          ],
        ),
      ),
    );
  }
}

class _FilterBar extends StatelessWidget {
  const _FilterBar({required this.transfer});

  final TransferProvider transfer;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: SegmentedButton<MediaFilter>(
        segments: [
          ButtonSegment(
              value: MediaFilter.all,
              label: Text(L10n.t('gallery.filter_all'))),
          ButtonSegment(
              value: MediaFilter.photos,
              label: Text(L10n.t('gallery.filter_photo'))),
          ButtonSegment(
              value: MediaFilter.videos,
              label: Text(L10n.t('gallery.filter_video'))),
        ],
        selected: {transfer.mediaFilter},
        onSelectionChanged: (values) {
          transfer.setMediaFilter(values.first);
        },
      ),
    );
  }
}

class _ScanProgress extends StatelessWidget {
  const _ScanProgress({required this.transfer});

  final TransferProvider transfer;

  @override
  Widget build(BuildContext context) {
    if (transfer.isLoadingPage && transfer.loadedCount == 0) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
        child: Text(
          L10n.t('gallery.loading_album', {
            'Name': transfer.selectedAlbum?.displayName ??
                L10n.t('album.pick_title'),
          }),
          style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
        ),
      );
    }

    if (!transfer.hasMore && transfer.loadedCount >= transfer.totalInAlbum) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(
            L10n.t('gallery.loaded_complete', {
              'Name': transfer.selectedAlbum?.displayName ?? '',
              'Count': transfer.loadedCount,
            }),
            style: const TextStyle(
              fontSize: 12,
              color: AppTheme.textSecondary,
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            L10n.t('gallery.loaded_hint', {'Count': transfer.loadedCount}),
            style: const TextStyle(
              fontSize: 12,
              color: AppTheme.textSecondary,
            ),
          ),
          if (transfer.isLoadingPage) ...[
            const SizedBox(height: 6),
            const LinearProgressIndicator(
              backgroundColor: AppTheme.dividerWarm,
              color: AppTheme.primaryWarm,
              minHeight: 3,
            ),
          ],
        ],
      ),
    );
  }
}
