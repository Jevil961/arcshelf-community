import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'apk_plugin_manifest.dart';
import 'github_public_file.dart';

const pluginDiscoveryTopic = 'arcshelf-plugin';
const pluginDiscoveryGuide =
    'https://github.com/Jevil961/arcshelf-extensions/blob/main/docs/marketplace.md';

class DiscoveryProject {
  DiscoveryProject.fromJson(Map<String, dynamic> json)
    : fullName = json['full_name'] as String,
      branch = json['default_branch'] as String,
      stars = json['stargazers_count'] as int,
      updatedAt = DateTime.parse(json['pushed_at'] as String) {
    if (!RegExp(r'^[A-Za-z0-9][A-Za-z0-9-]{0,38}/[A-Za-z0-9_.-]{1,100}$')
            .hasMatch(fullName) ||
        fullName.split('/').last == '.' ||
        fullName.split('/').last == '..' ||
        branch.isEmpty ||
        branch.length > 200 ||
        stars < 0 ||
        json['fork'] != false ||
        json['archived'] != false ||
        json['private'] != false ||
        !(json['topics'] is List &&
            (json['topics'] as List).contains(pluginDiscoveryTopic))) {
      throw const FormatException('仓库没有声明公开的 ArcShelf 插件');
    }
  }
  final String fullName, branch;
  final int stars;
  final DateTime updatedAt;
  String get homepage => 'https://github.com/$fullName';
  String get manifestUrl => Uri(
    scheme: 'https',
    host: 'raw.githubusercontent.com',
    pathSegments: [...fullName.split('/'), branch, 'arcshelf-plugin.json'],
  ).toString();

  String get manifestV2Url => manifestUrl.replaceFirst(
    'arcshelf-plugin.json',
    'arcshelf-plugin.v2.json',
  );

  bool ownsUrl(String raw) {
    final url = Uri.tryParse(raw);
    if (!pluginHttpsUrl(raw) ||
        url == null ||
        url.fragment.isNotEmpty ||
        url.query.isNotEmpty ||
        url.pathSegments.length < 4) {
      return false;
    }
    if (url.pathSegments.any(
      (s) => s == '.' || s == '..' || s.contains('/') || s.contains('\\'),
    )) {
      return false;
    }
    final parts = fullName.toLowerCase().split('/');
    if (url.pathSegments.take(2).join('/').toLowerCase() != parts.join('/')) {
      return false;
    }
    return url.host == 'raw.githubusercontent.com' ||
        (url.host == 'github.com' &&
            url.pathSegments.length >= 6 &&
            url.pathSegments[2] == 'releases' &&
            url.pathSegments[3] == 'download');
  }
}

