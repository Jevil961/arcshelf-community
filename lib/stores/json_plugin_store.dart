import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:html/parser.dart' as html;
import 'package:path_provider/path_provider.dart';

import '../core/crawler/crawler_engine.dart';
import '../core/rules/json_rule_provider.dart';
import '../core/rules/rule_source.dart';

class RuleCandidate {
  RuleCandidate(this.source, this.error, this.name);
  final RuleSource? source;
  final String? error;
  final String name;
  bool get compatible => source?.compatible == true && error == null;
  String get notice => error ?? source?.issues.join(' · ') ?? '无法识别此来源';
}

class JsonPluginRecord {
  JsonPluginRecord(
    this.rule, {
    required this.enabled,
    this.origin = '',
    DateTime? updatedAt,
  }) : updatedAt = updatedAt ?? DateTime.now();
  final RuleSource rule;
  final bool enabled;
  final String origin;
  final DateTime updatedAt;
  Map<String, dynamic> toJson() => {
    'rule': rule.original,
    'digest': rule.digest,
    'enabled': enabled,
    'origin': origin,
    'updated_at': updatedAt.toIso8601String(),
  };
}

/// User-selected JSON plugins. A fresh install never contacts a source or installs one.
class JsonPluginStore extends ChangeNotifier {
  JsonPluginStore({Future<Directory> Function()? directory, Dio? dio})
    : _directory = directory ?? getApplicationDocumentsDirectory,
      _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 12),
              receiveTimeout: const Duration(seconds: 20),
              followRedirects: false,
            ),
          );
  static final instance = JsonPluginStore();
  static const maxBytes = 8 * 1024 * 1024;
  final Future<Directory> Function() _directory;
  final Dio _dio;
  final Map<String, JsonPluginRecord> _records = {};
  List<JsonPluginRecord> get records => List.unmodifiable(_records.values);
  final Map<String, String> health = {};
  bool loading = false;
  String? error;
  Future<void>? _starting;
  Future<void> _tail = Future.value();
  VoidCallback? onApplied;
  Future<T> _serial<T>(Future<T> Function() action) {
    final previous = _tail, finished = Completer<void>();
    _tail = finished.future;
    return () async {
      await previous;
      try {
        return await action();
      } finally {
        finished.complete();
      }
    }();
  }

  Future<File> _file() async =>
      File('${(await _directory()).path}/json-plugins/registry.json');
  Future<void> start() => _starting ??= () async {
    loading = true;
    notifyListeners();
    try {
      final target = await _file();
      if (await target.exists()) {
        final data = await target.readAsBytes();
        if (data.length > maxBytes) throw const FormatException('来源设置超过上限');
        final decoded = jsonDecode(utf8.decode(data)) as List;
        for (final raw in decoded) {
          try {
            final item = Map<String, dynamic>.from(raw as Map);
            final rule = RuleSource.fromJson(
              Map<String, dynamic>.from(item['rule'] as Map),
            );
            if (item['digest'] != rule.digest) {
              throw const FormatException('规则散列发生变化');
            }
            _records[rule.id] = JsonPluginRecord(
              rule,
              enabled: item['enabled'] == true && rule.compatible,
              origin: item['origin']?.toString() ?? '',
              updatedAt: DateTime.tryParse(
                item['updated_at']?.toString() ?? '',
              ),
            );
          } catch (_) {
            error = '部分来源设置损坏，已停用；本地图书不受影响';
          }
        }
      }
    } catch (_) {
      error = '来源设置未能读取，可重新导入；本地图书不受影响';
    }
    JsonRuleProvider.authorization = (definition) {
      final item = _records[definition.id];
      return item?.enabled == true &&
          item!.rule.compatible &&
          item.rule.digest == definition.config['rule_digest'];
    };
    _apply();
    loading = false;
    notifyListeners();
  }();

  Future<List<RuleCandidate>> inspectText(String value) async {
    value = value.replaceFirst('\uFEFF', '');
    if (utf8.encode(value).length > maxBytes) {
      throw const FormatException('JSON 文件超过 8 MiB');
    }
    if (value.trimLeft().startsWith('<')) {
      final pre = html.parse(value).querySelector('pre');
      if (pre == null) throw const FormatException('这是网页，请使用下载 JSON 的地址或本地文件');
      value = pre.text;
    }
    final dynamic decoded;
    try {
      decoded = jsonDecode(value);
    } catch (_) {
      throw const FormatException('内容不是有效 JSON，请检查链接或文件');
    }
    final entries = decoded is List
        ? decoded
        : decoded is Map && decoded['sources'] is List
        ? decoded['sources'] as List
        : [decoded];
    if (entries.isEmpty || entries.length > 2000) {
      throw const FormatException('一次导入需为 1–2000 个来源');
    }
    final result = <RuleCandidate>[];
    final ids = <String>{};
    for (final entry in entries) {
      try {
        final source = RuleSource.fromJson(
          Map<String, dynamic>.from(entry as Map),
        );
        if (!ids.add(source.id)) {
          result.add(RuleCandidate(null, '同一批次存在重复来源', source.name));
          continue;
        }
        result.add(RuleCandidate(source, null, source.name));
      } catch (error) {
        final name = entry is Map
            ? (entry['name'] ??
                      entry['bookSourceName'] ??
                      entry['ruleName'] ??
                      '未命名来源')
                  .toString()
            : '无法识别的条目';
        result.add(RuleCandidate(null, error.toString(), name));
      }
    }
    return result;
  }

  Future<List<RuleCandidate>> inspectUrl(String rawUrl) async {
    var uri = Uri.tryParse(rawUrl.trim());
    if (uri?.host == 'github.com' &&
        uri!.pathSegments.length >= 5 &&
        uri.pathSegments[2] == 'blob') {
      final p = uri.pathSegments;
      uri = Uri.https(
        'raw.githubusercontent.com',
        '/${p[0]}/${p[1]}/${p.sublist(3).join('/')}',
      );
    }
    if (uri == null || uri.scheme != 'https' || !publicRuleUrl(uri)) {
      throw const FormatException('网络导入需要公开 HTTPS JSON 或来源详情地址');
    }
    var current = uri;
    for (var redirects = 0; redirects <= 4; redirects++) {
      final addresses = await InternetAddress.lookup(current.host)
          .timeout(const Duration(seconds: 4));
      if (addresses.isEmpty || addresses.any((a) => !_publicAddress(a))) {
        throw const FormatException('导入地址不能指向本机或私有网络');
      }
      final response = await _dio.get<ResponseBody>(
        current.toString(),
        options: Options(
          responseType: ResponseType.stream,
          validateStatus: (s) => s != null && s < 400,
        ),
      );
      final body = response.data!;
      if ((response.statusCode ?? 0) >= 300) {
        await body.stream.listen(null).cancel();
        final location = response.headers.value('location');
        if (location == null) throw const FormatException('导入链接重定向无效');
        current = current.resolve(location);
        if (current.scheme != 'https' || !publicRuleUrl(current)) {
          throw const FormatException('导入链接跳转到不允许的地址');
        }
        continue;
      }
      final bytes = BytesBuilder();
      await for (final chunk in body.stream) {
        if (bytes.length + chunk.length > maxBytes) {
          throw const FormatException('JSON 文件超过 8 MiB');
        }
        bytes.add(chunk);
      }
      return inspectText(utf8.decode(bytes.takeBytes()));
    }
    throw const FormatException('导入链接重定向过多');
  }

  Future<void> install(List<RuleSource> sources, {String origin = ''}) =>
      _serial(() async {
        final next = {..._records};
        for (final rule in sources) {
          if (!rule.compatible) {
            throw StateError('此来源尚未适配：${rule.issues.join(' · ')}');
          }
          next[rule.id] = JsonPluginRecord(
            rule,
            enabled: next[rule.id]?.enabled ?? true,
            origin: origin,
          );
        }
        if (next.length > 500) {
          throw const FormatException('最多管理 500 个 JSON 来源，请先移除不用的来源');
        }
        await _commit(next);
      });
  Future<void> setEnabled(String id, bool enabled) => _serial(() async {
    final old = _records[id];
    if (old == null) return;
    if (enabled && !old.rule.compatible) {
      throw StateError(old.rule.issues.join(' · '));
    }
    await _commit({
      ..._records,
      id: JsonPluginRecord(
        old.rule,
        enabled: enabled,
        origin: old.origin,
        updatedAt: old.updatedAt,
      ),
    });
  });
  Future<void> remove(String id) => _serial(() async {
    final next = {..._records}..remove(id);
    await _commit(next);
  });
  String exportJson([String? id]) => const JsonEncoder.withIndent('  ').convert(
    records
        .where((r) => id == null || r.rule.id == id)
        .map((r) => r.rule.original)
        .toList(),
  );
  Future<void> _commit(Map<String, JsonPluginRecord> next) async {
    final contents = jsonEncode(next.values.map((r) => r.toJson()).toList());
    if (utf8.encode(contents).length > maxBytes) {
      throw const FormatException('来源设置超过 8 MiB');
    }
    final target = await _file();
    await target.parent.create(recursive: true);
    final pending = File('${target.path}.pending');
    await pending.writeAsString(contents, flush: true);
    await pending.rename(target.path);
    _records
      ..clear()
      ..addAll(next);
    error = null;
    _apply();
    notifyListeners();
  }

  void _apply() {
    CrawlerEngine.instance.applyJsonPlugins(
      _records.values
          .where((r) => r.enabled && r.rule.compatible)
          .map((r) => r.rule.definition())
          .toList(),
    );
    onApplied?.call();
  }

  Future<void> test(String id, {String query = '一'}) async {
    final rule = _records[id]?.rule;
    if (rule == null || _records[id]?.enabled != true) {
      throw StateError('请先启用来源');
    }
    final clock = Stopwatch()..start();
    health[id] = '测试中';
    notifyListeners();
    try {
      final provider = CrawlerEngine.instance.providerFor(id)!;
      final rows = rule.searchUrl.isNotEmpty
          ? await provider.search(query)
          : await provider.discover();
      health[id] = '${clock.elapsedMilliseconds} ms · ${rows.length} 个结果';
    } catch (error) {
      health[id] = error.toString();
    }
    notifyListeners();
  }
}

bool _publicAddress(InternetAddress address) {
  if (address.isLoopback || address.isLinkLocal || address.isMulticast) {
    return false;
  }
  final b = address.rawAddress;
  if (b.length == 4) {
    return b[0] != 0 &&
        b[0] != 10 &&
        b[0] != 127 &&
        b[0] < 224 &&
        !(b[0] == 169 && b[1] == 254) &&
        !(b[0] == 172 && b[1] >= 16 && b[1] <= 31) &&
        !(b[0] == 192 && b[1] == 168) &&
        !(b[0] == 100 && b[1] >= 64 && b[1] <= 127);
  }
  return b.any((v) => v != 0) &&
      b[0] != 0xfc &&
      b[0] != 0xfd &&
      !(b[0] == 0xfe && (b[1] & 0xc0) == 0x80) &&
      !(b.take(10).every((v) => v == 0) && b[10] == 255 && b[11] == 255);
}
