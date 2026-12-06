import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

import '../core/crawler/crawler_engine.dart';
import '../core/crawler/native_http_adapter.dart';
import '../core/rules/rule_source.dart';

/// Shared cache for plain images. No site-specific routes or decoding rules.
class ContentCacheManager extends CacheManager with ImageCacheManager {
  ContentCacheManager._()
    : super(
        Config('libCachedImageData', fileService: TrustedContentFileService()),
      );
  @visibleForTesting
  ContentCacheManager.forTesting(super.config);
  static final instance = ContentCacheManager._();

  Future<({int bytes, int files})> usage() async {
    await config.repo.open();
    try {
      final entries = await config.repo.getAllObjects();
      var bytes = 0, files = 0;
      for (final entry in entries) {
        final file = await config.fileSystem.createFile(entry.relativePath);
        if (await file.exists()) {
          bytes += await file.length();
          files++;
        }
      }
      return (bytes: bytes, files: files);
    } finally {
      await config.repo.close();
    }
  }
}

class TrustedContentFileService extends FileService {
  @override
  Future<FileServiceResponse> get(
    String url, {
    Map<String, String>? headers,
  }) async {
    final uri = Uri.tryParse(url);
    if (uri == null || !publicRuleUrl(uri)) {
      throw const FormatException('图片地址无效');
    }
    final engine = CrawlerEngine.instance;
    final referer = headers?['Referer'] ?? headers?['referer'] ?? '';
    final reference = Uri.tryParse(referer)?.host ?? '';
    for (final source in engine.listSources()) {
      final base = Uri.tryParse(source.config['base_url']?.toString() ?? '')
          ?.host;
      final hosts = (source.config['allowed_hosts'] as List? ?? [])
          .whereType<String>();
      if ((reference.isNotEmpty && reference == base) ||
          hosts.any((h) => uri.host == h || uri.host.endsWith('.$h'))) {
        final provider = engine.providerFor(source.id);
        if (provider != null) {
          return _ImageResponse(await provider.downloadAsset(url));
        }
      }
    }
    // Cover widgets can lack source context; only active user plugins permit a
    // public HTTPS fetch. Native transport repeats DNS and redirect validation.
    if (engine.listSources().isEmpty || uri.scheme != 'https') {
      throw StateError('此图片的来源已停用或移除');
    }
    final client = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 8),
        receiveTimeout: const Duration(seconds: 20),
      ),
    );
    if (Platform.isAndroid) {
      client.httpClientAdapter = NativeHttpClientAdapter(
        allowedHosts: {uri.host},
        allowLegacyHttp: false,
        allowPublicHosts: true,
      );
    }
    try {
      final response = await client.get<List<int>>(
        url,
        options: Options(responseType: ResponseType.bytes, headers: headers),
      );
      return _ImageResponse(Uint8List.fromList(response.data ?? []));
    } finally {
      client.close(force: true);
    }
  }
}

class _ImageResponse implements FileServiceResponse {
  _ImageResponse(this.bytes) {
    if (bytes.length < 12 || bytes.length > 40 * 1024 * 1024) {
      throw const FormatException('图片大小无效');
    }
  }
  final Uint8List bytes;
  @override
  Stream<List<int>> get content => Stream.value(bytes);
  @override
  int get contentLength => bytes.length;
  @override
  int get statusCode => 200;
  @override
  String? get eTag => null;
  @override
  DateTime get validTill => DateTime.now().add(const Duration(days: 7));
  @override
  String get fileExtension {
    if (bytes[0] == 0x89 && bytes[1] == 0x50) return '.png';
    if (bytes[0] == 0xff && bytes[1] == 0xd8) return '.jpg';
    if (bytes[0] == 0x47 && bytes[1] == 0x49) return '.gif';
    if (bytes[0] == 0x52 && bytes[1] == 0x49) return '.webp';
    return '.img';
  }
}
