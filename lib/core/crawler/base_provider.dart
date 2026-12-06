/// 本地爬虫 Provider 基类
///
/// 所有源均实现此接口，APP 直连源站获取内容，不依赖后端。
/// 数据格式与应用 [Work] / [ChapterPayload] JSON 对齐。
library arcshelf.crawler.base;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/foundation.dart' show kDebugMode, kIsWeb, debugPrint;

import '../performance_tier.dart';
import 'native_http_adapter.dart';
import '../rules/rule_source.dart' show publicRuleUrl;

/// User-installed source definition.
class SourceDefinition {
  const SourceDefinition({
    required this.id,
    required this.name,
    required this.contentType,
    required this.adapterType,
    required this.capabilities,
    required this.discoverViews,
    this.filterOptions = const {},
    this.isDefault = false,
    this.status = 'ready',
    this.config = const {},
    this.version = '1.0.0',
    this.minClientVersion = 1,
  });

  final String id;
  final String name;
  final String contentType; // 'comic' | 'novel'
  final String adapterType; // android_plugin | json_rule
  final List<String> capabilities;
  final List<String> discoverViews;
  final Map<String, List<String>> filterOptions;
  final bool isDefault;
  final String status;
  final Map<String, dynamic> config;
  final String version;
  final int minClientVersion;
}

/// Provider 抽象基类
abstract class BaseProvider {
  BaseProvider(this.definition);
  final SourceDefinition definition;

  String get id => definition.id;
  String get contentType => definition.contentType;

  /// 搜索
  Future<List<Map<String, dynamic>>> search(String query, {int page = 1});

  /// 作品详情（含章节列表）
  Future<Map<String, dynamic>> getWork(String workId);

  /// 章节内容（漫画图片 / 小说文本）
  Future<Map<String, dynamic>> getChapter(String chapterId);

  /// Download through the provider's configured HTTP stack without assuming
  /// wrappers implement the same mixins as their delegate.
  Future<Uint8List> downloadAsset(
    String url, {
    CancelToken? cancelToken,
    void Function(int received, int total)? onReceiveProgress,
  }) {
    if (this is! HttpMixin) throw StateError('此来源不支持图片下载');
    return (this as HttpMixin).getBytes(
      url,
      cancelToken: cancelToken,
      onReceiveProgress: onReceiveProgress,
    );
  }

  /// 发现页
  Future<List<Map<String, dynamic>>> discover({
    String view = 'updates',
    int page = 1,
    String? genre,
    String? status,
    String? region,
    String? sort,
  });

  /// 健康检查
  Future<Map<String, dynamic>> healthcheck() async {
    final sw = Stopwatch()..start();
    try {
      final results = await search('斗破');
      return {
        'ok': results.isNotEmpty,
        'latency_ms': sw.elapsedMilliseconds,
        'sample_items': results.length,
        'schema_valid': true,
      };
    } catch (e) {
      return {'ok': false, 'error': e.toString(), 'schema_valid': false};
    }
  }

  // ── 公共工具 ──────────────────────────────────────────

  /// 构建标准 Work dict
  Map<String, dynamic> workDict({
    required String workId,
    required String title,
    String author = '',
    String cover = '',
    String status = '',
    String description = '',
    List<String> tags = const [],
    List<Map<String, dynamic>> chapters = const [],
    int? chapterCount,
  }) => {
    'source': id,
    'content_type': contentType,
    'work_id': workId,
    'title': title,
    'author': author,
    'cover': cover,
    'status': status,
    'description': description,
    'tags': tags,
    'chapters': chapters,
    'chapter_count': chapterCount ?? chapters.length,
  };

  /// 构建标准 chapter brief
  Map<String, dynamic> chapterBrief({
    required String chapterId,
    required String title,
    int index = 0,
  }) => {'chapter_id': chapterId, 'title': title, 'index': index};

  /// 构建标准 ChapterPayload dict（漫画）
  Map<String, dynamic> comicPayload(String chapterId, List<String> imageUrls) =>
      {
        'source': id,
        'chapter_id': chapterId,
        'content_type': 'comic',
        'assets': [
          for (var i = 0; i < imageUrls.length; i++)
            {'url': imageUrls[i], 'sort': i, 'fallback_urls': <String>[]},
        ],
      };

  /// 构建标准 ChapterPayload dict（小说）
  Map<String, dynamic> novelPayload(String chapterId, String text) => {
    'source': id,
    'chapter_id': chapterId,
    'content_type': 'novel',
    'text': text,
  };

  /// 章节去重
  List<Map<String, dynamic>> dedupeChapters(
    List<Map<String, dynamic>> chapters,
  ) {
    final seen = <String>{};
    final result = <Map<String, dynamic>>[];
    for (final ch in chapters) {
      final cid = ch['chapter_id']?.toString() ?? '';
      if (cid.isEmpty || seen.contains(cid)) continue;
      seen.add(cid);
      result.add(ch);
    }
    return result;
  }
}

