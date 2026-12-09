import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/models.dart';
import 'user_data_events.dart';

/// Per-work records keep simultaneous saves for different works independent.
class FootprintRemoval {
  FootprintRemoval({this.source, this.workId});
  final String? source, workId;
  bool matches(String s, String w) =>
      source == null || (source == s && workId == w);
}

class LocalBookshelf {
  static const _visibilityKey = 'reading_footprint_visibility_v1';
  static final removals = ValueNotifier<FootprintRemoval?>(null);
  static Map<String, int> _marks(SharedPreferences prefs) =>
      Map<String, int>.from(
        jsonDecode(prefs.getString(_visibilityKey) ?? '{}') as Map,
      );
  static String _recentKey(String source, String id) =>
      _key(_prefix(true).replaceFirst(RegExp(r'_$'), ''), source, id);
  static bool _visible(
    SharedPreferences prefs,
    String source,
    String id,
    DateTime? at,
  ) {
    final marks = _marks(prefs);
    final all = marks['*'] ?? 0, one = marks[_recentKey(source, id)] ?? 0;
    final cutoff = all > one ? all : one;
    return cutoff == 0 || (at?.microsecondsSinceEpoch ?? 0) > cutoff;
  }

  static Future<bool> isRecentVisible(
    String source,
    String id,
    DateTime? at,
  ) async {
    await _tail;
    return _visible(await SharedPreferences.getInstance(), source, id, at);
  }

  static Future<void> _writeMarks(
    SharedPreferences prefs,
    Map<String, int> marks,
  ) async {
    if (!await prefs.setString(_visibilityKey, jsonEncode(marks))) {
      throw StateError('足迹删除未能保存，请重试');
    }
    UserDataEvents.changed();
  }

  static Future<void> removeRecent(String source, String id) {
    final operation = _tail.then((_) async {
      final prefs = await SharedPreferences.getInstance();
      final marks = _marks(prefs)
        ..[_recentKey(source, id)] = DateTime.now().microsecondsSinceEpoch;
      await _writeMarks(prefs, marks);
      try {
        if (!await prefs.remove(_recentKey(source, id))) {
          throw StateError('足迹删除未完成，请重试');
        }
      } finally {
        removals.value = FootprintRemoval(source: source, workId: id);
      }
    });
    _tail = operation.catchError((Object _) {});
    return operation;
  }

  static Future<void> clearRecent() {
    final operation = _tail.then((_) async {
      final prefs = await SharedPreferences.getInstance();
      final keys = prefs
          .getKeys()
          .where((k) => k.startsWith(_prefix(true)))
          .toList();
      await _writeMarks(prefs, {'*': DateTime.now().microsecondsSinceEpoch});
      var failed = false;
      try {
        for (final key in keys) {
          try {
            if (!await prefs.remove(key)) failed = true;
          } catch (_) {
            failed = true;
          }
        }
      } finally {
        removals.value = FootprintRemoval();
      }
      if (failed) throw StateError('部分足迹删除未完成，请重试');
    });
    _tail = operation.catchError((Object _) {});
    return operation;
  }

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
    if (recent) {
      rows.removeWhere(
        (b) => !_visible(prefs, b.source, b.workId, b.lastReadAt),
      );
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
      if (recent) {
        final at = touch
            ? DateTime.now()
            : DateTime.tryParse(row['last_read_at']?.toString() ?? '') ??
                  DateTime.now();
        if (!_visible(
          prefs,
          row['source'] as String,
          row['work_id'] as String,
          at,
        )) {
          return;
        }
      }
      final merged = {
        ...previous,
        for (final entry in row.entries)
          if (entry.value != null && entry.value != '') entry.key: entry.value,
        if (touch) 'last_read_at': DateTime.now().toIso8601String(),
      };
      if (!await prefs.setString(key, jsonEncode(merged))) {
        throw StateError('本地书架保存失败');
      }
      UserDataEvents.changed();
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
      UserDataEvents.changed();
    });
    _tail = operation.catchError((Object _) {});
    return operation;
  }
}
