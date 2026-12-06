import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/models.dart';

/// Per-work records keep simultaneous saves for different works independent.
class LocalBookshelf {
  static Future<void> _tail = Future.value();
  // Retain the on-device key format used through 3.0.4; no account scopes.
  static String _prefix(bool recent) =>
      'preview_${recent ? "recent" : "bookmark"}_';

  static String _key(String prefix, String source, String id) =>
      '${prefix}_${sha256.convert(utf8.encode('$source\u0000$id'))}';

  static Future<List<Bookmark>> list({bool recent = false}) async {
    await _tail;
    final prefs = await SharedPreferences.getInstance();
    final prefix = _prefix(recent);
    final rows = <Bookmark>[];
    for (final key in prefs.getKeys().where((key) => key.startsWith(prefix))) {
      try {
        rows.add(
          Bookmark.fromJson(
            Map<String, dynamic>.from(jsonDecode(prefs.getString(key)!) as Map),
          ),
        );
      } catch (_) {
        /* Ignore one damaged index record, retain all others. */
      }
    }
    rows.sort(
      (a, b) => (b.lastReadAt ?? DateTime(1970)).compareTo(
        a.lastReadAt ?? DateTime(1970),
      ),
    );
    return rows;
  }

  static Future<void> save(
    Map<String, dynamic> row, {
    bool recent = false,
    bool touch = true,
  }) {
    final operation = _tail.then((_) async {
      final prefs = await SharedPreferences.getInstance();
      final key = _key(
        _prefix(recent).replaceFirst(RegExp(r'_$'), ''),
        row['source'] as String,
        row['work_id'] as String,
      );
      var previous = <String, dynamic>{};
      try {
        previous = Map<String, dynamic>.from(
          jsonDecode(prefs.getString(key) ?? '{}') as Map,
        );
      } catch (_) {}
      final merged = {
        ...previous,
        for (final entry in row.entries)
          if (entry.value != null && entry.value != '') entry.key: entry.value,
        if (touch) 'last_read_at': DateTime.now().toIso8601String(),
      };
      if (!await prefs.setString(key, jsonEncode(merged))) {
        throw StateError('本地书架保存失败');
      }
    });
    _tail = operation.catchError((Object _) {});
    return operation;
  }

  static Future<void> remove(String source, String id) {
    final operation = _tail.then((_) async {
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.remove(
        _key(_prefix(false).replaceFirst(RegExp(r'_$'), ''), source, id),
      )) {
        throw StateError('本地书架删除失败');
      }
    });
    _tail = operation.catchError((Object _) {});
    return operation;
  }
}
