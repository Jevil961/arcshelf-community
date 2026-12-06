/// Android 原生 HTTP 适配器，统一 DNS、重定向与公共地址校验
///
/// 通道：`arcshelf/native_http` → [MainActivity] HttpURLConnection
/// 支持 GET / HEAD / POST（包含表单搜索）
library arcshelf.crawler.native_http;

import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 将 Dio 请求转发到 Android 原生 [HttpURLConnection]。
///
/// System HTTP transport for user-selected public sources.
class NativeHttpClientAdapter implements HttpClientAdapter {
  NativeHttpClientAdapter({
    required Set<String> allowedHosts,
    required this.allowLegacyHttp,
    this.allowPublicHosts = false,
  }) : allowedHosts = Set.unmodifiable(allowedHosts);

  final Set<String> allowedHosts;
  final bool allowLegacyHttp;
  final bool allowPublicHosts;

  static const MethodChannel _channel = MethodChannel('arcshelf/native_http');

  bool _closed = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (_closed) {
      throw StateError('NativeHttpClientAdapter is closed');
    }

    final method = options.method.toUpperCase();
    if (method != 'GET' && method != 'HEAD' && method != 'POST') {
      throw DioException(
        requestOptions: options,
        type: DioExceptionType.unknown,
        error: 'NativeHttpClientAdapter supports GET/HEAD/POST, got $method',
      );
    }

    final headers = <String, String>{};
    options.headers.forEach((key, value) {
      if (value == null) return;
      headers[key] = value.toString();
    });

    // POST body
    Uint8List? bodyBytes;
    if (method == 'POST') {
      bodyBytes = await _collectBody(options, requestStream);
      if (bodyBytes != null &&
          !headers.keys.any((k) => k.toLowerCase() == 'content-type')) {
        headers['Content-Type'] =
            'application/x-www-form-urlencoded; charset=UTF-8';
      }
    }

    final timeoutMs = (options.receiveTimeout ?? const Duration(seconds: 25))
        .inMilliseconds
        .clamp(3000, 90000);

    final wantBytes =
        options.responseType == ResponseType.bytes ||
        options.responseType == ResponseType.stream;

    try {
      final args = <String, dynamic>{
        'url': options.uri.toString(),
        'headers': headers,
        'timeoutMs': timeoutMs,
        'method': method,
        'asBytes': wantBytes,
        'allowedHosts': allowedHosts.toList(growable: false),
        'allowLegacyHttp': allowLegacyHttp,
        'allowPublicHosts': allowPublicHosts,
      };
      if (bodyBytes != null && bodyBytes.isNotEmpty) {
        // 优先二进制；同时给字符串方便调试 form
        args['bodyBytes'] = bodyBytes;
        try {
          args['body'] = utf8.decode(bodyBytes);
        } catch (_) {}
      }

      final result = await _channel.invokeMethod<dynamic>('request', args);

      if (result is! Map) {
        throw DioException(
          requestOptions: options,
          error: 'Invalid native http response: $result',
        );
      }

      final status = (result['status'] as num?)?.toInt() ?? 0;
      final rawHeaders = result['headers'];
      if (result['finalUrl'] is String) {
        options.extra['arcshelf.final_url'] = result['finalUrl'];
      }
      final headerMap = <String, List<String>>{};
      if (rawHeaders is Map) {
        rawHeaders.forEach((k, v) {
          headerMap[k.toString()] = [v.toString()];
        });
      }

      if (wantBytes) {
        final body = result['body'];
        Uint8List bytes;
        if (body is Uint8List) {
          bytes = body;
        } else if (body is List) {
          bytes = Uint8List.fromList(body.cast<int>());
        } else {
          bytes = Uint8List(0);
        }
        return ResponseBody.fromBytes(
          bytes,
          status,
          headers: headerMap,
          statusMessage: status < 400 ? 'OK' : 'ERROR',
        );
      }

      final body = (result['body'] ?? '').toString();
      final head = body.length > 240 ? body.substring(0, 240) : body;
      if (status == 403 ||
          head.contains('Just a moment') ||
          head.contains('cf-browser-verification') ||
          head.contains('challenge-platform')) {
        debugPrint(
          '[NativeHttp] Cloudflare challenge status=$status url=${options.uri}',
        );
      }

      return ResponseBody.fromString(
        body,
        status,
        headers: headerMap,
        statusMessage: status < 400 ? 'OK' : 'ERROR',
      );
    } on PlatformException catch (e) {
      throw DioException(
        requestOptions: options,
        type: DioExceptionType.connectionError,
        error: e.message ?? e.code,
      );
    } on MissingPluginException catch (e) {
      throw DioException(
        requestOptions: options,
        type: DioExceptionType.unknown,
        error: 'Native HTTP plugin missing: $e',
      );
    }
  }

  Future<Uint8List?> _collectBody(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
  ) async {
    if (requestStream != null) {
      final builder = BytesBuilder(copy: false);
      await for (final chunk in requestStream) {
        builder.add(chunk);
      }
      final b = builder.takeBytes();
      return b.isEmpty ? null : b;
    }
    final data = options.data;
    if (data == null) return null;
    if (data is Uint8List) return data;
    if (data is List<int>) return Uint8List.fromList(data);
    if (data is String) return Uint8List.fromList(utf8.encode(data));
    if (data is Map) {
      // form-urlencoded（Dio 默认对 Map + form content-type 的编码）
      final parts = <String>[];
      data.forEach((k, v) {
        if (v == null) return;
        parts.add(
          '${Uri.encodeQueryComponent(k.toString())}='
          '${Uri.encodeQueryComponent(v.toString())}',
        );
      });
      return Uint8List.fromList(utf8.encode(parts.join('&')));
    }
    return Uint8List.fromList(utf8.encode(data.toString()));
  }

  @override
  void close({bool force = false}) {
    _closed = true;
  }
}

/// Percent-encodes a query using the source site's declared legacy charset.
/// Android delegates to [URLEncoder] so GBK/GB18030 searches do not need a
/// large encoding table inside the Dart bundle. Other platforms keep UTF-8.
Future<String> encodeSourceQuery(String value, String charset) async {
  final normalized = charset.trim().toLowerCase();
  if (normalized == 'utf-8' || normalized == 'utf8' || kIsWeb) {
    return Uri.encodeQueryComponent(value);
  }
  if (defaultTargetPlatform == TargetPlatform.android) {
    final encoded = await NativeHttpClientAdapter._channel.invokeMethod<String>(
      'encodeQueryComponent',
      {'value': value, 'charset': normalized == 'gbk' ? 'GB18030' : charset},
    );
    if (encoded != null && encoded.isNotEmpty) return encoded;
  }
  return Uri.encodeQueryComponent(value);
}
