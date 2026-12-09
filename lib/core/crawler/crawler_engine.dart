/// User-selected source registry. No built-in site rules.
library;

import 'dart:collection';
import 'dart:convert';

import '../../models/models.dart';
import '../rules/json_rule_provider.dart';
import 'base_provider.dart';
import 'provider_runtime.dart';
import 'providers/android_plugin_provider.dart';
import '../../services/webdav_library.dart';
import '../../services/webdav_sync.dart';

class CrawlerEngine {
  CrawlerEngine._();
  static final instance = CrawlerEngine._();
  final Map<String, SourceDefinition> _sourceDefs = {};
  final Map<String, BaseProvider> _providers = {};
  final Map<String, String> _keys = {};
  final Map<String, SourceInfo> _infos = {};
  void applyApkPlugins(List<SourceDefinition> definitions) =>
      _apply('android_plugin', 'apk_', definitions);
  void applyJsonPlugins(List<SourceDefinition> definitions) =>
      _apply('json_rule', 'json_', definitions);
  void applyWebDavConnections(List<SourceDefinition> definitions) =>
      _apply('webdav', 'dav_', definitions);
  void applyBackupCatalogue(List<SourceDefinition> definitions) => _apply(
    'backup',
    '',
    definitions
        .where(
          (d) =>
              _sourceDefs[d.id] == null ||
              _sourceDefs[d.id]!.adapterType == 'backup',
        )
        .toList(),
  );
  void _apply(String type, String prefix, List<SourceDefinition> definitions) {
    final next = {for (final def in definitions) def.id: def};
    if (definitions.any(
          (d) => d.adapterType != type || !d.id.startsWith(prefix),
        ) ||
        next.length != definitions.length) {
      throw ArgumentError('Invalid user plugin identity');
    }
    for (final old
        in _sourceDefs.values.where((d) => d.adapterType == type).toList()) {
      if (!next.containsKey(old.id)) {
        _sourceDefs.remove(old.id);
        _providers.remove(old.id);
        _keys.remove(old.id);
        _infos.remove(old.id);
      }
    }
    for (final def in next.values) {
      final old = _sourceDefs[def.id];
      if (identical(old, def)) continue;
      final key = _definitionKey(def);
      if (old != null && _keys[def.id] == key) continue;
      _sourceDefs[def.id] = def;
      _keys[def.id] = key;
      _infos.remove(def.id);
      // Installing thousands of rules must not create thousands of HTTP clients.
      // Removing the old instance also invalidates all outstanding old callers.
      _providers.remove(def.id);
    }
  }

  List<SourceDefinition> listSources({String? contentType}) {
    final defs = _sourceDefs.values.toList();
    if (contentType == null) return List.unmodifiable(defs);
    return defs.where((s) => s.contentType == contentType).toList();
  }

  /// List enabled user-installed sources for the interface.
  List<SourceInfo> listSourceInfos({String? contentType}) {
    final defs = _sourceDefs.values
        .where((s) => contentType == null || s.contentType == contentType)
        .toList();
    return [for (final d in defs) _defToSourceInfo(d)];
  }

  /// 获取源定义
  SourceDefinition? sourceDef(String sourceId) => _sourceDefs[sourceId];

  /// 获取单个 SourceInfo
  SourceInfo? sourceInfo(String sourceId) {
    final def = _sourceDefs[sourceId];
    return def == null ? null : _defToSourceInfo(def);
  }

  SourceInfo _defToSourceInfo(SourceDefinition d) {
    return _infos.putIfAbsent(d.id, () => _sourceInfo(d));
  }

  SourceInfo _sourceInfo(SourceDefinition d) {
    final hasProvider = hasLocalAdapter(d.id);
    return SourceInfo(
      id: d.id,
      name: d.name,
      contentType: parseContentType(d.contentType),
      status: hasProvider ? d.status : 'disabled',
      capabilities: List<String>.unmodifiable(d.capabilities),
      discoverViews: List<String>.unmodifiable(d.discoverViews),
      filterOptions: Map<String, List<String>>.unmodifiable(d.filterOptions),
      isDefault: d.isDefault,
      adapterType: d.adapterType,
      adapterConfig: Map<String, dynamic>.unmodifiable(d.config),
      internalId: d.id,
      version: d.version,
      minClientVersion: d.minClientVersion,
    );
  }

  /// 根据 SourceInfo / source id 获取 Provider
  BaseProvider? providerFor(dynamic sourceOrId) {
    final id = sourceOrId is String ? sourceOrId : sourceOrId?.id ?? '';
    final definition = _sourceDefs[id];
    if (definition == null) return null;
    return _providers.putIfAbsent(id, () {
      final adapter = definition.adapterType == 'android_plugin'
          ? AndroidPluginProvider(definition)
          : definition.adapterType == 'backup'
          ? BackupProvider(definition)
          : definition.adapterType == 'webdav'
          ? WebDavProvider(definition)
          : JsonRuleProvider(definition);
      late final ManagedProvider provider;
      provider = ManagedProvider(
        adapter,
        isCurrent: () => identical(_providers[id], provider),
      );
      return provider;
    });
  }

  /// 判断是否支持本地爬虫
  bool hasLocalAdapter(String sourceId) => _sourceDefs.containsKey(sourceId);
}

String _definitionKey(SourceDefinition source) {
  dynamic canonical(dynamic value) {
    if (value is Map) {
      final result = SplayTreeMap<String, dynamic>();
      for (final entry in value.entries) {
        result[entry.key.toString()] = canonical(entry.value);
      }
      return result;
    }
    if (value is List) return value.map(canonical).toList(growable: false);
    return value;
  }

  return jsonEncode(
    canonical({
      'id': source.id,
      'name': source.name,
      'type': source.contentType,
      'adapter': source.adapterType,
      'capabilities': source.capabilities,
      'views': source.discoverViews,
      'filters': source.filterOptions,
      'default': source.isDefault,
      'status': source.status,
      'config': source.config,
      'version': source.version,
      'min_client': source.minClientVersion,
    }),
  );
}
