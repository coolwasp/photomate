import '../../domain/entities/media_album.dart';

/// 将系统返回的相册列表整理为分组、排序后的目录（不依赖固定路径）
class AlbumCatalog {
  AlbumCatalog._();

  /// 常见应用相册关键词（仅用于分组/图标，不用于过滤或重命名）
  static const _appKeywords = [
    'wechat',
    'weixin',
    '微信',
    'qq',
    'tim',
    '钉钉',
    'dingtalk',
    'whatsapp',
    'telegram',
    'instagram',
    'facebook',
    'twitter',
    'x ',
    'snapchat',
    'tiktok',
    'douyin',
    '抖音',
    'kuaishou',
    '快手',
    'xiaohongshu',
    '小红书',
    'bilibili',
    '哔哩',
    'weibo',
    '微博',
    'line',
    'kakao',
    'messenger',
    'telegram',
  ];

  static const _systemKeywords = [
    'camera',
    '相机',
    'cam',
    'dcim',
    'screenshot',
    '截图',
    'screen',
    'screenrecorder',
    '录屏',
    'download',
    '下载',
    'pictures',
    '图片',
    'movies',
    '视频',
    'bluetooth',
    '蓝牙',
  ];

  static AlbumCategory classify({
    required String systemName,
    required bool isAll,
  }) {
    if (isAll) return AlbumCategory.allPhotos;

    final lower = systemName.toLowerCase();
    if (_containsAny(lower, systemName, _systemKeywords)) {
      return AlbumCategory.system;
    }
    if (_containsAny(lower, systemName, _appKeywords)) {
      return AlbumCategory.app;
    }
    return AlbumCategory.other;
  }

  static bool _containsAny(String lower, String raw, List<String> keys) {
    for (final key in keys) {
      if (lower.contains(key.toLowerCase()) || raw.contains(key)) {
        return true;
      }
    }
    return false;
  }

  static List<MediaAlbumGroup> groupAlbums(List<MediaAlbum> albums) {
    final buckets = <AlbumCategory, List<MediaAlbum>>{
      for (final c in AlbumCategory.values) c: [],
    };

    for (final album in albums) {
      buckets[album.category]!.add(album);
    }

    for (final list in buckets.values) {
      list.sort(_compareWithinCategory);
    }

    return AlbumCategory.displayOrder
        .where((c) => buckets[c]!.isNotEmpty)
        .map(
          (c) => MediaAlbumGroup(
            category: c,
            albums: buckets[c]!,
          ),
        )
        .toList();
  }

  static int _compareWithinCategory(MediaAlbum a, MediaAlbum b) {
    if (a.isAll != b.isAll) return a.isAll ? -1 : 1;
    final countCmp = b.assetCount.compareTo(a.assetCount);
    if (countCmp != 0) return countCmp;
    final aMod = a.lastModified?.millisecondsSinceEpoch ?? 0;
    final bMod = b.lastModified?.millisecondsSinceEpoch ?? 0;
    if (aMod != bMod) return bMod.compareTo(aMod);
    return a.systemName.compareTo(b.systemName);
  }

  static List<MediaAlbum> sortFlat(List<MediaAlbum> albums) {
    final sorted = List<MediaAlbum>.from(albums);
    sorted.sort((a, b) {
      final cat = AlbumCategory.displayOrder
          .indexOf(a.category)
          .compareTo(AlbumCategory.displayOrder.indexOf(b.category));
      if (cat != 0) return cat;
      return _compareWithinCategory(a, b);
    });
    return sorted;
  }

  /// 增量备份默认相册：优先「相机 / Camera / DCIM」，不选「全部照片」。
  static MediaAlbum? defaultIncrementalAlbum(List<MediaAlbum> albums) {
    if (albums.isEmpty) return null;

    MediaAlbum? pickCamera(Iterable<MediaAlbum> list) {
      for (final album in list) {
        if (album.isAll) continue;
        if (album.iconHint == 'camera') return album;
      }
      return null;
    }

    final camera = pickCamera(albums);
    if (camera != null) return camera;

    for (final album in albums) {
      if (album.isAll) continue;
      if (album.category == AlbumCategory.system) return album;
    }

    for (final album in albums) {
      if (!album.isAll) return album;
    }

    return albums.first;
  }

  static List<MediaAlbum> albumsForIncrementalPick(List<MediaAlbum> albums) {
    return albums.where((album) => !album.isAll).toList();
  }
}
