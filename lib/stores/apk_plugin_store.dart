import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as hashes;
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/crawler/crawler_engine.dart';
import '../core/crawler/providers/android_plugin_provider.dart';
import '../services/apk_plugin_manifest.dart';
import 'plugin_repository_store.dart';

class ApkPluginStore extends ChangeNotifier with WidgetsBindingObserver {
  ApkPluginStore._() : repositories = PluginRepositoryStore();
  @visibleForTesting
  ApkPluginStore.forTesting({
    required this.hostPackage,
    this.clientBuild = 999,
    PluginRepositoryStore? repositoryStore,
  }) : repositories = repositoryStore ?? PluginRepositoryStore(),
       _testPlatform = true;
  bool _testPlatform = false;
  static final instance = ApkPluginStore._();
  final PluginRepositoryStore repositories;
  static const _channel = MethodChannel('arcshelf/source_plugins');
  static const _secure = FlutterSecureStorage(aOptions: AndroidOptions());
  static const _trustKey = 'apk_plugin_trust_v1';
  static const _disabledKey = 'apk_plugin_disabled_v1';
  final _trust = <String, Map<String, dynamic>>{};
  final _disabled = <String>{};
  List<InstalledApkPlugin> installed = [];
  String? error;
  bool checking = false;
  int clientBuild = 0;
  String hostPackage = '';
  final progress = <String, double>{};
  final _downloads = <String, CancelToken>{};
  final _activationAfterInstall = <String, String>{};
  bool _activating = false;
  VoidCallback? onApplied;
  Future<void>? _starting;
  Future<void> _scanQueue = Future.value();
  bool get supported =>
      _testPlatform ||
      (!kIsWeb && defaultTargetPlatform == TargetPlatform.android);
  bool enabled(String package) => !_disabled.contains(package);
  List<MarketApkPlugin> get available => repositories.available;
  MarketApkPlugin? entry(String package) {
    final origin = _trust[package]?['repository'];
    if (origin is String) return repositories.fromRepository(origin, package);
    for (final p in repositories.available) {
      if (p.package == package) {
        final pin = _trust[package];
        // A repository which happens to reuse a local developer's package
        // name has no authority over that developer's certificate.
        if (pin != null && pin['certificate'] != p.certificate) {
          continue;
        }
        return p;
      }
    }
    return null;
  }

  bool trusted(InstalledApkPlugin plugin) {
    final e = entry(plugin.package);
    if (e != null && e.status != 'ready') return false;
    final pin = _trust[plugin.package];
    if (pin == null ||
        pin['certificate'] != plugin.certificate ||
        pin['sha256'] != plugin.sha256 ||
        (pin['version'] as int) != plugin.versionCode) {
      return false;
    }
    final repositoryId = pin['repository'];
    if (repositoryId is String) {
      final repo = repositories.byId(repositoryId);
      if (repo?.ready != true ||
          e?.status != 'ready' ||
          e!.certificate != plugin.certificate ||
          e.versionCode < plugin.versionCode) {
        return false;
      }
    }
    return true;
  }

  bool usable(InstalledApkPlugin plugin) =>
      enabled(plugin.package) &&
      !plugin.stopped &&
      trusted(plugin) &&
      plugin.descriptor.minHostBuild <= clientBuild;

  Future<void> start() {
    return _starting ??= _start();
  }

