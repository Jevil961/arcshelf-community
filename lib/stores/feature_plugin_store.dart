import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/feature_plugin.dart';
import '../services/apk_plugin_manifest.dart';
import '../services/feature_notes.dart';
import '../services/plugin_download.dart';

class FeatureTask {
  FeatureTask(
    this.id,
    this.plugin,
    this.action,
    this.parameters,
    this.context,
    this.input,
  );
  final String id;
  final FeaturePlugin plugin;
  final FeatureAction action;
  final Map<String, dynamic> parameters, context;
  FeatureInput? input;
  String? inputLease;
  DateTime? deadline;
  String state = 'queued', message = '等待执行';
  String? remoteId;
  double progress = 0;
  FeatureResult? result;
  bool get terminal =>
      const {'completed', 'failed', 'cancelled'}.contains(state);
}

/// Feature APKs never load into the host process. Grants are bound to exact bytes.
class FeaturePluginStore extends ChangeNotifier with WidgetsBindingObserver {
  FeaturePluginStore._();
  static final instance = FeaturePluginStore._();
  static const channel = MethodChannel('arcshelf/feature_plugins');
  static const _secure = FlutterSecureStorage();
  static const _key = 'feature_trust_v1';
  final _trust = <String, Map<String, dynamic>>{};
  final _disabled = <String>{};
  List<FeaturePlugin> installed = [];
  final List<FeatureTask> tasks = [];
  int clientBuild = 0, _serial = 0, _running = 0;
  String? error;
  bool scanning = false;
  Future<void>? _starting;
  Future<void> _writes = Future.value();
  Future<void> _scans = Future.value();
  final downloads = <String, double>{};
  final _downloadTokens = <String, CancelToken>{};
  bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  bool trusted(FeaturePlugin p) =>
      canonicalPluginJson(_trust[p.package]?['identity']) ==
      canonicalPluginJson(p.identity);
  bool enabled(FeaturePlugin p) => !_disabled.contains(p.package);
  bool usable(FeaturePlugin p) =>
      trusted(p) && enabled(p) && !p.stopped && p.minHostBuild <= clientBuild;
  bool granted(FeaturePlugin p, FeatureAction a) =>
      trusted(p) &&
      (_trust[p.package]?['grants'] as List? ?? const []).contains(a.id);
  FeaturePlugin? find(String package) {
    for (final p in installed) {
      if (p.package == package) return p;
    }
    return null;
  }

