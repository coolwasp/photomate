import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:photomate_protocol/photomate_protocol.dart';

import '../../core/i18n/l10n.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/entities/media_entity.dart';
import '../providers/app_state_provider.dart';

class ConnectionStatusCard extends StatelessWidget {
  const ConnectionStatusCard({super.key});

  @override
  Widget build(BuildContext context) {
    final appState = context.watch<AppStateProvider>();
    final status = appState.connectionStatus;
    final hasDevice = appState.connectedDevice != null;
    final displayStatus = hasDevice && status == ConnectionStatus.discovering
        ? (appState.connectedDevice!.transferMode == TransferMode.usb
            ? ConnectionStatus.usbConnected
            : ConnectionStatus.connected)
        : status;

    IconData icon;
    Color iconColor;

    switch (displayStatus) {
      case ConnectionStatus.connected:
        icon = Icons.wifi;
        iconColor = AppTheme.successGreen;
      case ConnectionStatus.usbConnected:
        icon = Icons.usb;
        iconColor = AppTheme.successGreen;
      case ConnectionStatus.discovering:
        icon = Icons.search;
        iconColor = AppTheme.primaryWarm;
      case ConnectionStatus.transferring:
        icon = Icons.sync;
        iconColor = AppTheme.primaryWarm;
      case ConnectionStatus.disconnected:
        icon = Icons.wifi_off;
        iconColor = AppTheme.textSecondary;
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Row(
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: iconColor.withOpacity(0.15),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Icon(icon, color: iconColor, size: 28),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    displayStatus.label,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    displayStatus.hint,
                    style: const TextStyle(
                      color: AppTheme.textSecondary,
                      fontSize: 13,
                    ),
                  ),
                  if (appState.connectedDevice != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      L10n.t('device.pc_label', {
                        'Name': appState.connectedDevice!.deviceName,
                      }),
                      style: TextStyle(
                        color: AppTheme.successGreen.withOpacity(0.8),
                        fontSize: 12,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (displayStatus == ConnectionStatus.discovering && !hasDevice)
              const SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
          ],
        ),
      ),
    );
  }
}
