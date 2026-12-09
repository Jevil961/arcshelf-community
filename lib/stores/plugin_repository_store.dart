import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/apk_plugin_manifest.dart';
import '../services/arcshelf_plugin_repository.dart';
import '../services/plugin_repository.dart';
import '../services/github_public_file.dart';

class PluginRepositoryStore extends ChangeNotifier {
  PluginRepositoryStore({Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 12),
              receiveTimeout: const Duration(seconds: 20),
            ),
          );
  static final instance = PluginRepositoryStore();
  static const _secure = FlutterSecureStorage(aOptions: AndroidOptions());
  static const _stateKey = 'user_apk_repositories_v1';
  final Dio _dio;
  final List<UserPluginRepository> _repositories = [];
  List<UserPluginRepository> get repositories =>
      List.unmodifiable(_repositories);
  String hostPackage = '';
  bool checking = false;
  int _generation = 0;
  Future<void> _tail = Future.value();
  Future<T> _serial<T>(Future<T> Function() action) {
    final previous = _tail;
    final done = Completer<void>();
    _tail = done.future;
    return () async {
      await previous;
      try {
        return await action();
      } finally {
        done.complete();
      }
    }();
  }

  Future<void> start(String package) async {
    hostPackage = package;
    final prefs = await SharedPreferences.getInstance();
    final raw = jsonDecode(await _secure.read(key: _stateKey) ?? '[]') as List;
    for (final item in raw) {
      try {
        final state = pluginMap(item);
        final descriptor = PluginRepositoryDescriptor(
          state['url'] as String,
          pluginMap(state['descriptor']),
        );
        if (_repositories.any((r) => r.id == descriptor.id)) continue;
        final repo = UserPluginRepository(
          descriptor: descriptor,
          enabled: state['enabled'] != false,
          sequence: state['sequence'] as int,
          digest: state['digest'] as String?,
        );
        final cached = prefs.getString('apk_repo_${repo.id}');
        if (cached != null) {
          try {
            final data = pluginMap(jsonDecode(cached));
            final index = PluginRepositoryIndex(pluginMap(data['index']));
            if (index.sequence == repo.sequence &&
                index.digest == repo.digest &&
                await index.verify(
                  descriptor,
                  hostPackage,
                  floor: repo.sequence,
                  floorDigest: repo.digest,
                  requireFresh: false,
                )) {
              repo.index = index;
              repo.etag = data['etag'] as String?;
            }
          } catch (_) {
            repo.error = '仓库缓存未通过校验，请刷新';
          }
        }
        _repositories.add(repo);
      } catch (_) {
        /* Invalid or changed trust never enables a plugin. */
      }
    }
    notifyListeners();
  }

  /// The caller shows the publisher fingerprint before invoking add().
  Future<PluginRepositoryDescriptor> prepare(
    String input, {
    bool preferCached = false,
  }) async {
    final normalizedUrl = PluginRepositoryDescriptor.resolveInput(input);
    final url =
        normalizedUrl == arcShelfPluginRepositoryLegacyUrl &&
            (hostPackage == 'com.arcshelf.community' ||
                hostPackage == 'com.arcshelf.community.debug')
        ? arcShelfPluginRepositoryUrl
        : normalizedUrl;
    final cached = _repositories
        .where((r) => r.descriptor.url == url)
        .firstOrNull;
    if (preferCached && cached?.ready == true) return cached!.descriptor;
    final response = await _get(url);
    final decoded = jsonDecode(response.data!);
    if (decoded is List ||
        (decoded is Map &&
            (decoded.containsKey('extensionList') ||
                decoded.containsKey('index_v2')))) {
      throw const FormatException(
        '这是 Mihon／Komikku 仓库。当前宿主支持 ArcShelf API 1 插件，请添加 ArcShelf 仓库或导入对应 APK',
      );
    }
    final descriptor = PluginRepositoryDescriptor(url, pluginMap(decoded));
    if (url == arcShelfPluginRepositoryUrl &&
        descriptor.fingerprint != arcShelfPluginRepositoryFingerprint) {
      throw const FormatException('ArcShelf 仓库发布者公钥不匹配，请稍后重试或联系维护者');
    }
    if (!descriptor.indexes.containsKey(hostPackage)) {
      throw const FormatException('此仓库不支持当前 APP 版本');
    }
    final existing = _repositories
        .where((r) => r.id == descriptor.id)
        .firstOrNull;
    if (existing != null &&
        existing.descriptor.fingerprint != descriptor.fingerprint) {
      throw const FormatException('仓库公钥发生变化，请核对作者身份后重新添加');
    }
    return descriptor;
  }

  Future<PluginRepositoryIndex> inspect(
    PluginRepositoryDescriptor descriptor, {
    bool preferCached = false,
  }) async {
    final existing = byId(descriptor.id);
    if (existing != null &&
        existing.descriptor.fingerprint != descriptor.fingerprint) {
      throw const FormatException('仓库作者身份发生变化');
    }
    if (preferCached && existing?.ready == true) return existing!.index!;
    final url = descriptor.indexes[hostPackage];
    if (url == null) throw const FormatException('仓库不支持当前 APP');
    final response = await _get(url);
    final index = PluginRepositoryIndex(_decode(response.data!));
    if (!await index.verify(
      descriptor,
      hostPackage,
      floor: existing?.sequence ?? 0,
      floorDigest: existing?.digest,
    )) {
      throw const FormatException('作者仓库签名、版本或有效期未通过验证');
    }
    return index;
  }

  /// Persist the preview the user actually approved, verifying it again against
  /// the current sequence floor. No second download or stale preview bypass.
  Future<void> acceptPreview(
    PluginRepositoryDescriptor descriptor,
    PluginRepositoryIndex index,
  ) => _serial(() async {
    final existing = byId(descriptor.id);
    if (existing != null &&
        existing.descriptor.fingerprint != descriptor.fingerprint) {
      throw const FormatException('仓库作者身份发生变化');
    }
    if (existing != null && !existing.enabled)
      throw const FormatException('此作者仓库已停用，请在仓库管理中启用');
    if (existing == null && _repositories.length >= 16)
      throw const FormatException('最多添加 16 个仓库');
    final repo = UserPluginRepository(
      descriptor: descriptor,
      sequence: existing?.sequence ?? 0,
      digest: existing?.digest,
    );
    await _accept(repo, index, null);
    final position = existing == null
        ? _repositories.length
        : _repositories.indexOf(existing);
    if (existing == null) {
      _repositories.add(repo);
    } else {
      _repositories[position] = repo;
    }
    try {
      await _save();
    } catch (_) {
      if (existing == null) {
        _repositories.remove(repo);
      } else {
        _repositories[position] = existing;
      }
      rethrow;
    }
    _generation++;
    notifyListeners();
  });

  Future<void> add(PluginRepositoryDescriptor descriptor) => _serial(() async {
    if (_repositories.any((r) => r.id == descriptor.id)) {
      throw const FormatException('此仓库已经添加');
    }
    if (_repositories.length >= 16) {
      throw const FormatException('最多添加 16 个仓库');
    }
    final repo = UserPluginRepository(descriptor: descriptor);
    final response = await _get(descriptor.indexes[hostPackage]!);
    final next = PluginRepositoryIndex(_decode(response.data!));
    await _accept(repo, next, response.headers.value('etag'));
    _repositories.add(repo);
    try {
      await _save();
    } catch (_) {
      _repositories.remove(repo);
      rethrow;
    }
    _generation++;
    notifyListeners();
  });

  Future<void> setEnabled(String id, bool enabled) => _serial(() async {
    final repo = byId(id);
    if (repo == null) return;
    final old = repo.enabled;
    repo.enabled = enabled;
    try {
      await _save();
    } catch (_) {
      repo.enabled = old;
      rethrow;
    }
    _generation++;
    notifyListeners();
  });

  Future<void> remove(String id) => _serial(() async {
    final old = _repositories.toList();
    _repositories.removeWhere((r) => r.id == id);
    try {
      await _save();
    } catch (_) {
      _repositories.addAll(old.where((r) => !_repositories.contains(r)));
      rethrow;
    }
    _generation++;
    notifyListeners();
    await (await SharedPreferences.getInstance()).remove('apk_repo_$id');
  });

  UserPluginRepository? byId(String id) =>
      _repositories.where((r) => r.id == id).firstOrNull;
  MarketApkPlugin? fromRepository(String id, String package) =>
      byId(id)?.index?.plugins.where((p) => p.package == package).firstOrNull;
  UserPluginRepository? origin(MarketApkPlugin plugin) => _repositories
      .where((r) => r.ready && (r.index?.plugins.contains(plugin) ?? false))
      .firstOrNull;

  /// Ambiguous packages cannot take over another publisher's installation.
  List<MarketApkPlugin> get available {
    final values = <String, MarketApkPlugin>{};
    final conflicts = <String>{};
    for (final repo in _repositories.where((r) => r.ready)) {
      for (final plugin in repo.index!.plugins) {
        final old = values[plugin.package];
        if (old != null &&
            (old.certificate != plugin.certificate ||
                (old.versionCode == plugin.versionCode &&
                    old.sha256 != plugin.sha256))) {
          conflicts.add(plugin.package);
        } else if (old == null || old.versionCode < plugin.versionCode) {
          values[plugin.package] = plugin;
        }
      }
    }
    return values.values.where((p) => !conflicts.contains(p.package)).toList();
  }

  Future<void> refresh({bool force = true}) async {
    if (checking || _repositories.isEmpty) return;
    checking = true;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      // Sequential requests keep battery/network use bounded for a small list.
      for (final repo in _repositories.toList()) {
        if (!repo.enabled) continue;
        final checkedAt = prefs.getInt('apk_repo_checked_${repo.id}') ?? 0;
        final elapsed = DateTime.now().millisecondsSinceEpoch - checkedAt;
        if (!force &&
            repo.ready &&
            elapsed >= 0 &&
            elapsed < const Duration(hours: 6).inMilliseconds) {
          continue;
        }
        final generation = _generation;
        try {
          final response = await _get(
            repo.descriptor.indexes[hostPackage]!,
            etag: repo.index?.fresh == true ? repo.etag : null,
          );
          if (generation != _generation || byId(repo.id) != repo) continue;
          if (response.statusCode == 304) {
            if (!repo.ready || repo.etag == null) {
              throw const FormatException('仓库缓存已经过期');
            }
          } else {
            final next = PluginRepositoryIndex(_decode(response.data!));
            await _serial(() async {
              if (generation != _generation || byId(repo.id) != repo) return;
              final old = (repo.index, repo.sequence, repo.digest, repo.etag);
              await _accept(repo, next, response.headers.value('etag'));
              try {
                await _save();
              } catch (_) {
                repo.index = old.$1;
                repo.sequence = old.$2;
                repo.digest = old.$3;
                repo.etag = old.$4;
                rethrow;
              }
            });
          }
          repo.error = null;
          await prefs.setInt(
            'apk_repo_checked_${repo.id}',
            DateTime.now().millisecondsSinceEpoch,
          );
        } catch (e) {
          repo.error = e is FormatException ? e.message.toString() : '仓库暂时无法连接';
        }
      }
    } finally {
      checking = false;
      notifyListeners();
    }
  }

  Future<void> _accept(
    UserPluginRepository repo,
    PluginRepositoryIndex next,
    String? etag,
  ) async {
    if (!await next.verify(
      repo.descriptor,
      hostPackage,
      floor: repo.sequence,
      floorDigest: repo.digest,
    )) {
      throw const FormatException('仓库签名、版本或有效期未通过验证');
    }
    await (await SharedPreferences.getInstance()).setString(
      'apk_repo_${repo.id}',
      jsonEncode({'index': next.json, 'etag': etag}),
    );
    repo.index = next;
    repo.sequence = next.sequence;
    repo.digest = next.digest;
    repo.etag = etag;
  }

  Future<void> _save() => _secure.write(
    key: _stateKey,
    value: jsonEncode(_repositories.map((r) => r.state()).toList()),
  );

  Map<String, dynamic> _decode(String raw) {
    if (utf8.encode(raw).length > 2 * 1024 * 1024) {
      throw const FormatException('仓库索引超过 2 MB');
    }
    return pluginMap(jsonDecode(raw));
  }

  Future<Response<String>> _get(String url, {String? etag}) async {
    try {
      return await _getOnce(url, etag: etag);
    } on DioException catch (e) {
      final fallback = githubPublicFileFallback(url);
      if (fallback == null || e.type == DioExceptionType.badResponse) rethrow;
      return _getOnce(fallback, githubRaw: true);
    }
  }

  Future<Response<String>> _getOnce(
    String url, {
    String? etag,
    bool githubRaw = false,
  }) async {
    // No app/account credentials or cookies are ever attached to repository requests.
    for (var redirects = 0; redirects < 5; redirects++) {
      if (!pluginHttpsUrl(url)) {
        throw const FormatException('仓库地址必须是公开 HTTPS 地址');
      }
      final response = await _dio.get<ResponseBody>(
        url,
        options: Options(
          responseType: ResponseType.stream,
          followRedirects: false,
          headers: {
            if (etag != null) 'If-None-Match': etag,
            if (githubRaw) 'Accept': 'application/vnd.github.raw+json',
          },
          validateStatus: (s) =>
              s == 200 ||
              s == 304 ||
              s == 301 ||
              s == 302 ||
              s == 307 ||
              s == 308,
        ),
      );
      if (response.statusCode == 304) {
        await response.data?.stream.drain<void>();
        return Response(
          requestOptions: response.requestOptions,
          statusCode: 304,
          headers: response.headers,
        );
      }
      if (response.statusCode != 200) {
        await response.data?.stream.drain<void>();
        final location = response.headers.value('location');
        if (location == null) throw const FormatException('仓库跳转无效');
        url = Uri.parse(url).resolve(location).toString();
        continue;
      }
      final bytes = <int>[];
      await for (final chunk in response.data!.stream) {
        if (bytes.length + chunk.length > 2 * 1024 * 1024) {
          throw const FormatException('仓库索引超过 2 MB');
        }
        bytes.addAll(chunk);
      }
      return Response(
        requestOptions: response.requestOptions,
        statusCode: 200,
        data: utf8.decode(bytes),
        headers: response.headers,
      );
    }
    throw const FormatException('仓库跳转次数过多');
  }
}
