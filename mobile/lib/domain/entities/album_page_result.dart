import '../../domain/entities/media_entity.dart';

/// 相册分页加载结果
class AlbumPageResult {
  AlbumPageResult({
    required this.items,
    required this.totalCount,
    required this.hasMore,
    this.nextStartIndex = 0,
  });

  final List<MediaItem> items;
  final int totalCount;
  final bool hasMore;
  /// 下次从相册中的第几条资源开始扫描（用于照片/视频筛选分页）
  final int nextStartIndex;
}
