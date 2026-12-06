import 'dart:convert';

import 'package:dio/dio.dart';

import 'package:flutter/foundation.dart';

import 'base_provider.dart';

class ProviderRuntimeStats {
  int requests = 0;
  int cacheHits = 0;
  int joinedRequests = 0;
  int? lastLatencyMs;
  String? lastError;
}

class _ChapterEntry {
  const _ChapterEntry(this.json, this.expires);
  final String json;
  final DateTime expires;
}

/// One bounded metadata cache shared by all sources, including novel plugins.
/// It never stores image bytes, persists chapter text, or touches offline files.
class _ChapterCache {
  final entries = <(Object, String), _ChapterEntry>{};
  int chars = 0;
  static const limit = 2 * 1024 * 1024;
  Map<String, dynamic>? read((Object, String) key, DateTime now) {
    final entry = entries.remove(key);
    if (entry == null) return null;
    chars -= entry.json.length;
    if (!now.isBefore(entry.expires)) return null;
    entries[key] = entry;
    chars += entry.json.length;
    return Map<String, dynamic>.from(jsonDecode(entry.json) as Map);
  }

  void put((Object, String) key, Map<String, dynamic> value, DateTime now) {
    final json = jsonEncode(value);
    if (json.length > limit) return;
    final old = entries.remove(key);
    if (old != null) chars -= old.json.length;
    while (entries.length >= 8 || chars + json.length > limit) {
      chars -= entries.remove(entries.keys.first)!.json.length;
    }
    entries[key] = _ChapterEntry(json, now.add(const Duration(minutes: 2)));
    chars += json.length;
  }
}

/// Coalesce duplicate calls across search/details/preload/download callers.
/// Fresh list/work requests remain fresh; validated chapters have a short TTL.
class ManagedProvider extends BaseProvider {
  ManagedProvider(
    this.delegate, {
    bool Function()? isCurrent,
    DateTime Function()? now,
  }) : _isCurrent = isCurrent ?? (() => true),
       _now = now ?? DateTime.now,
       super(delegate.definition);

  final BaseProvider delegate;
  final bool Function() _isCurrent;
  final DateTime Function() _now;
  final _owner = Object();
  final _pending = <String, Future<dynamic>>{};
  final stats = ProviderRuntimeStats();
  static final _cache = _ChapterCache();
  static final changes = ValueNotifier<int>(0);
  static int _cacheEpoch = 0;
  static void clearBrowsingCache() {
    _cacheEpoch++;
    _cache.entries.clear();
    _cache.chars = 0;
    _notify();
  }

  static bool _notificationQueued = false;

  static void _notify() {
    if (_notificationQueued) return;
    _notificationQueued = true;
    Future.microtask(() {
      _notificationQueued = false;
      changes.value++;
    });
  }

  @override
  Future<Uint8List> downloadAsset(
    String url, {
    CancelToken? cancelToken,
    void Function(int received, int total)? onReceiveProgress,
  }) async {
    _guard();
    final result = await delegate.downloadAsset(
      url,
      cancelToken: cancelToken,
      onReceiveProgress: onReceiveProgress,
    );
    _guard();
    return result;
  }

  void _guard() {
    if (!_isCurrent()) throw StateError('此插件已停用或更新，请重新打开作品');
  }

  Future<T> _run<T>(String key, Future<T> Function() fetch) async {
    _guard();
    final existing = _pending[key];
    if (existing != null) {
      stats.joinedRequests++;
      _notify();
      final value = await existing;
      _guard();
      return value as T;
    }
    final watch = Stopwatch()..start();
    stats.requests++;
    final future = Future<T>.sync(fetch);
    _pending[key] = future;
    try {
      final value = await future;
      _guard();
      stats.lastError = null;
      return value;
    } catch (error) {
      stats.lastError = error is FormatException
          ? '内容校验未通过'
          : error.toString().toLowerCase().contains('timeout')
          ? '连接超时'
          : '站点请求失败';
      rethrow;
    } finally {
      _pending.remove(key);
      stats.lastLatencyMs = watch.elapsedMilliseconds;
      _notify();
    }
  }

  Map<String, dynamic> _copy(Map<String, dynamic> value) =>
      Map<String, dynamic>.from(jsonDecode(jsonEncode(value)) as Map);
  List<Map<String, dynamic>> _copyList(List<Map<String, dynamic>> value) =>
      (jsonDecode(jsonEncode(value)) as List)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();

  @override
  Future<List<Map<String, dynamic>>> search(
    String query, {
    int page = 1,
  }) async => _copyList(
    await _run(
      'search:${jsonEncode([query, page])}',
      () => delegate.search(query, page: page),
    ),
  );

  @override
  Future<List<Map<String, dynamic>>> discover({
    String view = 'updates',
    int page = 1,
    String? genre,
    String? status,
    String? region,
    String? sort,
  }) async => _copyList(
    await _run(
      'discover:${jsonEncode([view, page, genre, status, region, sort])}',
      () => delegate.discover(
        view: view,
        page: page,
        genre: genre,
        status: status,
        region: region,
        sort: sort,
      ),
    ),
  );

  @override
  Future<Map<String, dynamic>> getWork(String workId) async =>
      _copy(await _run('work:$workId', () => delegate.getWork(workId)));

  @override
  Future<Map<String, dynamic>> getChapter(String chapterId) async {
    _guard();
    final cached = _cache.read((_owner, chapterId), _now());
    if (cached != null) {
      stats.cacheHits++;
      _notify();
      return cached;
    }
    final epoch = _cacheEpoch;
    final data = await _run('chapter:$chapterId', () async {
      final value = await delegate.getChapter(chapterId);
      _guard();
      if (value['source'] != id ||
          value['chapter_id'] != chapterId ||
          value['content_type'] != contentType) {
        throw const FormatException('插件正文标识不匹配');
      }
      if (contentType == 'novel') {
        if (value['text'] is! String ||
            (value['text'] as String).trim().isEmpty) {
          throw const FormatException('小说正文为空');
        }
      } else {
        final assets = value['assets'];
        if (assets is! List ||
            assets.isEmpty ||
            assets.any(
              (a) =>
                  a is! Map ||
                  a['url'] is! String ||
                  (a['url'] as String).isEmpty,
            ) ||
            (value['declared_page_count'] != null &&
                value['declared_page_count'] != 0 &&
                value['declared_page_count'] != assets.length)) {
          throw const FormatException('漫画正文页数不完整');
        }
      }
      if (epoch == _cacheEpoch) _cache.put((_owner, chapterId), value, _now());
      return value;
    });
    return _copy(data);
  }
}

BaseProvider unwrapProvider(BaseProvider provider) =>
    provider is ManagedProvider ? provider.delegate : provider;
