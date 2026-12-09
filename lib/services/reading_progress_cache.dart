import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/foundation.dart';

import '../models/models.dart';
import 'user_data_events.dart';

/// Device-local ordered reading positions, independent of connectivity.
class ReadingProgressCache {
  ReadingProgressCache._();

  static const _prefix = 'reading_progress_v2_';
  static final changes = ValueNotifier<ReadingProgress?>(null);

  static String storageKey(String source, String workId) {
    final digest = sha256.convert(utf8.encode('$source\u0000$workId'));
    return '$_prefix$digest';
  }

  static Future<ReadingProgress?> read(String source, String workId) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(storageKey(source, workId));
    if (raw == null || raw.isEmpty) return null;
    try {
      final progress = ReadingProgress.fromJson(
        Map<String, dynamic>.from(jsonDecode(raw) as Map),
      );
      if (progress.source != source ||
          progress.workId != workId ||
          progress.chapterId.isEmpty ||
          progress.pageIndex < 0) {
        throw const FormatException('阅读位置无效');
      }
      return progress;
    } catch (_) {
      await prefs.remove(storageKey(source, workId));
      return null;
    }
  }

  static Future<void> write(ReadingProgress progress) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      storageKey(progress.source, progress.workId),
      jsonEncode({
        'source': progress.source,
        'work_id': progress.workId,
        'chapter_id': progress.chapterId,
        'page_index': progress.pageIndex,
        'updated_at': (progress.updatedAt ?? DateTime.now()).toIso8601String(),
      }),
    );
    changes.value = progress;
    UserDataEvents.changed();
  }

  static ReadingProgress? newest(
    ReadingProgress? first,
    ReadingProgress? second,
  ) {
    if (first == null) return second;
    if (second == null) return first;
    final firstAt = first.updatedAt;
    final secondAt = second.updatedAt;
    if (firstAt == null) return second;
    if (secondAt == null) return first;
    return firstAt.isAfter(secondAt) ? first : second;
  }
}
