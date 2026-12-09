import 'dart:convert';

import 'package:flutter/painting.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/crawler/provider_runtime.dart';
import '../stores/content_store.dart';
import '../stores/reader_store.dart';
import '../stores/feature_plugin_store.dart';
import 'content_cache_manager.dart';
import 'plugin_discovery.dart';

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/storage/storage_backend.dart';
import '../core/system_ui_controller.dart';
import 'webdav_sync.dart';
import 'webdav_library.dart';

class BrowsingCacheUsage {
  const BrowsingCacheUsage({
    this.imageBytes,
    this.imageFiles,
    required this.pageBytes,
    required this.pageEntries,
    this.imageError,
    this.webdavBytes = 0,
  });
  final int? imageBytes, imageFiles;
  final int pageBytes, pageEntries;
  final String? imageError;
  final int webdavBytes;
  int get knownBytes => (imageBytes ?? 0) + pageBytes + webdavBytes;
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
    var webdavBytes = 0;
    try {
      pageBytes += await FeaturePluginStore.instance.cacheBytes();
    } catch (_) {
      /* Other categories stay available. */
    }
    try {
      final temp = await getTemporaryDirectory();
      for (final name in ['webdav-books', 'storage-pages']) {
        final dir = Directory(p.join(temp.path, name));
        if (await dir.exists())
          await for (final file in dir.list(
            recursive: true,
            followLinks: false,
          )) {
            if (file is File) webdavBytes += await file.length();
          }
      }
    } catch (_) {
      /* Unavailable cache accounting must not hide other categories. */
    }
    return BrowsingCacheUsage(
      webdavBytes: webdavBytes,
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
    bool clearWebDav = false,
    bool? clearMarket,
  }) {
    return _clearing ??= _clear(
      clearImages: clearImages,
      clearPages: clearPages,
      clearWebDav: clearWebDav,
      clearMarket: clearMarket ?? clearPages,
    ).whenComplete(() => _clearing = null);
  }

  Future<CacheClearResult> _clear({
    required bool clearImages,
    required bool clearPages,
    bool clearWebDav = false,
    bool clearMarket = true,
  }) async {
    final completed = <String>[], failed = <String>[];
    if (clearMarket) {
      try {
        await FeaturePluginStore.instance.clearCache();
      } catch (_) {
        failed.add('功能插件安装包缓存');
      }
    }
    if (clearWebDav) {
      try {
        if (AppSystemUiController.readerActive || WebDavSync.instance.busy)
          throw StateError('请先退出阅读并暂停备份');
        await WebDavLibrary.instance.clearCache();
        await StorageLocations.instance.trimCache(all: true);
        completed.add('WebDAV 临时缓存');
      } catch (_) {
        failed.add('WebDAV 临时缓存');
      }
    }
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
        if (clearMarket) await PluginDiscoveryClient.clearMetadataCache();
        completed.add(clearMarket ? '浏览与市场缓存' : '浏览缓存');
      } catch (_) {
        failed.add('浏览与市场缓存');
      }
    }
    if (clearMarket && !clearPages) {
      try {
        await PluginDiscoveryClient.clearMetadataCache();
        completed.add('插件市场缓存');
      } catch (_) {
        failed.add('插件市场缓存');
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
