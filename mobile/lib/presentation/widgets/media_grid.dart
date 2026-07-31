import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:provider/provider.dart';

import '../../core/i18n/l10n.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/entities/media_album.dart';
import '../../domain/entities/media_entity.dart';
import '../providers/transfer_provider.dart';

class MediaGrid extends StatelessWidget {
  const MediaGrid({
    super.key,
    required this.items,
    this.compact = false,
    this.dateGroups,
    this.onSelectDateGroup,
    this.isDateGroupSelected,
    this.scrollController,
    this.onLoadMore,
    this.hasMore = false,
    this.isLoadingMore = false,
  });

  final List<MediaItem> items;
  final bool compact;
  final List<MediaDateGroup>? dateGroups;
  final void Function(MediaDateGroup group)? onSelectDateGroup;
  final bool Function(MediaDateGroup group)? isDateGroupSelected;
  final ScrollController? scrollController;
  final VoidCallback? onLoadMore;
  final bool hasMore;
  final bool isLoadingMore;

  @override
  Widget build(BuildContext context) {
    if (compact) {
      return ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: items.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (context, index) => _MediaThumbnail(
          item: items[index],
          size: 100,
          selectable: false,
        ),
      );
    }

    if (dateGroups != null && dateGroups!.isNotEmpty) {
      return NotificationListener<ScrollNotification>(
        onNotification: (notification) {
          if (onLoadMore == null || !hasMore || isLoadingMore) return false;
          if (notification.metrics.pixels >=
              notification.metrics.maxScrollExtent - 240) {
            onLoadMore!();
          }
          return false;
        },
        child: CustomScrollView(
          controller: scrollController,
          slivers: [
            for (final group in dateGroups!) ...[
              SliverToBoxAdapter(
                child: _DateHeader(
                  label: group.label,
                  count: group.items.length,
                  selected: isDateGroupSelected?.call(group) ?? false,
                  onToggle: onSelectDateGroup == null
                      ? null
                      : () => onSelectDateGroup!(group),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                sliver: SliverGrid(
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    crossAxisSpacing: 4,
                    mainAxisSpacing: 4,
                  ),
                  delegate: SliverChildBuilderDelegate(
                    (context, index) => _MediaThumbnail(
                      item: group.items[index],
                      size: double.infinity,
                      selectable: true,
                    ),
                    childCount: group.items.length,
                  ),
                ),
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 8)),
            ],
            if (hasMore || isLoadingMore)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Center(
                    child: isLoadingMore
                        ? const SizedBox(
                            width: 24,
                            height: 24,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Text(
                            L10n.t('gallery.load_more_hint'),
                            style: TextStyle(
                              fontSize: 12,
                              color: AppTheme.textSecondary.withOpacity(0.8),
                            ),
                          ),
                  ),
                ),
              ),
          ],
        ),
      );
    }

    return GridView.builder(
      controller: scrollController,
      padding: const EdgeInsets.all(12),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        crossAxisSpacing: 4,
        mainAxisSpacing: 4,
      ),
      itemCount: items.length,
      itemBuilder: (context, index) {
        return _MediaThumbnail(
          item: items[index],
          size: double.infinity,
          selectable: true,
        );
      },
    );
  }
}

class _DateHeader extends StatelessWidget {
  const _DateHeader({
    required this.label,
    required this.count,
    required this.selected,
    this.onToggle,
  });

  final String label;
  final int count;
  final bool selected;
  final VoidCallback? onToggle;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '$label · $count',
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: AppTheme.textPrimary,
              ),
            ),
          ),
          if (onToggle != null)
            TextButton(
              onPressed: onToggle,
              child: Text(
                selected
                    ? L10n.t('media.deselect_day')
                    : L10n.t('media.select_day'),
              ),
            ),
        ],
      ),
    );
  }
}

class _MediaThumbnail extends StatelessWidget {
  const _MediaThumbnail({
    required this.item,
    required this.size,
    required this.selectable,
  });

  final MediaItem item;
  final double size;
  final bool selectable;

  @override
  Widget build(BuildContext context) {
    final transfer = context.watch<TransferProvider>();
    final showSelected = selectable &&
        (item.isSelected ||
            (transfer.selectAll && transfer.selectedAlbum != null));

    return GestureDetector(
      onTap: selectable
          ? () => context.read<TransferProvider>().toggleSelection(item)
          : null,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(compact ? 8 : 4),
            child: _AssetThumb(item: item),
          ),
          if (item.isVideo)
            Positioned(
              bottom: 4,
              right: 4,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.black54,
                  borderRadius: BorderRadius.circular(4),
                ),
                child:
                    const Icon(Icons.play_arrow, color: Colors.white, size: 16),
              ),
            ),
          if (showSelected)
            Container(
              decoration: BoxDecoration(
                color: AppTheme.primaryWarm.withOpacity(0.3),
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: AppTheme.primaryWarm, width: 3),
              ),
              child: const Align(
                alignment: Alignment.topRight,
                child: Padding(
                  padding: EdgeInsets.all(4),
                  child: Icon(
                    Icons.check_circle,
                    color: AppTheme.primaryWarm,
                    size: 24,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  bool get compact => size == 100;
}

class _AssetThumb extends StatefulWidget {
  const _AssetThumb({required this.item});

  final MediaItem item;

  @override
  State<_AssetThumb> createState() => _AssetThumbState();
}

class _AssetThumbState extends State<_AssetThumb> {
  Uint8List? _bytes;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _loadThumb();
  }

  @override
  void didUpdateWidget(covariant _AssetThumb oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.id != widget.item.id) {
      _bytes = null;
      _failed = false;
      _loadThumb();
    }
  }

  Future<void> _loadThumb() async {
    final asset = await AssetEntity.fromId(widget.item.id);
    if (!mounted || asset == null) {
      setState(() => _failed = true);
      return;
    }

    final data = await asset.thumbnailDataWithSize(
      const ThumbnailSize(300, 300),
    );
    if (!mounted) return;
    setState(() {
      _bytes = data;
      _failed = data == null;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_bytes != null) {
      return Image.memory(_bytes!, fit: BoxFit.cover);
    }

    return Container(
      color: AppTheme.dividerWarm,
      child: Icon(
        _failed
            ? (widget.item.isVideo ? Icons.videocam : Icons.image)
            : Icons.hourglass_empty,
        color: AppTheme.textSecondary,
      ),
    );
  }
}
