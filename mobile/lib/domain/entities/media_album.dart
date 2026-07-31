import '../../core/i18n/l10n.dart';
import 'media_entity.dart';

/// 相册类别（由系统名称启发式推断，各机型名称不同）
enum AlbumCategory {
  allPhotos,
  system,
  app,
  other;

  static const displayOrder = [
    AlbumCategory.allPhotos,
    AlbumCategory.system,
    AlbumCategory.app,
    AlbumCategory.other,
  ];
}

extension AlbumCategoryL10n on AlbumCategory {
  String get title => switch (this) {
        AlbumCategory.allPhotos => L10n.t('album.cat_all'),
        AlbumCategory.system => L10n.t('album.cat_system'),
        AlbumCategory.app => L10n.t('album.cat_app'),
        AlbumCategory.other => L10n.t('album.cat_other'),
      };

  String get subtitle => switch (this) {
        AlbumCategory.allPhotos => L10n.t('album.cat_all_sub'),
        AlbumCategory.system => L10n.t('album.cat_system_sub'),
        AlbumCategory.app => L10n.t('album.cat_app_sub'),
        AlbumCategory.other => L10n.t('album.cat_other_sub'),
      };
}

/// 系统相册 / 媒体文件夹（名称与 ID 均来自 MediaStore / PhotoKit，非固定路径）
class MediaAlbum {
  MediaAlbum({
    required this.id,
    required this.systemName,
    required this.assetCount,
    this.isAll = false,
    this.lastModified,
    this.category = AlbumCategory.other,
  });

  final String id;

  /// 系统返回的原始相册名（各机型、各语言可能不同）
  final String systemName;
  final int assetCount;
  final bool isAll;
  final DateTime? lastModified;
  final AlbumCategory category;

  /// 展示名：使用系统原名（LocalSend / 系统相册选择器同款策略）
  String get displayName {
    if (isAll && systemName.trim().isEmpty) return L10n.t('album.all_photos');
    return systemName;
  }

  String? get subtitle {
    if (isAll) return L10n.t('album.all_include');
    return switch (category) {
      AlbumCategory.app => L10n.t('album.media_from_app'),
      AlbumCategory.system => L10n.t('album.system_album'),
      _ => null,
    };
  }

  String get iconHint {
    if (isAll) return 'recent';
    final lower = systemName.toLowerCase();
    if (_matches(lower, ['wechat', 'weixin', '微信'])) return 'wechat';
    if (_matches(lower, ['qq', 'tim'])) return 'qq';
    if (_matches(lower, ['camera', '相机', 'dcim', 'cam'])) return 'camera';
    if (_matches(lower, ['screenshot', '截图', 'screen'])) return 'screenshot';
    if (_matches(lower, ['download', '下载'])) return 'download';
    if (_matches(lower, ['video', 'movies', '录屏'])) return 'video';
    if (category == AlbumCategory.app) return 'app';
    return 'folder';
  }

  static bool _matches(String lower, List<String> keys) {
    for (final key in keys) {
      if (lower.contains(key.toLowerCase())) return true;
    }
    return false;
  }
}

class MediaAlbumGroup {
  MediaAlbumGroup({
    required this.category,
    required this.albums,
  });

  final AlbumCategory category;
  final List<MediaAlbum> albums;
}

/// 按日期分组的媒体列表
class MediaDateGroup {
  MediaDateGroup({
    required this.label,
    required this.date,
    required this.items,
  });

  final String label;
  final DateTime date;
  final List<MediaItem> items;
}
