import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 与桌面端对齐的可选语言（tag / 展示名由语言包提供）
class AppLanguage {
  const AppLanguage(this.tag);

  final String tag;

  /// 跟随系统（与桌面端 i18n.TagSystem 对齐）
  static const systemTag = 'system';

  static const supported = [
    AppLanguage(systemTag),
    AppLanguage('en'),
    AppLanguage('zh-Hans'),
    AppLanguage('zh-Hant'),
    AppLanguage('es'),
    AppLanguage('ja'),
  ];
}

/// 全局文案（go-i18n 风格 JSON：`"key": { "other": "..." }`，占位符 `{{.Name}}`）
class L10n {
  L10n._();

  static String _tag = 'zh-Hans';
  static Map<String, String> _msgs = {};

  static String get tag => _tag;

  static Future<void> load(String tag) async {
    final resolved = _normalizeTag(tag);
    final raw = await rootBundle.loadString('assets/i18n/$resolved.json');
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    final map = <String, String>{};
    for (final e in decoded.entries) {
      final v = e.value;
      if (v is Map && v['other'] is String) {
        map[e.key] = v['other'] as String;
      } else if (v is String) {
        map[e.key] = v;
      }
    }
    _tag = resolved;
    _msgs = map;
  }

  static String t(String key, [Map<String, Object?>? args]) {
    var s = _msgs[key];
    if (s == null) {
      if (kDebugMode) {
        debugPrint('L10n missing: $key');
      }
      s = key;
    }
    if (args != null) {
      for (final e in args.entries) {
        s = s!.replaceAll('{{.${e.key}}}', '${e.value}');
      }
    }
    return s!;
  }

  static String _normalizeTag(String tag) {
    final t = tag.trim();
    if (t.isEmpty || t.toLowerCase() == AppLanguage.systemTag) {
      return matchSystemLocale(t);
    }
    for (final l in AppLanguage.supported) {
      if (l.tag == AppLanguage.systemTag) continue;
      if (l.tag.toLowerCase() == t.toLowerCase()) return l.tag;
    }
    return matchSystemLocale(t);
  }

  /// 与桌面端 i18n.matchLocale 规则对齐
  static String matchSystemLocale(String loc) {
    final lower = loc.replaceAll('_', '-').toLowerCase();
    if (lower.startsWith('zh')) {
      if (lower.contains('hant') ||
          lower.contains('tw') ||
          lower.contains('hk') ||
          lower.contains('mo')) {
        return 'zh-Hant';
      }
      return 'zh-Hans';
    }
    if (lower.startsWith('ja')) return 'ja';
    if (lower.startsWith('es')) return 'es';
    if (lower.startsWith('en')) return 'en';
    return 'en';
  }

  static String dateFormatPattern() => t('date.ymd_pattern');

  static String intlDateLocale() {
    switch (_tag) {
      case 'zh-Hans':
        return 'zh_CN';
      case 'zh-Hant':
        return 'zh_TW';
      case 'ja':
        return 'ja';
      case 'es':
        return 'es';
      default:
        return 'en';
    }
  }
}
