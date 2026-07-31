import 'package:intl/intl.dart';
import 'package:photo_manager/photo_manager.dart';

import '../i18n/l10n.dart';
import '../../domain/entities/media_album.dart';
import '../../domain/entities/media_entity.dart';

/// 媒体按拍摄日期分组与排序（今天 → 昨天 → 更早，新 → 旧）
class MediaDateUtils {
  MediaDateUtils._();

  static FilterOptionGroup dateDescFilter({
    bool includePhotos = true,
    bool includeVideos = true,
  }) {
    return FilterOptionGroup(
      orders: const [
        OrderOption(type: OrderOptionType.createDate, asc: false),
      ],
    );
  }

  static int compareByDateDesc(MediaItem a, MediaItem b) {
    final cmp = b.sortTime.compareTo(a.sortTime);
    if (cmp != 0) return cmp;
    return b.id.compareTo(a.id);
  }

  static List<MediaItem> sortByDateDesc(List<MediaItem> items) {
    final sorted = List<MediaItem>.from(items);
    sorted.sort(compareByDateDesc);
    return sorted;
  }

  static List<MediaDateGroup> groupByDate(List<MediaItem> items) {
    if (items.isEmpty) return [];

    final sorted = sortByDateDesc(items);
    final groups = <MediaDateGroup>[];
    final today = _dateOnly(DateTime.now());
    final yesterday = today.subtract(const Duration(days: 1));

    List<MediaItem>? bucket;
    DateTime? bucketDate;
    String? bucketLabel;

    void flush() {
      if (bucket == null || bucketDate == null || bucketLabel == null) return;
      groups.add(MediaDateGroup(
        label: bucketLabel!,
        date: bucketDate!,
        items: sortByDateDesc(bucket!),
      ));
      bucket = null;
      bucketDate = null;
      bucketLabel = null;
    }

    for (final item in sorted) {
      final date = _dateOnly(item.sortTime);
      final label = _labelForDate(date, today, yesterday);
      if (bucketDate == null || bucketDate != date) {
        flush();
        bucketDate = date;
        bucketLabel = label;
        bucket = [item];
      } else {
        bucket!.add(item);
      }
    }
    flush();
    return groups;
  }

  static String _labelForDate(
    DateTime date,
    DateTime today,
    DateTime yesterday,
  ) {
    if (date == today) return L10n.t('date.today');
    if (date == yesterday) return L10n.t('date.yesterday');
    return DateFormat(L10n.dateFormatPattern(), L10n.intlDateLocale())
        .format(date);
  }

  static DateTime _dateOnly(DateTime dt) => DateTime(dt.year, dt.month, dt.day);

  static bool isSameDay(DateTime a, DateTime b) => _dateOnly(a) == _dateOnly(b);

  /// 拍摄/创建时间优先（系统相册 EXIF/MediaStore），其次修改时间
  static DateTime resolveAssetDate(AssetEntity asset) {
    final created = asset.createDateTime;
    if (_isValidDate(created)) return created;

    final modified = asset.modifiedDateTime;
    if (_isValidDate(modified)) return modified;

    return created;
  }

  static bool _isValidDate(DateTime dt) =>
      dt.year > 1971 &&
      dt.isBefore(DateTime.now().add(const Duration(days: 1)));
}

extension MediaItemSortTime on MediaItem {
  DateTime get sortTime => createdAt ?? modifiedAt ?? DateTime(1970);
}
