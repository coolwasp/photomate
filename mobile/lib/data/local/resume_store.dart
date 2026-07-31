import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// 断点续传偏移持久化
class ResumeStore {
  ResumeStore._();
  static const _key = 'photomate_resume_offsets';

  static Future<Map<String, int>> loadAll() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null) return {};
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return map.map((k, v) => MapEntry(k, (v as num).toInt()));
    } catch (_) {
      return {};
    }
  }

  static Future<int> getOffset(String fileId) async {
    final all = await loadAll();
    return all[fileId] ?? 0;
  }

  static Future<void> saveOffset(String fileId, int offset) async {
    final all = await loadAll();
    if (offset <= 0) {
      all.remove(fileId);
    } else {
      all[fileId] = offset;
    }
    await _save(all);
  }

  static Future<void> clearOffset(String fileId) async {
    final all = await loadAll();
    all.remove(fileId);
    await _save(all);
  }

  static Future<void> mergeOffsets(Map<String, int> offsets) async {
    final all = await loadAll();
    all.addAll(offsets);
    await _save(all);
  }

  static Future<void> _save(Map<String, int> data) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode(data));
  }
}