class DiscoveredPlugin {
  DiscoveredPlugin(this.project, this.json, {int marketVersion = 1}) {
    for (final field in [
      'id',
      'kind',
      'name',
      'summary',
      'description',
      'author',
      'version_name',
      'license',
    ]) {
      if (json[field] is! String || (json[field] as String).trim().isEmpty) {
        throw const FormatException('插件展示资料不完整');
      }
    }
    if (!RegExp(r'^[a-z][a-z0-9_-]{0,63}$').hasMatch(id) ||
        !const {'apk', 'json', 'theme', 'feature'}.contains(kind) ||
        ((kind == 'theme' || kind == 'feature') && marketVersion != 2) ||
        name.length > 80 ||
        summary.length > 160 ||
        description.length > 12000 ||
        author.length > 80 ||
        versionName.length > 40 ||
        license.length > 100 ||
        json['version_code'] is! int ||
        versionCode < 1 ||
        json['min_host_build'] is! int ||
        minHostBuild < 1 ||
        ((kind == 'theme' || kind == 'feature')
            ? (json.containsKey('content_types') &&
                  (json['content_types'] is! List || types.isNotEmpty))
            : (json['content_types'] is! List ||
                  types.isEmpty ||
                  types.length > 2 ||
                  !types.every(const {'comic', 'novel'}.contains))) ||
        json['screenshots'] is! List ||
        screenshots.length > 4 ||
        !screenshots.every(project.ownsUrl)) {
      throw const FormatException('插件展示资料格式无效');
    }
    if (marketVersion == 2) {
      final allowed = kind == 'feature'
          ? const {'feature_actions'}
          : kind == 'theme'
          ? const {'app_theme', 'reader_theme', 'interface_layout'}
          : const {'content_source'};
      if (json['category'] !=
              (kind == 'feature'
                  ? 'tools'
                  : kind == 'theme'
                  ? 'appearance'
                  : 'content') ||
          json['capabilities'] is! List ||
          capabilities.isEmpty ||
          capabilities.toSet().length != capabilities.length ||
          !capabilities.every(allowed.contains) ||
          (kind == 'theme' && !capabilities.contains('app_theme'))) {
        throw const FormatException('扩展类别或能力不兼容');
      }
    }
    if (platforms.isEmpty ||
        platforms.toSet().length != platforms.length ||
        !platforms.every(const {'android', 'ios'}.contains) ||
        (kind == 'apk' || kind == 'feature') &&
            (platforms.length != 1 || platforms.single != 'android')) {
      throw const FormatException('插件目标平台无效');
    }
    icon = pluginIconBytes(json);
    if (kind == 'apk') {
      if (!RegExp(r'^[a-z][a-z0-9_]*(?:\.[a-z][a-z0-9_]*){2,12}$')
              .hasMatch(package) ||
          !project.ownsUrl(repositoryUrl) ||
          Uri.parse(repositoryUrl).host != 'raw.githubusercontent.com') {
        throw const FormatException('APK 必须关联作者自己的签名仓库');
      }
    } else if (kind == 'feature') {
      if (!featurePackageName(package) ||
          !project.ownsUrl(downloadUrl) ||
          !RegExp(r'^[0-9a-f]{64}$').hasMatch(fileHash) ||
          !RegExp(r'^[0-9a-f]{64}$')
              .hasMatch(json['certificate_sha256']?.toString() ?? '') ||
          json['file_size'] is! int ||
          fileSize < 1 ||
          fileSize > 96 * 1024 * 1024) {
        throw const FormatException('功能 APK 地址或签名声明无效');
      }
    } else if (!project.ownsUrl(downloadUrl) ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(fileHash) ||
        json['file_size'] is! int ||
        fileSize < 1 ||
        fileSize > (kind == 'theme' ? 512 * 1024 : 8 * 1024 * 1024)) {
      throw const FormatException('JSON 文件地址或完整性信息无效');
    }
  }
  final DiscoveryProject project;
  final Map<String, dynamic> json;
  late final Uint8List? icon;
  String get id => json['id'] as String;
  String get identity => '${project.fullName.toLowerCase()}#$id';
  String get kind => json['kind'] as String;
  String get name => json['name'] as String;
  String get summary => json['summary'] as String;
  String get description => json['description'] as String;
  String get author => json['author'] as String;
  String get license => json['license'] as String;
  String get versionName => json['version_name'] as String;
  int get versionCode => json['version_code'] as int;
  int get minHostBuild => json['min_host_build'] as int;
  List<String> get platforms =>
      (json['platforms'] as List? ??
              ((kind == 'apk' || kind == 'feature')
                  ? const ['android']
                  : const ['android', 'ios']))
          .cast<String>();
  List<String> get types =>
      (json['content_types'] as List? ?? const []).cast<String>();
  String get category => json['category'] as String? ?? 'content';
  List<String> get capabilities =>
      (json['capabilities'] as List? ?? const ['content_source'])
          .cast<String>();
  List<String> get screenshots => (json['screenshots'] as List).cast<String>();
  String get package => json['package_name']?.toString() ?? '';
  String get repositoryUrl => json['repository_url']?.toString() ?? '';
  String get downloadUrl => json['download_url']?.toString() ?? '';
  String get fileHash => json['file_sha256']?.toString() ?? '';
  int get fileSize => json['file_size'] as int? ?? 0;
}

bool featurePackageName(String value) =>
    RegExp(r'^[a-z][a-z0-9_]*(?:\.[a-z][a-z0-9_]*){2,12}$').hasMatch(value);

class _DiscoveryHttpException extends FormatException {
  const _DiscoveryHttpException(this.status, String message) : super(message);
  final int? status;
}

