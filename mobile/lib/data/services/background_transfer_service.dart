import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:workmanager/workmanager.dart';

import '../../core/i18n/l10n.dart';
import 'transfer_service.dart';

const _backgroundTaskName = 'photomateBackgroundTransfer';

@pragma('vm:entry-point')
void backgroundTransferCallback() {
  Workmanager().executeTask((taskName, inputData) async {
    // 后台续传任务入口
    return true;
  });
}

/// 后台静默传输服务
class BackgroundTransferService {
  BackgroundTransferService({required TransferService transferService})
      : _transferService = transferService;

  final TransferService _transferService;
  final _notifications = FlutterLocalNotificationsPlugin();

  Future<void> init() async {
    const androidSettings =
        AndroidInitializationSettings('@mipmap/ic_launcher');
    const iosSettings = DarwinInitializationSettings();
    const settings = InitializationSettings(
      android: androidSettings,
      iOS: iosSettings,
    );
    await _notifications.initialize(settings);

    await Workmanager().initialize(backgroundTransferCallback);
  }

  Future<bool> registerBackgroundTask() async {
    await Workmanager().registerPeriodicTask(
      _backgroundTaskName,
      _backgroundTaskName,
      frequency: const Duration(minutes: 15),
      constraints: Constraints(
        networkType: NetworkType.connected,
      ),
    );
    return true;
  }

  Future<void> showTransferNotification({
    required String title,
    required String body,
    int progress = 0,
  }) async {
    final androidDetails = AndroidNotificationDetails(
      'photomate_transfer',
      L10n.t('notif.channel_name'),
      channelDescription: L10n.t('notif.channel_desc'),
      importance: Importance.low,
      priority: Priority.low,
      showProgress: true,
      maxProgress: 100,
    );

    final details = NotificationDetails(android: androidDetails);

    await _notifications.show(
      1,
      title,
      body,
      details,
      payload: progress.toString(),
    );
  }
}
