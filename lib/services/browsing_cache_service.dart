import 'dart:convert';

import 'package:flutter/painting.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/crawler/provider_runtime.dart';
import '../stores/content_store.dart';
import '../stores/reader_store.dart';
import 'content_cache_manager.dart';
import 'plugin_discovery.dart';

class BrowsingCacheUsage {
  const BrowsingCacheUsage({
    this.imageBytes,
    this.imageFiles,
    required this.pageBytes,
    required this.pageEntries,
    this.imageError,
  });
  final int? imageBytes, imageFiles;
  final int pageBytes, pageEntries;
  final String? imageError;
  int get knownBytes => (imageBytes ?? 0) + pageBytes;
}

class CacheClearResult {
  const CacheClearResult(this.completed, this.failed);
  final List<String> completed, failed;
  bool get succeeded => failed.isEmpty;
}

/// Clears named caches only. Book files, positions, favorites, plugin trust,
/// signed repository sequence floors and active download/import files are not
/// inside this service's deletion scope.
class BrowsingCacheService {
  BrowsingCacheService({ContentCacheManager? images, this.content, this.reader})
    : images = images ?? ContentCacheManager.instance;
  final ContentCacheManager images;
  final ContentStore? content;
  final ReaderStore? reader;
  Future<CacheClearResult>? _clearing;

  Future<BrowsingCacheUsage> inspect() async {
    int? imageBytes, imageFiles;
    String? error;
    try {
      final usage = await images.usage();
      imageBytes = usage.bytes;
      imageFiles = usage.files;
    } catch (_) {
      error = '图片缓存暂时无法统计，可重试或尝试清理';
    }
    final prefs = await SharedPreferences.getInstance();
    var pageBytes = 0, entries = 0;
    for (final key in prefs.getKeys().where(
      (k) => k.startsWith(PluginDiscoveryClient.cachePrefix),
    )) {
      final raw = prefs.getString(key);
      if (raw != null) {
        pageBytes += utf8.encode(raw).length;
        entries++;
      }
    }
    return BrowsingCacheUsage(
      imageBytes: imageBytes,
      imageFiles: imageFiles,
      pageBytes: pageBytes,
      pageEntries: entries,
      imageError: error,
    );
  }

  Future<CacheClearResult> clear({
    required bool clearImages,
    required bool clearPages,
  }) {
    return _clearing ??= _clear(
      clearImages: clearImages,
      clearPages: clearPages,
    ).whenComplete(() => _clearing = null);
  }

  Future<CacheClearResult> _clear({
    required bool clearImages,
    required bool clearPages,
  }) async {
    final completed = <String>[], failed = <String>[];
    if (clearImages) {
      try {
        PaintingBinding.instance.imageCache.clear();
        PaintingBinding.instance.imageCache.clearLiveImages();
        await images.emptyCache();
        completed.add('图片缓存');
      } catch (_) {
        failed.add('图片缓存');
      }
    }
    if (clearPages) {
      try {
        content?.clearBrowsingCache();
        reader?.clearPrefetchCache();
        ManagedProvider.clearBrowsingCache();
        await PluginDiscoveryClient.clearMetadataCache();
        completed.add('浏览与市场缓存');
      } catch (_) {
        failed.add('浏览与市场缓存');
      }
    }
    return CacheClearResult(completed, failed);
  }
}

String cacheSizeLabel(int? bytes) {
  if (bytes == null) return '暂无法统计';
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KiB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MiB';
}