  Future<void> start() => _starting ??= _start();
  Future<void> _start() async {
    if (!supported) return;
    WidgetsBinding.instance.addObserver(this);
    channel.setMethodCallHandler((call) async {
      if (call.method == 'installedChanged') await scan();
    });
    try {
      await channel.invokeMethod<dynamic>('cleanInputs');
      clientBuild =
          int.tryParse((await PackageInfo.fromPlatform()).buildNumber) ?? 0;
      final prefs = await SharedPreferences.getInstance();
      _disabled.addAll(prefs.getStringList('feature_disabled_v1') ?? []);
      final raw = pluginMap(jsonDecode(await _secure.read(key: _key) ?? '{}'));
      for (final e in raw.entries) {
        _trust[e.key] = pluginMap(e.value);
      }
      await scan();
    } catch (_) {
      error = '功能扩展初始化失败，请刷新重试';
      notifyListeners();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(scan());
  }

  Future<void> scan() =>
      _scans = _scans.catchError((Object _) {}).then((_) async {
        if (!supported) return;
        scanning = true;
        notifyListeners();
        try {
          final raw = await channel.invokeListMethod<dynamic>('scan') ?? [];
          final next = <FeaturePlugin>[];
          var invalid = 0;
          for (final item in raw) {
            try {
              next.add(FeaturePlugin.fromJson(pluginMap(item)));
            } catch (_) {
              invalid++;
            }
          }
          installed = next;
          for (final task in tasks.where((t) => !t.terminal).toList()) {
            final p = find(task.plugin.package);
            if (p == null ||
                p.sha256 != task.plugin.sha256 ||
                !trusted(p) ||
                !enabled(p)) {
              cancel(task, reason: '插件已停用、更新或卸载');
            }
          }
          error = invalid == 0 ? null : '$invalid 个扩展的接口不兼容，未加载';
        } catch (_) {
          error = '无法读取已安装扩展，请重试';
        } finally {
          scanning = false;
          notifyListeners();
        }
      });

  Future<void> _save() {
    final value = jsonEncode(_trust);
    return _writes = _writes
        .catchError((Object _) {})
        .then((_) => _secure.write(key: _key, value: value));
  }

  Future<void> trust(FeaturePlugin p) async {
    final old = _trust[p.package]?['identity'];
    if (old is Map &&
        (old['certificate'] != p.certificate ||
            (old['version'] as int) > p.version)) {
      throw StateError('作者证书变化或版本回退，请先撤销旧信任再核实作者');
    }
    final previous = _trust[p.package];
    _trust[p.package] = {'identity': p.identity, 'grants': <String>[]};
    try {
      await _save();
    } catch (_) {
      if (previous == null) {
        _trust.remove(p.package);
      } else {
        _trust[p.package] = previous;
      }
      rethrow;
    }
    notifyListeners();
  }

  Future<void> grant(FeaturePlugin p, FeatureAction a) async {
    if (!trusted(p) || find(p.package)?.sha256 != p.sha256)
      throw StateError('请先验证当前版本');
    final grants = List<String>.from(_trust[p.package]!['grants'] as List);
    if (grants.contains(a.id)) return;
    _trust[p.package]!['grants'] = [...grants, a.id];
    try {
      await _save();
    } catch (_) {
      _trust[p.package]!['grants'] = grants;
      rethrow;
    }
    notifyListeners();
  }

  Future<void> revoke(FeaturePlugin p) async {
    final old = _trust.remove(p.package);
    for (final t
        in tasks
            .where((t) => t.plugin.package == p.package && !t.terminal)
            .toList()) {
      cancel(t);
    }
    try {
      await _save();
    } catch (_) {
      if (old != null) _trust[p.package] = old;
      rethrow;
    }
    notifyListeners();
  }

  Future<void> setEnabled(FeaturePlugin p, bool value) async {
    final previous = enabled(p);
    if (value) {
      _disabled.remove(p.package);
    } else {
      _disabled.add(p.package);
    }
    final prefs = await SharedPreferences.getInstance();
    try {
      if (!await prefs.setStringList('feature_disabled_v1', _disabled.toList()))
        throw StateError('插件开关未能保存，请重试');
    } catch (_) {
      if (previous) {
        _disabled.remove(p.package);
      } else {
        _disabled.add(p.package);
      }
      notifyListeners();
      rethrow;
    }
    if (!value) {
      for (final t
          in tasks
              .where((t) => t.plugin.package == p.package && !t.terminal)
              .toList()) {
        cancel(t);
      }
    }
    notifyListeners();
  }

  Future<void> activate(FeaturePlugin p) async {
    if (!trusted(p)) throw StateError('请先确认插件作者');
    if (await channel.invokeMethod<bool>('activate', p.identity) != true)
      throw StateError('插件未激活');
    await scan();
  }

  Future<FeaturePlugin?> pick() async {
    final raw = await channel.invokeMethod<dynamic>('pick');
    return raw == null ? null : FeaturePlugin.fromJson(pluginMap(raw));
  }

  Future<void> install(FeaturePlugin p) async {
    if (p.minHostBuild > clientBuild) throw StateError('请先升级 ArcShelf');
    final old = find(p.package);
    if (old != null &&
        (old.certificate != p.certificate || old.version > p.version))
      throw StateError('安装包证书或版本不兼容');
    await channel.invokeMethod<dynamic>('install', {
      ...p.identity,
      'path': p.path,
    });
  }

  Future<void> uninstall(FeaturePlugin p) async =>
      channel.invokeMethod<dynamic>('uninstall', {'package': p.package});

  void cancelDownload(String id) => _downloadTokens[id]?.cancel();
  Future<int> cacheBytes() async =>
      !supported ? 0 : await channel.invokeMethod<int>('cacheUsage') ?? 0;
  Future<void> clearCache() async {
    if (!supported) return;
    if (_downloadTokens.isNotEmpty) throw StateError('请先完成或取消插件下载');
    await channel.invokeMethod<dynamic>('clearCache');
  }

  Future<FeaturePlugin> download({
    required String id,
    required String url,
    required String hash,
    required int size,
    required String package,
    required String certificate,
    required int version,
  }) async {
    if (size < 1 ||
        size > 96 * 1024 * 1024 ||
        !pluginHttpsUrl(url) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(hash)) {
      throw StateError('插件下载声明无效');
    }
    if (_downloadTokens.containsKey(id)) throw StateError('插件正在下载');
    final cancel = CancelToken();
    _downloadTokens[id] = cancel;
    downloads[id] = 0;
    notifyListeners();
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 12),
        receiveTimeout: const Duration(seconds: 30),
      ),
    );
    File? file;
    try {
      final dir = await channel.invokeMethod<String>('cacheDirectory');
      if (dir == null) throw StateError('插件缓存不可用');
      file = File('$dir/$hash.apk');
      final response = await openPluginDownload(
        dio,
        url,
        expectedSize: size,
        cancel: cancel,
      );
      var count = 0;
      var tick = DateTime.now();
      final sink = file.openWrite();
      try {
        await for (final chunk in response.data!.stream) {
          count += chunk.length;
          if (cancel.isCancelled || count > size)
            throw StateError('下载已取消或超过声明大小');
          sink.add(chunk);
          if (DateTime.now().difference(tick).inMilliseconds > 150) {
            tick = DateTime.now();
            downloads[id] = count / size;
            notifyListeners();
          }
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      if (cancel.isCancelled ||
          count != size ||
          (await sha256.bind(file.openRead()).first).toString() != hash)
        throw StateError('安装包完整性校验失败');
      final p = FeaturePlugin.fromJson(
        pluginMap(
          await channel.invokeMethod<dynamic>('inspect', {'path': file.path}),
        ),
      );
      if (p.package != package ||
          p.certificate != certificate ||
          p.version != version)
        throw StateError('插件身份与市场声明不一致');
      return p;
    } catch (_) {
      if (file != null && await file.exists()) await file.delete();
      rethrow;
    } finally {
      dio.close(force: true);
      downloads.remove(id);
      _downloadTokens.remove(id);
      notifyListeners();
    }
  }

  FeatureTask submit(
    FeaturePlugin p,
    FeatureAction action,
    Map<String, dynamic> parameters,
    Map<String, dynamic> context, {
    FeatureInput? input,
  }) {
    if (!usable(p) ||
        find(p.package)?.sha256 != p.sha256 ||
        !granted(p, action))
      throw StateError('插件未启用或尚未授权');
    if (!p.actions.any((a) => identical(a, action)))
      throw StateError('功能动作已改变');
    if (action.permissions.contains('files.read') && input == null)
      throw StateError('请先选择文件');
    if (!action.permissions.contains('files.read') && input != null)
      throw StateError('此动作不接受文件');
    if (tasks.where((t) => !t.terminal).length >= 18)
      throw StateError('任务队列已满，请稍后再试');
    final clean = <String, dynamic>{};
    if (action.permissions.contains('selection.read'))
      clean['text'] = featureText(context['text'] ?? '', 120000, empty: true);
    if (action.permissions.contains('work.read')) {
      for (final key in [
        'source',
        'work_id',
        'title',
        'chapter_id',
        'chapter_title',
      ]) {
        if (context[key] is String)
          clean[key] = featureText(context[key], 1000, empty: true);
      }
    }
    final values = <String, dynamic>{};
    for (final field in action.fields) {
      final v = parameters[field.id];
      if (v == null || v == '') {
        if (field.required) throw StateError('请填写${field.label}');
        continue;
      }
      final valid = switch (field.type) {
        'boolean' => v is bool,
        'number' => v is num && v.isFinite,
        'enum' => v is String && field.options.contains(v),
        _ => v is String && v.length <= 20000,
      };
      if (!valid) throw StateError('${field.label}格式无效');
      values[field.id] = v;
    }
    if (utf8
            .encode(jsonEncode({'context': clean, 'parameters': values}))
            .length >
        180000)
      throw StateError('文字过多，请选择较短片段');
    tasks.removeWhere((t) => t.terminal && tasks.length > 39);
    final task = FeatureTask(
      '${DateTime.now().microsecondsSinceEpoch}-${_serial++}',
      p,
      action,
      values,
      clean,
      input,
    );
    tasks.add(task);
    notifyListeners();
    _pump();
    return task;
  }

  void _pump() {
    while (_running < 2) {
      final queued = tasks.where((t) => t.state == 'queued').firstOrNull;
      if (queued == null) break;
      _running++;
      queued.state = 'running';
      unawaited(
        _run(queued).whenComplete(() {
          _running--;
          _pump();
        }),
      );
    }
  }

  Future<Map<String, dynamic>> _rpc(
    FeatureTask t,
    String method,
    Map<String, dynamic> args,
  ) async {
    final remaining =
        t.deadline?.difference(DateTime.now()).inMilliseconds ?? 42000;
    final wait = method == 'cancel' ? 5000 : remaining.clamp(1, 42000);
    final raw = await channel
        .invokeMethod<String>('execute', {
          ...t.plugin.identity,
          'source': 'feature',
          'method': method,
          'args': args,
        })
        .timeout(Duration(milliseconds: wait));
    final envelope = pluginMap(jsonDecode(raw ?? '{}'));
    if (envelope['ok'] != true) {
      final message = envelope['error'];
      throw StateError(
        message is String && message.isNotEmpty && message.length <= 300
            ? '插件提示：$message'
            : '插件未能完成操作，请重试或联系作者',
      );
    }
    return pluginMap(envelope['data']);
  }

  Future<void> _run(FeatureTask t) async {
    final deadline = DateTime.now().add(
      Duration(seconds: t.action.timeoutSeconds),
    );
    t.deadline = deadline;
    try {
      if (t.input != null) {
        final file = pluginMap(
          await channel.invokeMethod<dynamic>('prepareInput', {
            ...t.plugin.identity,
            'name': t.input!.name,
            'mime': t.input!.mime,
            'bytes': t.input!.bytes,
          }),
        );
        t.inputLease = file.remove('lease') as String;
        t.context['file'] = file;
        if (t.terminal) return;
      }
      var value = await _rpc(t, 'start', {
        'action': t.action.id,
        'parameters': t.parameters,
        'context': t.context,
        'timeout_seconds': t.action.timeoutSeconds,
      });
      t.remoteId = featureText(value['job_id'], 80);
      while (true) {
        if (t.terminal) {
          await _cancelRemote(t);
          return;
        }
        if (DateTime.now().isAfter(deadline))
          throw TimeoutException('功能运行超时，请缩短内容后重试');
        final p = find(t.plugin.package);
        if (p == null ||
            !usable(p) ||
            p.sha256 != t.plugin.sha256 ||
            !granted(p, t.action))
          throw StateError('插件状态已改变，结果已丢弃');
        final state = value['state'];
        if (state == 'completed') {
          final result = FeatureResult(pluginMap(value['result']));
          if (result.note != null) {
            if (!t.action.permissions.contains('notes.write'))
              throw StateError('插件未获准添加笔记');
            // Once the short, host-owned commit starts, cancellation is closed.
            t.state = 'saving';
            t.message = '正在保存笔记';
            notifyListeners();
            await FeatureNotes.instance.add(
              task: t.id,
              title: result.title,
              text: result.note!['text'] as String,
              plugin: t.plugin.package,
              context: Map.of(t.context)
                ..remove('text')
                ..remove('file'),
            );
          }
          t.result = result;
          t.progress = 1;
          t.state = 'completed';
          t.message = '已完成';
          break;
        }
        if (state == 'failed' || state == 'cancelled') {
          throw StateError(featureText(value['message'] ?? '功能未完成', 300));
        }
        if (state != 'queued' && state != 'running')
          throw StateError('插件任务状态无效');
        final progress = value['progress'];
        if (progress is! num ||
            !progress.isFinite ||
            progress < 0 ||
            progress > 1)
          throw StateError('插件进度无效');
        t.progress = progress.toDouble();
        t.message = featureText(value['message'] ?? '正在处理', 300, empty: true);
        notifyListeners();
        await Future<void>.delayed(const Duration(milliseconds: 700));
        if (t.terminal) {
          await _cancelRemote(t);
          return;
        }
        value = await _rpc(t, 'poll', {'job_id': t.remoteId});
      }
    } catch (e) {
      if (!t.terminal) {
        t.state = 'failed';
        t.message = e is StateError
            ? e.message.toString()
            : e is TimeoutException
            ? '功能运行超时，请缩短内容后重试'
            : '无法连接功能插件，请重新激活后重试';
        unawaited(_cancelRemote(t));
      }
    } finally {
      if (t.inputLease != null) {
        try {
          await channel.invokeMethod<dynamic>('releaseInput', {
            'lease': t.inputLease,
          });
        } catch (_) {
          /* revoked at next host start */
        }
      }
      t.input = null;
      notifyListeners();
    }
  }

  Future<void> _cancelRemote(FeatureTask t) async {
    if (t.remoteId != null) {
      try {
        await _rpc(t, 'cancel', {'job_id': t.remoteId});
      } catch (_) {
        /* plugin may have stopped */
      }
    }
  }

  void cancel(FeatureTask t, {String reason = '已取消'}) {
    if (t.terminal || t.state == 'saving') return;
    if (t.state == 'queued') t.input = null;
    t.state = 'cancelled';
    t.message = reason;
    unawaited(_cancelRemote(t));
    notifyListeners();
  }

  void clearFinished() {
    tasks.removeWhere((t) => t.terminal);
    notifyListeners();
  }
}
