import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// 后台传输任务持久化
class TransferStateStore {
  TransferStateStore._();
  static const _pendingKey = 'photomate_pending_transfer';
  static const _syncedHashesKey = 'photomate_synced_hashes';
  static const _syncedAssetIdsKey = 'photomate_synced_asset_ids';
  static const _indexEpochKey = 'photomate_desktop_index_epoch';

  static Future<void> savePendingTransfer({
    required String batchId,
    required List<String> fileIds,
    required String deviceIp,
    required int devicePort,
    required String transferMode,
    String? deviceId,
    String? deviceName,
    String? devicePlatform,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _pendingKey,
      jsonEncode({
        'batchId': batchId,
        'fileIds': fileIds,
        'deviceIp': deviceIp,
        'devicePort': devicePort,
        'transferMode': transferMode,
        if (deviceId != null) 'deviceId': deviceId,
        if (deviceName != null) 'deviceName': deviceName,
        if (devicePlatform != null) 'devicePlatform': devicePlatform,
        'savedAt': DateTime.now().millisecondsSinceEpoch,
      }),
    );
  }

  static Future<int> pendingFileCount() async {
    final pending = await loadPendingTransfer();
    if (pending == null) return 0;
    final ids = pending['fileIds'];
    if (ids is List) return ids.length;
    return 0;
  }

  static Future<Map<String, dynamic>?> loadPendingTransfer() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_pendingKey);
    if (raw == null) return null;
    try {
      return jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  static Future<void> clearPendingTransfer() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_pendingKey);
  }

  static Future<Set<String>> loadSyncedHashes() async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(_syncedHashesKey) ?? [];
    return list.toSet();
  }

  static Future<void> addSyncedHash(String hash) async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(_syncedHashesKey) ?? [];
    if (!list.contains(hash)) {
      list.add(hash);
      await prefs.setStringList(_syncedHashesKey, list);
    }
  }

  static Future<void> addSyncedHashes(List<String> hashes) async {
    final prefs = await SharedPreferences.getInstance();
    final set = (prefs.getStringList(_syncedHashesKey) ?? []).toSet();
    set.addAll(hashes);
    await prefs.setStringList(_syncedHashesKey, set.toList());
  }

  static Future<void> removeSyncedHashes(Iterable<String> hashes) async {
    final prefs = await SharedPreferences.getInstance();
    final set = (prefs.getStringList(_syncedHashesKey) ?? []).toSet();
    set.removeAll(hashes);
    await prefs.setStringList(_syncedHashesKey, set.toList());
  }

  static Future<void> clearSyncedHashes() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_syncedHashesKey);
  }

  /// 已成功备份的相册 assetId（增量扫描用，避免读盘也能识别已传）
  static Future<Set<String>> loadSyncedAssetIds() async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(_syncedAssetIdsKey) ?? [];
    return list.toSet();
  }

  static Future<void> addSyncedAssetId(String assetId) async {
    if (assetId.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(_syncedAssetIdsKey) ?? [];
    if (!list.contains(assetId)) {
      list.add(assetId);
      await prefs.setStringList(_syncedAssetIdsKey, list);
    }
  }

  static Future<void> addSyncedAssetIds(Iterable<String> assetIds) async {
    final prefs = await SharedPreferences.getInstance();
    final set = (prefs.getStringList(_syncedAssetIdsKey) ?? []).toSet();
    var changed = false;
    for (final id in assetIds) {
      if (id.isEmpty) continue;
      if (set.add(id)) changed = true;
    }
    if (changed) {
      await prefs.setStringList(_syncedAssetIdsKey, set.toList());
    }
  }

  static Future<void> clearSyncedAssetIds() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_syncedAssetIdsKey);
  }

  static Future<int> loadIndexEpoch() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_indexEpochKey) ?? 0;
  }

  /// 电脑端索引世代变化时清空本地「已同步」缓存，避免磁盘已删仍跳过备份
  static Future<bool> applyDesktopIndexEpoch(int epoch) async {
    if (epoch <= 0) return false;
    final prefs = await SharedPreferences.getInstance();
    final prev = prefs.getInt(_indexEpochKey) ?? 0;
    if (prev == epoch) return false;
    await prefs.setInt(_indexEpochKey, epoch);
    await clearSyncedHashes();
    await clearSyncedAssetIds();
    return true;
  }
}