class _DiscoveryNetworkException extends FormatException {
  const _DiscoveryNetworkException() : super('暂时无法连接 GitHub，请检查网络后重试');
}

class DiscoveryPageResult {
  DiscoveryPageResult(
    this.plugins,
    this.hasMore,
    this.skipped,
    this.stale, {
    this.incomplete = false,
  });
  final List<DiscoveredPlugin> plugins;
  final bool hasMore, stale, incomplete;
  final int skipped;
}

/// Discovery is untrusted, public metadata. It never subscribes, installs or
/// executes anything. APK installation still uses the existing signed indexes.
class PluginDiscoveryClient {
  PluginDiscoveryClient({Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 15),
            ),
          );
  final Dio _dio;
  final Map<String, DateTime> _legacyRepositories = {};
  static const pageSize = 10;
  static int _cacheEpoch = 0;
  static const cachePrefix = 'plugin_discovery_';
  static Future<void> clearMetadataCache() async {
    _cacheEpoch++;
    final prefs = await SharedPreferences.getInstance();
    var failed = false;
    for (final key
        in prefs.getKeys().where((k) => k.startsWith(cachePrefix)).toList()) {
      try {
        if (!await prefs.remove(key)) failed = true;
      } catch (_) {
        failed = true;
      }
    }
    if (failed) throw StateError('部分插件市场缓存清理失败，请重试');
  }

  static const _ttl = Duration(minutes: 10);
  static const _hosts = {
    'api.github.com',
    'raw.githubusercontent.com',
    'github.com',
    'release-assets.githubusercontent.com',
    'objects.githubusercontent.com',
  };

  Future<(Uint8List, bool)> _read(
    String url, {
    int limit = 1024 * 1024,
    bool cache = true,
    bool force = false,
    int? epoch,
  }) async {
    final startedEpoch = epoch ?? _cacheEpoch;
    final prefs = cache ? await SharedPreferences.getInstance() : null;
    final key = 'plugin_discovery_${sha256.convert(utf8.encode(url))}';
    String? cached;
    String? etag;
    var checkedAt = 0;
    try {
      final entry = pluginMap(jsonDecode(prefs?.getString(key) ?? '{}'));
      cached = entry['body'] as String?;
      etag = entry['etag'] as String?;
      checkedAt = entry['at'] as int? ?? 0;
      if (cached != null && utf8.encode(cached).length > limit) cached = null;
    } catch (_) {
      cached = null;
    }
    final elapsed = DateTime.now().millisecondsSinceEpoch - checkedAt;
    if (!force &&
        cached != null &&
        elapsed >= 0 &&
        elapsed < _ttl.inMilliseconds) {
      return (Uint8List.fromList(utf8.encode(cached)), false);
    }
    final initial = url;
    try {
      for (var hop = 0; hop < 6; hop++) {
        final uri = Uri.parse(url);
        if (!pluginHttpsUrl(url) || !_hosts.contains(uri.host)) {
          throw const FormatException('市场仅从 GitHub 公开地址读取文件');
        }
        final response = await _dio.get<ResponseBody>(
          url,
          options: Options(
            responseType: ResponseType.stream,
            followRedirects: false,
            headers: {
              'Accept': Uri.parse(url).pathSegments.contains('contents')
                  ? 'application/vnd.github.raw+json'
                  : 'application/vnd.github+json',
              if (url == initial && cached != null && etag != null)
                'If-None-Match': etag,
            },
            validateStatus: (s) => s != null && s >= 200 && s < 500,
          ),
        );
        final body = response.data;
        final status = response.statusCode;
        if (status == 304) {
          await body?.stream.drain<void>();
          if (cached == null) throw const FormatException('市场缓存不可用，请重试');
          if (startedEpoch == _cacheEpoch) {
            await prefs?.setString(
              key,
              jsonEncode({
                'body': cached,
                'etag': etag,
                'at': DateTime.now().millisecondsSinceEpoch,
              }),
            );
          }
          return (Uint8List.fromList(utf8.encode(cached)), false);
        }
        if (const {301, 302, 303, 307, 308}.contains(status)) {
          await body?.stream.drain<void>();
          final location = response.headers.value('location');
          if (location == null) throw const FormatException('文件跳转无效');
          url = uri.resolve(location).toString();
          continue;
        }
        if (status != 200 || body == null) {
          await body?.stream.drain<void>();
          throw _DiscoveryHttpException(
            status,
            status == 403 || status == 429
                ? 'GitHub 暂时限制访问频率，请稍后刷新'
                : '文件暂时无法读取（HTTP $status）',
          );
        }
        final advertised = int.tryParse(
          response.headers.value('content-length') ?? '',
        );
        if (advertised != null && advertised > limit) {
          await body.stream.drain<void>();
          throw const FormatException('文件超过允许大小');
        }
        final builder = BytesBuilder();
        await for (final chunk in body.stream) {
          if (builder.length + chunk.length > limit) {
            throw const FormatException('文件超过允许大小');
          }
          builder.add(chunk);
        }
        final bytes = builder.takeBytes();
        if (prefs != null && startedEpoch == _cacheEpoch) {
          final text = utf8.decode(bytes);
          // Bound the persistent discovery cache, including old search queries.
          final keys = prefs
              .getKeys()
              .where((k) => k.startsWith('plugin_discovery_'))
              .toList();
          var budget = keys.fold<int>(
            bytes.length,
            (sum, k) => sum + utf8.encode(prefs.getString(k) ?? '').length,
          );
          while (keys.isNotEmpty &&
              (keys.length >= 32 || budget > 6 * 1024 * 1024)) {
            final oldest = keys.removeAt(0);
            budget -= utf8.encode(prefs.getString(oldest) ?? '').length;
            await prefs.remove(oldest);
          }
          await prefs.setString(
            key,
            jsonEncode({
              'body': text,
              'etag': response.headers.value('etag'),
              'at': DateTime.now().millisecondsSinceEpoch,
            }),
          );
        }
        return (bytes, false);
      }
      throw const FormatException('文件跳转次数过多');
    } on DioException catch (e) {
      final fallback = githubPublicFileFallback(initial);
      if (fallback != null && e.type != DioExceptionType.badResponse) {
        try {
          return await _read(
            fallback,
            limit: limit,
            cache: cache,
            force: force,
            epoch: startedEpoch,
          );
        } on DioException {
          /* Keep a bounded offline fallback. */
        } on FormatException {
          /* Keep a bounded offline fallback. */
        }
      }
      if (cached != null) {
        return (Uint8List.fromList(utf8.encode(cached)), true);
      }
      throw const _DiscoveryNetworkException();
    } on FormatException {
      if (cached != null) {
        return (Uint8List.fromList(utf8.encode(cached)), true);
      }
      rethrow;
    }
  }

  Future<DiscoveryPageResult> discover({
    int page = 1,
    String sort = 'updated',
    String query = '',
    bool force = false,
  }) async {
    if (page < 1 || page > 100 || !const {'updated', 'stars'}.contains(sort)) {
      throw const FormatException('市场分页参数无效');
    }
    final words = query
        .replaceAll(RegExp(r'[^\p{L}\p{N}\s_.-]', unicode: true), ' ')
        .trim()
        .split(RegExp(r'\s+'))
        .take(6)
        .join(' ');
    final keyword = words.length > 60 ? words.substring(0, 60) : words;
    final search = Uri.https('api.github.com', '/search/repositories', {
      'q': 'topic:$pluginDiscoveryTopic archived:false fork:false $keyword'
          .trim(),
      'sort': sort,
      'order': 'desc',
      'per_page': '$pageSize',
      'page': '$page',
    });
    final (bytes, old) = await _read(search.toString(), force: force);
    final data = pluginMap(jsonDecode(utf8.decode(bytes)));
    if (data['items'] is! List || data['total_count'] is! int) {
      throw const FormatException('GitHub 返回的市场列表无效');
    }
    final rows = (data['items'] as List).take(pageSize).toList();
    final found = <DiscoveredPlugin>[];
    var skipped = 0, stale = old;
    // Three bounded reads at a time; never execute a repository's scripts.
    for (var i = 0; i < rows.length; i += 3) {
      final results = await Future.wait(
        rows.skip(i).take(3).map((row) async {
          try {
            final project = DiscoveryProject.fromJson(pluginMap(row));
            (Uint8List, bool) document;
            var marketVersion = 2;
            final legacyAt = _legacyRepositories[project.fullName];
            if (!force &&
                legacyAt != null &&
                DateTime.now().difference(legacyAt) < _ttl) {
              marketVersion = 1;
              document = await _read(project.manifestUrl, force: force);
            } else {
              try {
                document = await _read(project.manifestV2Url, force: force);
                _legacyRepositories.remove(project.fullName);
              } on _DiscoveryHttpException catch (error) {
                if (error.status != 404) rethrow;
                if (_legacyRepositories.length >= 1000)
                  _legacyRepositories.clear();
                _legacyRepositories[project.fullName] = DateTime.now();
                marketVersion = 1;
                document = await _read(project.manifestUrl, force: force);
              } on _DiscoveryNetworkException {
                marketVersion = 1;
                document = await _read(project.manifestUrl, force: force);
              }
            }
            final (manifest, cached) = document;
            final json = pluginMap(jsonDecode(utf8.decode(manifest)));
            if (json['market_version'] != marketVersion ||
                json['plugins'] is! List ||
                (json['plugins'] as List).isEmpty ||
                (json['plugins'] as List).length > 16) {
              throw const FormatException('市场描述不兼容');
            }
            final plugins = (json['plugins'] as List)
                .map(pluginMap)
                .where(
                  (p) => const {
                    'apk',
                    'json',
                    'theme',
                    'feature',
                  }.contains(p['kind']),
                )
                .map(
                  (p) => DiscoveredPlugin(
                    project,
                    p,
                    marketVersion: marketVersion,
                  ),
                )
                .toList();
            if (plugins.map((p) => p.id).toSet().length != plugins.length) {
              throw const FormatException('插件标识重复');
            }
            return (plugins, cached);
          } catch (_) {
            return null;
          }
        }),
      );
      for (final result in results) {
        if (result == null) {
          skipped++;
        } else {
          found.addAll(result.$1);
          stale = stale || result.$2;
        }
      }
    }
    return DiscoveryPageResult(
      found,
      page * pageSize < (data['total_count'] as int).clamp(0, 1000),
      skipped,
      stale,
      incomplete: data['incomplete_results'] == true,
    );
  }

  Future<String> jsonText(DiscoveredPlugin plugin) async {
    if (!const {'json', 'theme'}.contains(plugin.kind)) {
      throw const FormatException('不是 JSON 或主题扩展');
    }
    final (bytes, _) = await _read(
      plugin.downloadUrl,
      limit: plugin.fileSize,
      cache: false,
    );
    if (bytes.length != plugin.fileSize ||
        sha256.convert(bytes).toString() != plugin.fileHash) {
      throw const FormatException('插件文件已变化或下载不完整，请刷新市场');
    }
    return utf8.decode(bytes);
  }

  Future<Uint8List> uiPackageBytes(DiscoveredPlugin plugin) async {
    if (plugin.kind != 'theme') throw const FormatException('不是界面包');
    final (bytes, _) = await _read(
      plugin.downloadUrl,
      limit: plugin.fileSize,
      cache: false,
    );
    if (bytes.length != plugin.fileSize ||
        sha256.convert(bytes).toString() != plugin.fileHash)
      throw const FormatException('界面包已变化或下载不完整，请刷新市场');
    return bytes;
  }

  Future<Uint8List> screenshot(DiscoveredPlugin plugin, String url) async {
    if (!plugin.screenshots.contains(url) || !plugin.project.ownsUrl(url)) {
      throw const FormatException('截图地址无效');
    }
    final (bytes, _) = await _read(url, limit: 2 * 1024 * 1024, cache: false);
    final png =
        bytes.length > 8 && bytes[0] == 137 && bytes[1] == 80 && bytes[2] == 78;
    final jpeg = bytes.length > 3 && bytes[0] == 255 && bytes[1] == 216;
    if (!png && !jpeg) throw const FormatException('截图需要 PNG 或 JPEG');
    return bytes;
  }
}
