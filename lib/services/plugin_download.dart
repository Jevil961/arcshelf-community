import 'dart:convert';

import 'package:dio/dio.dart';

import 'apk_plugin_manifest.dart';

/// Use GitHub's own public asset API if the release web endpoint cannot connect.
/// The signed repository's size/hash/certificate remain authoritative afterwards.
Future<Response<ResponseBody>> openPluginDownload(
  Dio dio,
  String original, {
  required int expectedSize,
  required CancelToken cancel,
}) async {
  try {
    return await _open(dio, original, cancel);
  } on DioException catch (error) {
    if (CancelToken.isCancel(error) ||
        error.type == DioExceptionType.badCertificate)
      rethrow;
    final status = error.response?.statusCode;
    if (status != null &&
        status != 403 &&
        status != 404 &&
        status != 429 &&
        status < 500)
      rethrow;
    final uri = Uri.tryParse(original);
    final p = uri?.pathSegments ?? const <String>[];
    if (uri?.scheme != 'https' ||
        uri?.host != 'github.com' ||
        uri?.port != 443 ||
        uri?.userInfo.isNotEmpty == true ||
        uri?.query.isNotEmpty == true ||
        uri?.fragment.isNotEmpty == true ||
        p.length != 6 ||
        p[2] != 'releases' ||
        p[3] != 'download' ||
        p.any(
          (s) =>
              s.isEmpty ||
              s == '.' ||
              s == '..' ||
              s.contains('/') ||
              s.contains('\\'),
        ))
      rethrow;
    final api = Uri(
      scheme: 'https',
      host: 'api.github.com',
      pathSegments: ['repos', p[0], p[1], 'releases', 'tags', p[4]],
    );
    final metadata = await _open(dio, api.toString(), cancel);
    final bytes = <int>[];
    await for (final chunk in metadata.data!.stream) {
      if (bytes.length + chunk.length > 2 * 1024 * 1024) {
        throw const FormatException('发布资料过大，请联系插件作者');
      }
      bytes.addAll(chunk);
    }
    final release = pluginMap(jsonDecode(utf8.decode(bytes)));
    final assets = release['assets'];
    if (release['tag_name'] != p[4] || assets is! List) {
      throw const FormatException('作者发布资料不匹配，请刷新插件资料');
    }
    final matches = assets
        .whereType<Map>()
        .where(
          (a) =>
              a['name'] == p[5] &&
              _sameReleaseUrl(a['browser_download_url'], original) &&
              a['size'] == expectedSize,
        )
        .toList();
    if (matches.length != 1) throw const FormatException('作者发布文件已变化，请刷新插件资料');
    final asset = matches.single;
    final id = asset['id'];
    final endpoint = Uri(
      scheme: 'https',
      host: 'api.github.com',
      pathSegments: ['repos', p[0], p[1], 'releases', 'assets', '$id'],
    ).toString();
    if (id is! int || id < 1 || asset['url'] != endpoint) {
      throw const FormatException('作者发布文件地址不匹配');
    }
    return _open(dio, endpoint, cancel, binary: true);
  }
}

bool _sameReleaseUrl(dynamic candidate, String original) {
  if (candidate is! String) return false;
  final a = Uri.tryParse(candidate), b = Uri.parse(original);
  if (a == null ||
      a.scheme != b.scheme ||
      a.host != b.host ||
      a.port != b.port ||
      a.userInfo.isNotEmpty ||
      a.query.isNotEmpty ||
      a.fragment.isNotEmpty ||
      a.pathSegments.length != b.pathSegments.length)
    return false;
  for (var i = 0; i < a.pathSegments.length; i++) {
    if (a.pathSegments[i] != b.pathSegments[i]) return false;
  }
  return true;
}

Future<Response<ResponseBody>> _open(
  Dio dio,
  String url,
  CancelToken cancel, {
  bool binary = false,
}) async {
  for (var redirect = 0; redirect < 6; redirect++) {
    if (!pluginHttpsUrl(url)) throw const FormatException('插件下载地址不安全');
    final response = await dio.get<ResponseBody>(
      url,
      cancelToken: cancel,
      options: Options(
        responseType: ResponseType.stream,
        followRedirects: false,
        headers: {
          'Accept': binary
              ? 'application/octet-stream'
              : 'application/vnd.github+json',
        },
        validateStatus: (s) =>
            s == 200 ||
            s == 301 ||
            s == 302 ||
            s == 303 ||
            s == 307 ||
            s == 308,
      ),
    );
    if (response.statusCode == 200 && response.data != null) return response;
    final location = response.headers.value('location');
    await response.data?.stream.drain<void>();
    if (location == null) throw const FormatException('插件下载跳转无效');
    url = Uri.parse(url).resolve(location).toString();
  }
  throw const FormatException('插件下载跳转次数过多');
}
