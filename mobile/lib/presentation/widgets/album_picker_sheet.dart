import 'package:flutter/material.dart';

import '../../core/i18n/l10n.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/album_catalog.dart';
import '../../domain/entities/media_album.dart';

/// 相册选择底部 sheet（参考 LocalSend / 系统相册选择器：动态读取系统相册列表）
Future<MediaAlbum?> showAlbumPickerSheet({
  required BuildContext context,
  required List<MediaAlbum> albums,
  MediaAlbum? selected,
}) {
  final groups = AlbumCatalog.groupAlbums(albums);

  return showModalBottomSheet<MediaAlbum>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppTheme.cardWhite,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (context) {
      return DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.65,
        minChildSize: 0.4,
        maxChildSize: 0.92,
        builder: (context, scrollController) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 8),
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppTheme.dividerWarm,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      L10n.t('album.pick_title'),
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      L10n.t('album.pick_hint'),
                      style: TextStyle(
                        fontSize: 12,
                        color: AppTheme.textSecondary.withOpacity(0.9),
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView.builder(
                  controller: scrollController,
                  padding: const EdgeInsets.only(bottom: 24),
                  itemCount: groups.length,
                  itemBuilder: (context, groupIndex) {
                    final group = groups[groupIndex];
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
                          child: Text(
                            '${group.category.title} · ${group.albums.length}',
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: Text(
                            group.category.subtitle,
                            style: TextStyle(
                              fontSize: 11,
                              color: AppTheme.textSecondary.withOpacity(0.75),
                            ),
                          ),
                        ),
                        ...group.albums.map(
                          (album) => _AlbumTile(
                            album: album,
                            selected: selected?.id == album.id,
                            onTap: () => Navigator.pop(context, album),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ],
          );
        },
      );
    },
  );
}

class _AlbumTile extends StatelessWidget {
  const _AlbumTile({
    required this.album,
    required this.selected,
    required this.onTap,
  });

  final MediaAlbum album;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: CircleAvatar(
        backgroundColor: selected
            ? AppTheme.primaryWarm.withOpacity(0.2)
            : AppTheme.dividerWarm,
        child: Icon(
          _iconFor(album),
          color: selected ? AppTheme.primaryWarm : AppTheme.textSecondary,
          size: 22,
        ),
      ),
      title: Text(
        album.displayName,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
          color: AppTheme.textPrimary,
        ),
      ),
      subtitle: Text(
        [
          if (album.subtitle != null) album.subtitle!,
          L10n.t('album.items', {'Count': album.assetCount}),
        ].join(' · '),
        style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
      ),
      trailing: selected
          ? const Icon(Icons.check_circle, color: AppTheme.primaryWarm)
          : const Icon(Icons.chevron_right, color: AppTheme.textSecondary),
      onTap: onTap,
    );
  }

  IconData _iconFor(MediaAlbum album) {
    switch (album.iconHint) {
      case 'wechat':
        return Icons.chat_bubble_outline;
      case 'qq':
        return Icons.forum_outlined;
      case 'camera':
        return Icons.photo_camera_outlined;
      case 'screenshot':
        return Icons.screenshot_monitor_outlined;
      case 'download':
        return Icons.download_outlined;
      case 'video':
        return Icons.videocam_outlined;
      case 'app':
        return Icons.apps_outlined;
      case 'recent':
        return Icons.photo_library_outlined;
      default:
        return Icons.folder_outlined;
    }
  }
}

/// AppBar 当前相册切换条
class AlbumSelectorBar extends StatelessWidget {
  const AlbumSelectorBar({
    super.key,
    required this.album,
    required this.albumCount,
    required this.onTap,
  });

  final MediaAlbum? album;
  final int albumCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppTheme.cardWhite,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            children: [
              Icon(
                album != null ? _iconFor(album!) : Icons.folder_outlined,
                color: AppTheme.primaryWarm,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      album?.displayName ?? L10n.t('album.pick_title'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                    Text(
                      album != null
                          ? L10n.t('album.items_of_total', {
                              'Count': album!.assetCount,
                              'Total': albumCount,
                            })
                          : L10n.t('album.pick_folder'),
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.expand_more, color: AppTheme.textSecondary),
            ],
          ),
        ),
      ),
    );
  }

  IconData _iconFor(MediaAlbum album) {
    switch (album.iconHint) {
      case 'wechat':
        return Icons.chat_bubble_outline;
      case 'qq':
        return Icons.forum_outlined;
      case 'camera':
        return Icons.photo_camera_outlined;
      case 'screenshot':
        return Icons.screenshot_monitor_outlined;
      case 'recent':
        return Icons.photo_library_outlined;
      default:
        return Icons.folder_outlined;
    }
  }
}