  Future<void> _start() async {
    if (!supported) return;
    WidgetsBinding.instance.addObserver(this);
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'installedChanged') {
        await scan();
      }
    });
    try {
      final info = await PackageInfo.fromPlatform();
      clientBuild = int.tryParse(info.buildNumber) ?? 0;
      hostPackage = info.packageName.replaceFirst(RegExp(r'\.debug$'), '');
      final prefs = await SharedPreferences.getInstance();
      _disabled.addAll(prefs.getStringList(_disabledKey) ?? []);
      try {
        final raw =
            jsonDecode(await _secure.read(key: _trustKey) ?? '{}') as Map;
        for (final e in raw.entries) {
          _trust[e.key.toString()] = pluginMap(e.value);
        }
      } catch (_) {
        _trust.clear();
      }
      await scan();
      await repositories.start(hostPackage);
      repositories.addListener(_repositoriesChanged);
      _apply();
      unawaited(refresh(force: false));
    } catch (_) {
      error = '插件初始化失败，可在插件市场重新刷新';
      notifyListeners();
    }
  }

  void _repositoriesChanged() {
    _apply();
    notifyListeners();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(scan());
    }
  }

  Future<void> scan() {
    if (!supported) return Future.value();
    final next = _scanQueue.catchError((Object _) {}).then((_) async {
      final raw = await _channel.invokeListMethod<dynamic>('scan') ?? [];
      final plugins = <InstalledApkPlugin>[];
      for (final value in raw) {
        try {
          plugins.add(InstalledApkPlugin.fromJson(pluginMap(value)));
        } catch (_) {
          /* Unsupported SDK is never executed. */
        }
      }
      installed = plugins;
      var changed = false;
      for (final p in plugins) {
        final e = entry(p.package);
        final pin = _trust[p.package];
        final origin = e == null ? null : repositories.origin(e);
        final ready = origin?.ready == true;
        final localTrust =
            pin != null &&
            pin['repository'] == null &&
            _activationAfterInstall[p.package] != p.sha256;
        if (!localTrust &&
            ready &&
            e?.status == 'ready' &&
            e!.matches(p) &&
            (pin == null ||
                (pin['certificate'] == p.certificate &&
                    (pin['version'] as int) <= p.versionCode))) {
          final nextPin = {
            'certificate': p.certificate,
            'sha256': p.sha256,
            'version': p.versionCode,
            if (origin != null) 'repository': origin.id,
          };
          if (canonicalPluginJson(pin) != canonicalPluginJson(nextPin)) {
            _trust[p.package] = nextPin;
            changed = true;
          }
        }
      }
      if (changed) await _saveTrust();
      _apply();
      notifyListeners();
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        unawaited(_activatePending());
      }
    });
    _scanQueue = next;
    return next;
  }

  Future<void> refresh({bool force = true}) async {
    if (checking || !supported) return;
    checking = true;
    error = null;
    notifyListeners();
    try {
      if (repositories.repositories.isNotEmpty) {
        await repositories.refresh(force: force);
        final errors = repositories.repositories
            .where((r) => r.error != null)
            .toList();
        if (errors.isNotEmpty) error = '${errors.length} 个仓库未更新，可在仓库管理查看原因';
      }
      await scan();
    } catch (e) {
      error = e is FormatException ? e.message : '暂时无法连接插件市场，请联网后重试';
      _apply();
    } finally {
      checking = false;
      notifyListeners();
    }
  }

  void _apply() {
    AndroidPluginProvider.authorization = (definition) => installed.any(
      (p) =>
          p.package == definition.config['package'] &&
          p.versionCode == definition.config['plugin_version'] &&
          p.sha256 == definition.config['plugin_sha256'] &&
          usable(p),
    );
    CrawlerEngine.instance.applyApkPlugins([
      for (final p in installed)
        if (usable(p)) ...p.definitions(),
    ]);
    onApplied?.call();
  }

  Future<void> _saveTrust() =>
      _secure.write(key: _trustKey, value: jsonEncode(_trust));
  Future<void> setEnabled(String package, bool value) async {
    if (value) {
      for (final p in installed) {
        if (p.package == package && p.stopped) await activate(p);
      }
    }
    if (value) {
      _disabled.remove(package);
    } else {
      _disabled.add(package);
    }
    await (await SharedPreferences.getInstance()).setStringList(
      _disabledKey,
      _disabled.toList(),
    );
    _apply();
    notifyListeners();
  }

  Future<InstalledApkPlugin?> pick() async {
    final raw = await _channel.invokeMethod<dynamic>('pick');
    return raw == null ? null : InstalledApkPlugin.fromJson(pluginMap(raw));
  }

  Future<void> trustLocal(InstalledApkPlugin plugin) async {
    final revoked = entry(plugin.package);
    if (revoked != null && revoked.status != 'ready') {
      throw StateError('此插件已撤销，不能启用');
    }
    final pin = _trust[plugin.package];
    if (pin != null &&
        (pin['certificate'] != plugin.certificate ||
            (pin['version'] as int) > plugin.versionCode)) {
      throw StateError('插件签名改变或版本降级，已拒绝信任');
    }
    _trust[plugin.package] = {
      'certificate': plugin.certificate,
      'sha256': plugin.sha256,
      'version': plugin.versionCode,
    };
    await _saveTrust();
    _apply();
    notifyListeners();
  }

  Future<void> installFile(InstalledApkPlugin plugin) async {
    if (plugin.descriptor.minHostBuild > clientBuild) {
      throw StateError('请先升级 ArcShelf 后再安装此插件');
    }
    _activationAfterInstall[plugin.package] = plugin.sha256;
    await _channel.invokeMethod<dynamic>('install', {
      'path': plugin.path,
      'package': plugin.package,
      'certificate': plugin.certificate,
      'sha256': plugin.sha256,
      'version': plugin.versionCode,
    });
  }

  Future<void> activate(InstalledApkPlugin plugin) async {
    if (!trusted(plugin)) throw StateError('请先验证插件作者');
    final ok = await _channel.invokeMethod<bool>('activate', {
      'package': plugin.package,
      'certificate': plugin.certificate,
      'sha256': plugin.sha256,
    });
    if (ok != true) throw StateError('插件激活未完成，请重试');
    await scan();
  }

  Future<void> _activatePending() async {
    if (_activating) return;
    _activating = true;
    try {
      for (final p in installed.toList()) {
        if (_activationAfterInstall[p.package] != p.sha256 || !trusted(p)) {
          continue;
        }
        _activationAfterInstall.remove(p.package);
        if (p.stopped) await activate(p);
      }
    } catch (_) {
      error = '插件已安装，可在「已安装」中点击激活';
      notifyListeners();
    } finally {
      _activating = false;
    }
  }

  void cancelDownload(String package) => _downloads[package]?.cancel('用户取消');
  bool _freshEntry(MarketApkPlugin plugin) =>
      repositories.origin(plugin)?.ready == true;
  Future<void> installFromMarket(MarketApkPlugin plugin) async {
    if (_downloads.containsKey(plugin.package)) return;

    if (!_freshEntry(plugin) ||
        plugin.status != 'ready' ||
        entry(plugin.package) != plugin) {
      throw StateError('请先刷新插件市场');
    }
    if (plugin.descriptor.minHostBuild > clientBuild) {
      throw StateError('请先升级 ArcShelf');
    }
    final pin = _trust[plugin.package];
    if (pin != null &&
        (pin['certificate'] != plugin.certificate ||
            (pin['version'] as int) > plugin.versionCode)) {
      throw StateError('插件作者证书发生变化或版本回退，已拒绝安装');
    }
    final cancel = CancelToken();
    _downloads[plugin.package] = cancel;
    progress[plugin.package] = 0;
    notifyListeners();
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 12),
        receiveTimeout: const Duration(seconds: 30),
      ),
    );
    File? file;
    try {
      final directory = await _channel.invokeMethod<String>('cacheDirectory');
      if (directory == null) throw StateError('插件缓存不可用');
      file = File('$directory/${plugin.sha256}.apk');
      var url = plugin.url;
      Response<ResponseBody>? response;
      for (var redirect = 0; redirect < 6; redirect++) {
        if (!pluginHttpsUrl(url)) throw StateError('插件下载地址不安全');
        response = await dio.get<ResponseBody>(
          url,
          cancelToken: cancel,
          options: Options(
            responseType: ResponseType.stream,
            followRedirects: false,
            validateStatus: (s) => s != null && s >= 200 && s < 400,
          ),
        );
        if (response.statusCode == 200) break;
        final location = response.headers.value('location');
        await response.data?.stream.drain<void>();
        if (location == null) throw StateError('插件下载跳转无效');
        url = Uri.parse(url).resolve(location).toString();
      }
      if (response?.statusCode != 200 || response?.data == null) {
        throw StateError('插件下载失败');
      }
      final advertised = int.tryParse(
        response!.headers.value('content-length') ?? '',
      );
      if (advertised != null && advertised != plugin.size) {
        throw StateError('插件下载大小不匹配');
      }
      var count = 0;
      var lastTick = DateTime.now();
      final sink = file.openWrite();
      try {
        await for (final chunk in response.data!.stream) {
          count += chunk.length;
          if (cancel.isCancelled || count > plugin.size) {
            throw StateError('插件下载已取消或内容过大');
          }
          sink.add(chunk);
          if (DateTime.now().difference(lastTick).inMilliseconds > 150) {
            progress[plugin.package] = count / plugin.size;
            lastTick = DateTime.now();
            notifyListeners();
          }
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      if (count != plugin.size ||
          (await hashes.sha256.bind(file.openRead()).first).toString() !=
              plugin.sha256) {
        throw StateError('插件 APK 的大小或 SHA-256 不匹配');
      }
      final inspected = InstalledApkPlugin.fromJson(
        pluginMap(
          await _channel.invokeMethod<dynamic>('inspect', {'path': file.path}),
        ),
      );
      if (!plugin.matches(inspected)) throw StateError('插件签名或接口声明不匹配');

      if (entry(plugin.package) != plugin || !_freshEntry(plugin)) {
        throw StateError('插件市场已变化，请重试');
      }
      await installFile(inspected);
    } catch (_) {
      if (file != null && await file.exists()) await file.delete();
      rethrow;
    } finally {
      dio.close(force: true);
      _downloads.remove(plugin.package);
      progress.remove(plugin.package);
      notifyListeners();
    }
  }

  Future<void> uninstall(String package) async {
    await _channel.invokeMethod<dynamic>('uninstall', {'package': package});
    // Only PACKAGE_REMOVED/resume scanning removes the provider. A cancelled
    // Android uninstall dialog must leave reading and downloads intact.
  }
}
