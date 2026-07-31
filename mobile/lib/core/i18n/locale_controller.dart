import 'package:flutter/material.dart';
import 'package:flutter/widgets.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'l10n.dart';

const _prefsKey = 'photomate_locale';

/// 界面语言控制器（与桌面端对齐：默认跟随系统；可固定 en / zh-Hans / zh-Hant / es / ja）
class LocaleController extends ChangeNotifier {
  LocaleController();

  bool _ready = false;
  bool _followSystem = true;
  String _tag = 'en';
  VoidCallback? _onLocaleChanged;

  bool get ready => _ready;
  bool get followSystem => _followSystem;
  String get tag => _tag;

  /// 写入偏好：system 或具体语言 tag
  String get preferenceTag =>
      _followSystem ? AppLanguage.systemTag : _tag;

  Locale get locale {
    switch (_tag) {
      case 'zh-Hans':
        return const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans');
      case 'zh-Hant':
        return const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant');
      case 'ja':
        return const Locale('ja');
      case 'es':
        return const Locale('es');
      default:
        return const Locale('en');
    }
  }

  List<Locale> get supportedLocales => const [
        Locale('en'),
        Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans'),
        Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
        Locale('es'),
        Locale('ja'),
      ];

  String labelFor(String tag) {
    if (tag == AppLanguage.systemTag) {
      return L10n.t('lang.system');
    }
    switch (tag) {
      case 'en':
        return L10n.t('lang.en');
      case 'zh-Hans':
        return L10n.t('lang.zh_Hans');
      case 'zh-Hant':
        return L10n.t('lang.zh_Hant');
      case 'es':
        return L10n.t('lang.es');
      case 'ja':
        return L10n.t('lang.ja');
      default:
        return tag;
    }
  }

  bool isSelected(String tag) {
    if (tag == AppLanguage.systemTag) return _followSystem;
    return !_followSystem && _tag == tag;
  }

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_prefsKey);
    if (saved == null ||
        saved.isEmpty ||
        saved == AppLanguage.systemTag) {
      _followSystem = true;
      await _apply(_systemTag(), persist: false);
    } else {
      _followSystem = false;
      await _apply(L10n.matchSystemLocale(saved), persist: false);
    }
    _bindSystemLocaleListener();
    _ready = true;
    notifyListeners();
  }

  Future<void> setLocale(String tag) async {
    if (tag.isEmpty || tag == AppLanguage.systemTag) {
      if (_followSystem && _ready) {
        // 仍跟随系统，但刷新一次系统语言
        await _apply(_systemTag(), persist: true);
        notifyListeners();
        return;
      }
      _followSystem = true;
      await _apply(_systemTag(), persist: true);
      notifyListeners();
      return;
    }
    final resolved = L10n.matchSystemLocale(tag);
    if (!_followSystem && resolved == _tag && _ready) return;
    _followSystem = false;
    await _apply(resolved, persist: true);
    notifyListeners();
  }

  void _bindSystemLocaleListener() {
    _onLocaleChanged ??= () {
      if (!_followSystem || !_ready) return;
      final next = _systemTag();
      if (next == _tag) return;
      _apply(next, persist: false).then((_) {
        if (_followSystem) notifyListeners();
      });
    };
    WidgetsBinding.instance.platformDispatcher.onLocaleChanged =
        _onLocaleChanged;
  }

  String _systemTag() {
    final platform = WidgetsBinding.instance.platformDispatcher.locale;
    return L10n.matchSystemLocale(
      '${platform.languageCode}-${platform.scriptCode ?? ''}-${platform.countryCode ?? ''}',
    );
  }

  Future<void> _apply(String tag, {required bool persist}) async {
    await L10n.load(tag);
    await initializeDateFormatting(L10n.intlDateLocale());
    _tag = L10n.tag;
    if (persist) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsKey, preferenceTag);
    }
  }

  @override
  void dispose() {
    if (_onLocaleChanged != null) {
      // 避免泄漏：仅当仍是我们的回调时清空
      final d = WidgetsBinding.instance.platformDispatcher;
      if (d.onLocaleChanged == _onLocaleChanged) {
        d.onLocaleChanged = null;
      }
    }
    super.dispose();
  }
}
