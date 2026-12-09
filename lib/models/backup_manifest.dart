import 'dart:convert';

class SyncRecord {
  SyncRecord({
    required this.key,
    required this.value,
    required this.clock,
    this.deleted = false,
  });
  final String key;
  final Object? value;
  final Map<String, int> clock;
  final bool deleted;
  Map<String, dynamic> toJson() => {
    'key': key,
    'value': value,
    'clock': clock,
    'deleted': deleted,
  };
  factory SyncRecord.fromJson(Map<String, dynamic> j) {
    final clocks = Map<String, int>.from(j['clock'] as Map);
    if (clocks.length > 1000 || clocks.values.any((v) => v < 0))
      throw const FormatException('同步版本记录无效');
    return SyncRecord(
      key: j['key'] as String,
      value: j['value'],
      clock: clocks,
      deleted: j['deleted'] == true,
    );
  }
  bool dominates(SyncRecord other) =>
      other.clock.entries.every((e) => (clock[e.key] ?? 0) >= e.value) &&
      (clock.entries.any((e) => e.value > (other.clock[e.key] ?? 0)));
  bool same(SyncRecord other) {
    if (deleted != other.deleted) return false;
    if (key.startsWith('reading_progress_v2_') &&
        value is String &&
        other.value is String) {
      final a = Map<String, dynamic>.from(jsonDecode(value as String) as Map)
        ..remove('updated_at');
      final b = Map<String, dynamic>.from(
        jsonDecode(other.value as String) as Map,
      )..remove('updated_at');
      return jsonEncode(a) == jsonEncode(b);
    }
    return jsonEncode(value) == jsonEncode(other.value);
  }

  static SyncRecord? choose(SyncRecord local, SyncRecord remote) {
    if (local.dominates(remote)) return local;
    if (remote.dominates(local)) return remote;
    final clock = {
      for (final k in {...local.clock.keys, ...remote.clock.keys})
        k: (local.clock[k] ?? 0) > (remote.clock[k] ?? 0)
            ? local.clock[k]!
            : remote.clock[k]!,
    };
    if (local.key == 'reading_footprint_visibility_v1' &&
        !local.deleted &&
        !remote.deleted) {
      final a = Map<String, int>.from(jsonDecode(local.value as String) as Map);
      final b = Map<String, int>.from(
        jsonDecode(remote.value as String) as Map,
      );
      return SyncRecord(
        key: local.key,
        clock: clock,
        value: jsonEncode({
          for (final k in {...a.keys, ...b.keys})
            k: (a[k] ?? 0) > (b[k] ?? 0) ? a[k] : b[k],
        }),
      );
    }
    if (local.same(remote))
      return SyncRecord(
        key: local.key,
        value: local.value,
        clock: clock,
        deleted: local.deleted,
      );
    if (local.key.startsWith('reading_progress_v2_')) return null;
    // Concurrent deletion wins over an add; an explicit later add has a newer
    // vector and is therefore handled by dominates above.
    final winner = local.deleted
        ? local
        : remote.deleted
        ? remote
        : (jsonEncode(local.toJson()).compareTo(jsonEncode(remote.toJson())) >=
                  0
              ? local
              : remote);
    return SyncRecord(
      key: winner.key,
      value: winner.value,
      clock: clock,
      deleted: winner.deleted,
    );
  }
}

bool syncPreferenceKey(String key) =>
    key.startsWith('preview_bookmark_') ||
    key.startsWith('preview_recent_') ||
    key.startsWith('reading_progress_v2_') ||
    key == 'reading_footprint_visibility_v1' ||
    key == 'reader_settings' ||
    key.startsWith('reader_work_settings_v1_') ||
    const {
      'pref_reader_mode',
      'pref_novel_reader_mode',
      'pref_source_comic',
      'pref_source_novel',
      'interface_style_v1',
      'theme_mode',
      'pref_performance_tier',
      'pref_download_wifi_only',
      'pref_download_min_battery',
      'pref_download_min_free_mb',
    }.contains(key);

