import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import 'i18n/l10n.dart';

class DeviceInfoHelper {
  DeviceInfoHelper._();

  static const _deviceIdKey = 'photomate_device_id';

  static Future<String> getDeviceId() async {
    final prefs = await SharedPreferences.getInstance();
    var id = prefs.getString(_deviceIdKey);
    if (id == null) {
      id = const Uuid().v4();
      await prefs.setString(_deviceIdKey, id);
    }
    return id;
  }

  static Future<String> getDeviceName() async {
    final plugin = DeviceInfoPlugin();
    if (Platform.isAndroid) {
      final info = await plugin.androidInfo;
      final model = info.model.trim();
      if (model.isNotEmpty) return model;
    } else if (Platform.isIOS) {
      final info = await plugin.iosInfo;
      final name = info.name.trim();
      if (name.isNotEmpty) return name;
    }
    final fallback = L10n.t('device.phone_default');
    return fallback == 'device.phone_default' ? '我的手机' : fallback;
  }

  static String getPlatform() {
    if (Platform.isAndroid) return 'android';
    if (Platform.isIOS) return 'ios';
    return 'unknown';
  }
}
