import 'dart:convert';

import 'package:dio/dio.dart';

import 'package:flutter/services.dart';

import '../../../services/apk_plugin_manifest.dart';
import '../../source_read_error.dart';
import '../base_provider.dart';

/// The only compiled adapter for APK extensions. Executable code stays in the plugin UID.
class AndroidPluginProvider extends BaseProvider with HttpMixin {
  AndroidPluginProvider(super.definition, {MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('arcshelf/source_plugins') {
    setHeaders({'Referer': definition.config['cdn_referer']?.toString() ?? ''});
  }
  final MethodChannel _channel;
  static bool Function(SourceDefinition)? authorization;

  void _authorize() {
    if (authorization?.call(definition) != true) {
      throw StateError('插件已停用、卸载或需要重新验证');
    }
  }

  @override
  Future<Uint8List> downloadAsset(
    String url, {
    CancelToken? cancelToken,
    void Function(int received, int total)? onReceiveProgress,
  }) async {
    _authorize();
    final bytes = await super.downloadAsset(
      url,
      cancelToken: cancelToken,
      onReceiveProgress: onReceiveProgress,
    );
    _authorize();
    return bytes;
  }

  Future<dynamic> _call(String method, Map<String, dynamic> args) async {
    _authorize();
    final c = definition.config;
    String? response;
    try {
      response = await _channel.invokeMethod<String>('execute', {
        'package': c['package'],
        'certificate': c['plugin_certificate'],
        'version': c['plugin_version'],
        'sha256': c['plugin_sha256'],
        'source': c['plugin_source'],
        'method': method,
        'args': args,
      });
    } on PlatformException catch (error) {
      if (pluginHostRejected(error.message ?? '')) {
        throw StateError(sourceReadErrorMessage(error.message!));
      }
      rethrow;
    }
    _authorize();
    if (response == null || utf8.encode(response).length > 8 * 1024 * 1024) {
      throw const FormatException('插件返回无效数据');
    }
    final envelope = pluginMap(jsonDecode(response));
    if (envelope['ok'] != true) {
      throw StateError(
        (envelope['error']?.toString() ?? '插件请求失败').substring(
          0,
          (envelope['error']?.toString() ?? '插件请求失败').length.clamp(0, 300),
        ),
      );
    }
    return envelope['data'];
  }

  List<String> get _hosts =>
      (definition.config['allowed_hosts'] as List).cast<String>();
  void _checkUrl(dynamic value) {
    if (value == null || value == '') return;
    if (value is! String || !pluginHttpsUrl(value, hosts: _hosts)) {
      throw const FormatException('插件返回了未声明的图片地址');
    }
  }

  Map<String, dynamic> _work(dynamic value, {String? expected}) {
    final work = pluginMap(value);
    if (work['work_id'] is! String ||
        (work['work_id'] as String).isEmpty ||
        (work['work_id'] as String).length > 2048 ||
        work['title'] is! String ||
        (work['title'] as String).trim().isEmpty ||
        (expected != null && work['work_id'] != expected)) {
      throw const FormatException('插件作品数据不完整');
    }
    _checkUrl(work['cover']);
    final chapters = work['chapters'];
    if (chapters != null && chapters is! List) {
      throw const FormatException('插件目录格式错误');
    }
    final seen = <String>{};
    if (chapters is List) {
      for (final raw in chapters) {
        final c = pluginMap(raw);
        final cid = c['chapter_id'];
        if (cid is! String ||
            cid.isEmpty ||
            cid.length > 2048 ||
            !seen.add(cid) ||
            c['title'] is! String) {
          throw const FormatException('插件目录有无效或重复章节');
        }
      }
    }
    if (expected != null &&
        (chapters == null ||
            (chapters as List).isEmpty ||
            (work['chapter_count'] is num &&
                (work['chapter_count'] as num) > chapters.length))) {
      throw const FormatException('插件没有返回完整目录');
    }
    return {...work, 'source': id, 'content_type': contentType};
  }

  Future<List<Map<String, dynamic>>> _list(
    String method,
    Map<String, dynamic> args,
  ) async {
    final value = await _call(method, args);
    if (value is! List || value.length > 1000) {
      throw const FormatException('插件列表无效');
    }
    return value.map(_work).toList();
  }

  @override
  Future<List<Map<String, dynamic>>> search(String query, {int page = 1}) =>
      _list('search', {'query': query, 'page': page});
  @override
  Future<List<Map<String, dynamic>>> discover({
    String view = 'updates',
    int page = 1,
    String? genre,
    String? status,
    String? region,
    String? sort,
  }) => _list('discover', {
    'view': view,
    'page': page,
    'genre': genre,
    'status': status,
    'region': region,
    'sort': sort,
  });
  @override
  Future<Map<String, dynamic>> getWork(String workId) async =>
      _work(await _call('work', {'work_id': workId}), expected: workId);
  @override
  Future<Map<String, dynamic>> getChapter(String chapterId) async {
    final value = pluginMap(await _call('chapter', {'chapter_id': chapterId}));
    if (value['chapter_id'] != chapterId ||
        value['content_type'] != contentType) {
      throw const FormatException('插件章节与请求不一致');
    }
    if (contentType == 'comic') {
      final assets = value['assets'];
      if (assets is! List || assets.isEmpty || assets.length > 5000) {
        throw const FormatException('插件章节没有图片');
      }
      for (final raw in assets) {
        final asset = pluginMap(raw);
        if (asset['url'] == null || asset['url'] == '') {
          throw const FormatException('插件图片为空');
        }
        _checkUrl(asset['url']);
        final fallbacks = asset['fallback_urls'];
        if (fallbacks is List) {
          for (final url in fallbacks) {
            _checkUrl(url);
          }
        }
      }
    }
    return {...value, 'source': id};
  }
}