class BackupManifest {
  BackupManifest({
    required this.id,
    required this.device,
    required this.createdAt,
    required this.records,
    required this.books,
    required this.plugins,
    required this.webdav,
  });
  final String id, device;
  final DateTime createdAt;
  final List<SyncRecord> records;
  final List<Map<String, dynamic>> books, plugins;
  final Map<String, dynamic> webdav;
  Map<String, dynamic> toJson() => {
    'arcshelf_backup': 1,
    'id': id,
    'device': device,
    'created_at': createdAt.toUtc().toIso8601String(),
    'records': records.map((r) => r.toJson()).toList(),
    'books': books,
    'plugins': plugins,
    'webdav': webdav,
  };
  factory BackupManifest.fromJson(Map<String, dynamic> j) {
    if (j['arcshelf_backup'] != 1 ||
        !RegExp(r'^[a-zA-Z0-9_-]{1,120}$').hasMatch(j['id'] as String? ?? '') ||
        !RegExp(r'^[a-f0-9]{32}$').hasMatch(j['device'] as String? ?? ''))
      throw const FormatException('备份版本或身份无效');
    final records = (j['records'] as List)
        .map((r) => SyncRecord.fromJson(Map<String, dynamic>.from(r as Map)))
        .toList();
    if (records.any((r) => !syncPreferenceKey(r.key)))
      throw const FormatException('备份包含不允许恢复的配置');
    for (final record in records.where((r) => !r.deleted)) {
      if (const {
        'theme_mode',
        'pref_download_min_battery',
        'pref_download_min_free_mb',
      }.contains(record.key)) {
        if (record.value is! int || (record.value as int) < 0)
          throw const FormatException('备份数值配置无效');
        continue;
      }
      if (record.key == 'pref_download_wifi_only') {
        if (record.value is! bool) throw const FormatException('备份开关配置无效');
        continue;
      }
      if (record.value is! String ||
          (record.value as String).length > 256 * 1024)
        throw const FormatException('备份配置类型或大小不兼容');
      if (record.key.startsWith('reading_progress_') ||
          record.key.startsWith('preview_') ||
          record.key == 'reader_settings' ||
          record.key.startsWith('reader_work_settings_') ||
          record.key == 'reading_footprint_visibility_v1') {
        final value = jsonDecode(record.value as String);
        if (value is! Map) throw const FormatException('备份配置结构无效');
        if (record.key.startsWith('reading_progress_') &&
            ((value['source'] as String? ?? '').isEmpty ||
                (value['work_id'] as String? ?? '').isEmpty ||
                (value['chapter_id'] as String? ?? '').isEmpty ||
                value['page_index'] is! int ||
                (value['page_index'] as int) < 0))
          throw const FormatException('备份阅读位置无效');
      }
    }
    final books = (j['books'] as List)
        .map((b) => Map<String, dynamic>.from(b as Map))
        .toList();
    for (final book in books) {
      if (book['work'] is! Map || book['chapters'] is! List)
        throw const FormatException('图书备份索引无效');
      final work = book['work'] as Map;
      if ((work['source'] as String? ?? '').isEmpty ||
          (work['work_id'] as String? ?? '').isEmpty ||
          !const {'novel', 'comic'}.contains(work['content_type']))
        throw const FormatException('备份图书身份无效');
      final ids = <String>{};
      for (final chapter in book['chapters'] as List) {
        if (chapter is! Map ||
            (chapter['chapter_id'] as String? ?? '').isEmpty ||
            !ids.add(chapter['chapter_id'] as String) ||
            chapter['content_type'] != work['content_type'] ||
            (chapter['files'] as List).isEmpty)
          throw const FormatException('备份章节索引无效');
        for (final f in chapter['files'] as List) {
          if (!RegExp(r'^[a-f0-9]{64}$')
                  .hasMatch((f as Map)['sha256'] as String? ?? '') ||
              f['size'] is! int ||
              (f['size'] as int) < 1 ||
              !RegExp(r'^(content\.txt|[0-9]{1,10}\.(jpg|jpeg|png|webp|gif))$')
                  .hasMatch(f['name'] as String? ?? ''))
            throw const FormatException('备份文件索引无效');
        }
        if (chapter['content_type'] == 'novel' &&
            ((chapter['files'] as List).length != 1 ||
                ((chapter['files'] as List).single as Map)['name'] !=
                    'content.txt'))
          throw const FormatException('备份小说章节无效');
      }
      if (book['cover'] is Map) {
        final cover = book['cover'] as Map;
        if (!RegExp(r'^[a-f0-9]{64}$')
                .hasMatch(cover['sha256'] as String? ?? '') ||
            cover['size'] is! int ||
            (cover['size'] as int) < 1)
          throw const FormatException('备份封面索引无效');
      }
    }
    return BackupManifest(
      id: j['id'] as String,
      device: j['device'] as String,
      createdAt: DateTime.parse(j['created_at'] as String),
      records: records,
      books: books,
      plugins: (j['plugins'] as List? ?? [])
          .map((p) => Map<String, dynamic>.from(p as Map))
          .toList(),
      webdav: Map<String, dynamic>.from(j['webdav'] as Map? ?? {}),
    );
  }
}
