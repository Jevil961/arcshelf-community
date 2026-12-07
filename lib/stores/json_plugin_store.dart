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
    this.marketId = '',
    this.marketVersion = 0,
    this.marketHash = '',
    DateTime? updatedAt,
  }) : updatedAt = updatedAt ?? DateTime.now();
  final RuleSource rule;
  final bool enabled;
  final String origin, marketId, marketHash;
  final int marketVersion;
  final DateTime updatedAt;
  Map<String, dynamic> toJson() => {
    'rule': rule.original,
    'digest': rule.digest,
    'enabled': enabled,
    'origin': origin,
    if (marketId.isNotEmpty) 'market_id': marketId,
    if (marketId.isNotEmpty) 'market_version': marketVersion,
    if (marketId.isNotEmpty) 'market_hash': marketHash,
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
  List<JsonPluginRecord> _snapshot = const [];
  List<JsonPluginRecord> get records => _snapshot;
  int get enabledCount => records.where((r) => r.enabled).length;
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
        final decoded = await compute(_decodeRegistry, data);
        _records.addAll(decoded.$1);
        if (decoded.$2) error = '部分来源设置损坏，已停用；本地图书不受影响';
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
    return compute(_inspectRuleText, value);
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

  static void _validateMarket(String id, int version, String hash) {
    if (id.isEmpty && version == 0 && hash.isEmpty) return;
    if (!RegExp(r'^[a-z0-9-]+/[a-z0-9_.-]+#[a-z][a-z0-9_-]{0,63}$')
            .hasMatch(id) ||
        version < 1 ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(hash)) {
      throw const FormatException('JSON 插件发布信息无效');
    }
  }

  Future<void> install(List<RuleSource> sources, {String origin = ''}) =>
      _install(sources, origin: origin);

  Future<void> installMarket(
    List<RuleSource> sources, {
    required String origin,
    required String marketId,
    required int marketVersion,
    required String marketHash,
  }) => _install(
    sources,
    origin: origin,
    marketId: marketId,
    marketVersion: marketVersion,
    marketHash: marketHash,
  );

  Future<void> _install(
    List<RuleSource> sources, {
    String origin = '',
    String marketId = '',
    int marketVersion = 0,
    String marketHash = '',
  }) => _serial(() async {
    _validateMarket(marketId, marketVersion, marketHash);
    final next = {..._records};
    if (marketId.isNotEmpty) {
      for (final old in _records.values.where((r) => r.marketId == marketId)) {
        if (old.marketVersion > marketVersion ||
            (old.marketVersion == marketVersion &&
                old.marketHash != marketHash)) {
          throw const FormatException('JSON 插件版本回退或同版本文件发生变化');
        }
      }
    }
    for (final rule in sources) {
      if (marketId.isNotEmpty &&
          next[rule.id] != null &&
          next[rule.id]!.marketId != marketId) {
        throw const FormatException('来源标识已被其他插件使用，请先在已安装中处理');
      }
      if (!rule.compatible) {
        throw StateError('此来源尚未适配：${rule.issues.join(' · ')}');
      }
      next[rule.id] = JsonPluginRecord(
        rule,
        enabled: next[rule.id]?.enabled ?? true,
        origin: origin,
        marketId: marketId,
        marketVersion: marketVersion,
        marketHash: marketHash,
      );
    }
    await _commit(next);
  });
  Future<void> setEnabled(String id, bool enabled) =>
      setEnabledMany([id], enabled);

  Future<void> setEnabledMany(Iterable<String> ids, bool enabled) =>
      _serial(() async {
        final next = {..._records};
        var changed = false;
        for (final id in ids.toSet()) {
          final old = next[id];
          if (old == null || old.enabled == enabled) continue;
          if (enabled && !old.rule.compatible) {
            throw StateError(old.rule.issues.join(' · '));
          }
          changed = true;
          next[id] = JsonPluginRecord(
            old.rule,
            enabled: enabled,
            origin: old.origin,
            marketId: old.marketId,
            marketVersion: old.marketVersion,
            marketHash: old.marketHash,
            updatedAt: old.updatedAt,
          );
        }
        if (changed) await _commit(next);
      });
  Future<void> removeMarket(String marketId) => _serial(() async {
    final next = {..._records}..removeWhere((_, r) => r.marketId == marketId);
    await _commit(next);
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
    final contents = await compute(_encodeRegistry, next.values.toList());
    final target = await _file();
    await target.parent.create(recursive: true);
    final pending = File('${target.path}.pending');
    await pending.writeAsBytes(contents, flush: true);
    await pending.rename(target.path);
    _records
      ..clear()
      ..addAll(next);
    error = null;
    _apply();
    notifyListeners();
  }

  void _apply() {
    _snapshot = List.unmodifiable(_records.values);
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

List<RuleCandidate> _inspectRuleText(String value) {
  value = value.replaceFirst('\uFEFF', '');
  if (utf8.encode(value).length > JsonPluginStore.maxBytes) {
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
  if (entries.isEmpty) throw const FormatException('来源列表为空');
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

(Map<String, JsonPluginRecord>, bool) _decodeRegistry(Uint8List data) {
  final decoded = jsonDecode(utf8.decode(data)) as List;
  final records = <String, JsonPluginRecord>{};
  var damaged = false;
  for (final raw in decoded) {
    try {
      final item = Map<String, dynamic>.from(raw as Map);
      final rule = RuleSource.fromJson(
        Map<String, dynamic>.from(item['rule'] as Map),
      );
      if (item['digest'] != rule.digest) {
        throw const FormatException('规则散列发生变化');
      }
      final marketId = item['market_id'] as String? ?? '';
      final marketVersion = item['market_version'] as int? ?? 0;
      final marketHash = item['market_hash'] as String? ?? '';
      JsonPluginStore._validateMarket(marketId, marketVersion, marketHash);
      records[rule.id] = JsonPluginRecord(
        rule,
        enabled: item['enabled'] == true && rule.compatible,
        origin: item['origin']?.toString() ?? '',
        marketId: marketId,
        marketVersion: marketVersion,
        marketHash: marketHash,
        updatedAt: DateTime.tryParse(item['updated_at']?.toString() ?? ''),
      );
    } catch (_) {
      damaged = true;
    }
  }
  return (records, damaged);
}

Uint8List _encodeRegistry(List<JsonPluginRecord> records) => Uint8List.fromList(
  utf8.encode(jsonEncode(records.map((r) => r.toJson()).toList())),
);