/// HTTP 混入：为 Provider 提供 dio 实例和常用请求方法
mixin HttpMixin on BaseProvider {
  Dio? _dio;

  Set<String> _declaredHosts() {
    final hosts = <String>{};
    void addHost(dynamic raw) {
      final text = raw?.toString().trim() ?? '';
      if (text.isEmpty) return;
      final parsed = text.contains('://') ? Uri.tryParse(text) : null;
      final host = (parsed?.host.isNotEmpty == true ? parsed!.host : text)
          .toLowerCase()
          .replaceAll(RegExp(r'^\.+|\.+$'), '');
      if (host.isNotEmpty) hosts.add(host);
    }

    for (final key in [
      'base_url',
      'api_url',
      'api_base',
      'static_base',
      'route_url',
      'catalog_url',
      'app_base',
      'app_cdn_base',
      'content_proxy_url',
      'cover_cdn',
      'cdn_referer',
      'cdn_host',
    ]) {
      addHost(definition.config[key]);
    }
    for (final key in [
      'cdn_hosts',
      'allowed_hosts',
      'route_urls',
      'base_urls',
    ]) {
      final values = definition.config[key];
      if (values is List) {
        for (final value in values) {
          addHost(value);
        }
      }
    }
    return hosts;
  }

  void _assertSourceUrl(String value) {
    final uri = Uri.tryParse(value);
    if (uri == null || !uri.hasAuthority || uri.host.isEmpty) {
      throw StateError('来源插件生成了无效 URL');
    }
    if (definition.adapterType == 'json_rule') {
      if (!publicRuleUrl(uri) ||
          (uri.scheme == 'http' &&
              definition.config['supports_https'] != false)) {
        throw StateError('来源生成了不允许的公开内容地址');
      }
      return;
    }
    final hosts = _declaredHosts();
    final requestHost = uri.host.toLowerCase();
    final allowed = hosts.any(
      (host) => requestHost == host || requestHost.endsWith('.$host'),
    );
    if (!allowed) {
      throw StateError('来源插件请求了未声明主机: $requestHost');
    }
    final allowLegacyHttp =
        definition.config['supports_https'] == false &&
        uri.scheme == 'http' &&
        allowed;
    if (uri.scheme != 'https' && !allowLegacyHttp) {
      throw StateError('来源插件只允许 HTTPS 请求');
    }
  }

  Dio get http => _dio ??= _createDio();

  Dio _createDio() {
    final perf = PerformanceConfig.profile;
    final d = Dio(
      BaseOptions(
        connectTimeout: perf.httpConnectTimeout,
        receiveTimeout: perf.httpReceiveTimeout,
        followRedirects: true,
        maxRedirects: 5,
        responseType: ResponseType.plain,
        validateStatus: (s) => s != null && s < 400,
        // 不手动设 Accept-Encoding，交给原生栈/自动解压
        headers: <String, dynamic>{
          'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,image/apng,*/*;q=0.8',
          'Accept-Language': 'zh-CN,zh;q=0.9,en-US;q=0.8,en;q=0.7',
          'Cache-Control': 'no-cache',
          'Pragma': 'no-cache',
        },
      ),
    );

    d.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          try {
            _assertSourceUrl(options.uri.toString());
            handler.next(options);
          } catch (error) {
            handler.reject(
              DioException(
                requestOptions: options,
                type: DioExceptionType.cancel,
                error: error,
                message: error.toString(),
              ),
            );
          }
        },
      ),
    );

    // 原生传输遵循系统 TLS 策略；挑战页以明确错误返回。
    // Android 走系统 HttpURLConnection（与 curl/官方 App 同属系统 TLS 栈）
    if (!kIsWeb && Platform.isAndroid) {
      d.httpClientAdapter = NativeHttpClientAdapter(
        allowedHosts: _declaredHosts(),
        allowLegacyHttp: definition.config['supports_https'] == false,
        allowPublicHosts: definition.adapterType == 'json_rule',
      );
      debugPrint(
        '[HttpMixin] using NativeHttpClientAdapter (HttpURLConnection)',
      );
    } else {
      (d.httpClientAdapter as IOHttpClientAdapter).createHttpClient = () =>
          HttpClient();
      debugPrint('[HttpMixin] using IOHttpClientAdapter');
    }

    // 识别 Cloudflare 挑战页，避免把挑战 HTML 当正文静默解析成空列表
    d.interceptors.add(
      InterceptorsWrapper(
        onResponse: (resp, handler) {
          final data = resp.data;
          if (data is String) {
            final head = data.length > 4096 ? data.substring(0, 4096) : data;
            if (head.contains('Just a moment') ||
                head.contains('cf-browser-verification') ||
                head.contains('challenge-platform')) {
              handler.reject(
                DioException(
                  requestOptions: resp.requestOptions,
                  response: resp,
                  type: DioExceptionType.badResponse,
                  error:
                      'Cloudflare challenge blocked request: ${resp.requestOptions.uri}',
                ),
              );
              return;
            }
            if (head.contains('国家反诈中心') && head.contains('工信部反诈中心')) {
              handler.reject(
                DioException(
                  requestOptions: resp.requestOptions,
                  response: resp,
                  type: DioExceptionType.badResponse,
                  error:
                      '当前网络拦截了此来源，请更换网络后重试: '
                      '${resp.requestOptions.uri.host}',
                ),
              );
              return;
            }
          }
          handler.next(resp);
        },
      ),
    );
    return d;
  }

  /// 配置 headers（子类在构造时调用）
  void setHeaders(Map<String, String> headers) {
    http.options.headers.addAll(headers);
  }

  /// GET 请求，返回 HTML 字符串
  ///
  /// [headers] 仅作用于本次请求（并发竞速时勿改全局 options.headers）
  Future<String> getString(
    String url, {
    Map<String, dynamic>? query,
    Map<String, dynamic>? headers,
    int retries = 2,
    bool retryConnectionErrors = false,
  }) async {
    _assertSourceUrl(url);
    Exception? lastErr;
    for (var attempt = 0; attempt <= retries; attempt++) {
      try {
        if (attempt > 0) {
          await Future.delayed(Duration(milliseconds: 500 * attempt));
        }
        final resp = await http.get(
          url,
          queryParameters: query,
          options: headers == null ? null : Options(headers: headers),
        );
        final data = resp.data;
        final text = data is String ? data : data?.toString() ?? '';
        if (kDebugMode) {
          debugPrint(
            '[HttpMixin] GET ${resp.statusCode} len=${text.length} url=$url',
          );
        }
        if (text.contains('Just a moment') ||
            text.contains('cf-browser-verification')) {
          throw DioException(
            requestOptions: resp.requestOptions,
            response: resp,
            type: DioExceptionType.badResponse,
            error: 'Cloudflare challenge: $url',
          );
        }
        return text;
      } on DioException catch (e) {
        lastErr = e;
        if (kDebugMode) {
          debugPrint('[HttpMixin] GET fail attempt=$attempt $url -> $e');
        }
        if (e.type == DioExceptionType.connectionError &&
            !retryConnectionErrors) {
          rethrow;
        }
      } catch (e) {
        lastErr = e is Exception ? e : Exception(e.toString());
        if (kDebugMode) {
          debugPrint('[HttpMixin] GET fail attempt=$attempt $url -> $e');
        }
      }
    }
    throw lastErr ?? Exception('request failed');
  }

  /// GET 请求，返回 JSON
  Future<dynamic> getJson(
    String url, {
    Map<String, dynamic>? query,
    int retries = 2,
  }) async {
    final raw = await getString(url, query: query, retries: retries);
    try {
      return jsonDecode(raw);
    } catch (_) {
      return null;
    }
  }

  /// POST 请求，返回 HTML 字符串（默认 form-urlencoded，适配笔趣阁搜索）
  Future<String> postString(
    String url, {
    Map<String, dynamic>? data,
    int retries = 2,
  }) async {
    _assertSourceUrl(url);
    Exception? lastErr;
    for (var attempt = 0; attempt <= retries; attempt++) {
      try {
        if (attempt > 0) {
          await Future.delayed(Duration(milliseconds: 500 * attempt));
        }
        final resp = await http.post(
          url,
          data: data,
          options: Options(
            contentType: Headers.formUrlEncodedContentType,
            headers: {
              'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
            },
          ),
        );
        final body = resp.data;
        return body is String ? body : body?.toString() ?? '';
      } on DioException catch (e) {
        lastErr = e;
        if (e.type == DioExceptionType.connectionError) rethrow;
      } catch (e) {
        lastErr = e is Exception ? e : Exception(e.toString());
      }
    }
    throw lastErr ?? Exception('request failed');
  }

  /// GET 请求，返回二进制字节（用于下载图片等）
  ///
  /// 使用与爬虫相同的 dio 实例（已配置源站 Referer / UA），
  /// APP 直接从源站 CDN 拉取，不经过任何后端代理。
  /// [onReceiveProgress] 可选回调，用于追踪下载进度（已接收字节数，总字节数）
  /// [cancelToken] 可选取消令牌，用于取消下载
  Future<Uint8List> getBytes(
    String url, {
    int retries = 2,
    void Function(int received, int total)? onReceiveProgress,
    CancelToken? cancelToken,
  }) async {
    _assertSourceUrl(url);
    Exception? lastErr;
    for (var attempt = 0; attempt <= retries; attempt++) {
      try {
        if (attempt > 0) {
          await Future.delayed(Duration(milliseconds: 500 * attempt));
        }
        final resp = await http.get(
          url,
          options: Options(responseType: ResponseType.bytes),
          onReceiveProgress: onReceiveProgress,
          cancelToken: cancelToken,
        );
        final data = resp.data;
        if (data is Uint8List) return data;
        if (data is List<int>) return Uint8List.fromList(data);
        throw Exception('unexpected response type: ${data.runtimeType}');
      } on DioException catch (e) {
        // 取消异常直接重抛，不重试
        if (e.type == DioExceptionType.cancel) rethrow;
        lastErr = e;
        if (e.type == DioExceptionType.connectionError) rethrow;
      } catch (e) {
        lastErr = e as Exception;
      }
    }
    throw lastErr ?? Exception('request failed');
  }
}
