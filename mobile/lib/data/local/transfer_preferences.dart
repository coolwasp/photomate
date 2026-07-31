import 'package:shared_preferences/shared_preferences.dart';

/// 传输相关本地偏好（与桌面端策略配合）
class TransferPreferences {
  TransferPreferences._();

  static const _forceRetransferKey = 'photomate_force_retransfer';

  /// 强制再次传输并覆盖（默认 false）。开启后无视电脑端秒传设置。
  static Future<bool> isForceRetransfer() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_forceRetransferKey) ?? false;
  }

  static Future<void> setForceRetransfer(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_forceRetransferKey, value);
  }
}
