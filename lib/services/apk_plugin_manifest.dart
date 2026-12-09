import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../core/crawler/base_provider.dart';

dynamic canonicalPluginValue(dynamic value) {
  if (value is Map) {
    return SplayTreeMap<String, dynamic>.from({
      for (final e in value.entries)
        e.key.toString(): canonicalPluginValue(e.value),
    });
  }
  return value is List ? value.map(canonicalPluginValue).toList() : value;
}

String canonicalPluginJson(dynamic value) =>
    jsonEncode(canonicalPluginValue(value));

Map<String, dynamic> pluginMap(dynamic value) {
  if (value is! Map) throw const FormatException('插件数据格式无效');
  return Map<String, dynamic>.from(value);
}

final _packagePattern = RegExp(r'^[a-z][a-z0-9_]*(?:\.[a-z][a-z0-9_]*){2,12}$');
final _digestPattern = RegExp(r'^[0-9a-f]{64}$');

Uint8List? pluginIconBytes(Map<String, dynamic> json) {
  final encoded = json['icon_base64'];
  final digest = json['icon_sha256'];
  if (encoded == null && digest == null) return null;
  if (encoded is! String ||
      encoded.length > 43692 ||
      digest is! String ||
      !_digestPattern.hasMatch(digest)) {
    throw const FormatException('插件图标数据无效');
  }
  final bytes = base64Decode(encoded);
  if (bytes.length < 57 ||
      bytes.length > 32768 ||
      !_hasPluginPngHeader(bytes)) {
    throw const FormatException('插件图标必须是有界 PNG');
  }
  final header = ByteData.sublistView(bytes);
  final width = header.getUint32(16), height = header.getUint32(20);
  if (width < 32 ||
      width > 256 ||
      height < 32 ||
      height > 256 ||
      bytes[24] != 8 ||
      bytes[28] != 0 ||
      ascii.decode(
            bytes.sublist(bytes.length - 8, bytes.length - 4),
            allowInvalid: true,
          ) !=
          'IEND' ||
      sha256.convert(bytes).toString() != digest) {
    throw const FormatException('插件图标校验失败');
  }
  return bytes;
}

bool _hasPluginPngHeader(Uint8List bytes) {
  const magic = [137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82];
  for (var i = 0; i < magic.length; i++) {
    if (bytes[i] != magic[i]) return false;
  }
  return true;
}

bool pluginPublicHost(String host) =>
    RegExp(r'^[a-z0-9](?:[a-z0-9.-]{0,251}[a-z0-9])?\.[a-z]{2,24}$')
        .hasMatch(host) &&
    !host.contains('..') &&
    !host.endsWith('.localhost') &&
    !host.endsWith('.local') &&
    !host.endsWith('.internal');

bool pluginHttpsUrl(String raw, {List<String>? hosts}) {
  if (raw.isEmpty) return false;
  final url = Uri.tryParse(raw);
  return url != null &&
      url.scheme == 'https' &&
      url.userInfo.isEmpty &&
      (url.port == 443) &&
      pluginPublicHost(url.host) &&
      (hosts == null ||
          hosts.any((h) => url.host == h || url.host.endsWith('.$h')));
}

class ApkPluginDescriptor {
  ApkPluginDescriptor(this.json) {
    final package = json['package_name']?.toString() ?? '';
    if (!_packagePattern.hasMatch(package) ||
        json['api_version'] != 1 ||
        (json['name']?.toString().trim().isEmpty ?? true) ||
        (json['name'] as String).length > 80 ||
        !(json['service']?.toString().startsWith('$package.') ?? false) ||
        json['min_host_build'] is! int ||
        (json['min_host_build'] as int) < 1) {
      throw const FormatException('插件 API 或描述不兼容');
    }
    if (utf8.encode(canonicalPluginJson(json)).length > 65536) {
      throw const FormatException('插件描述过大');
    }
    if (json.containsKey('icon') &&
        json['icon'] != 'assets/arcshelf-plugin-icon.png') {
      throw const FormatException('插件图标资源路径无效');
    }
    final sources = json['sources'];
    if (sources is! List || sources.isEmpty || sources.length > 16) {
      throw const FormatException('插件来源数量无效');
    }
    final ids = <String>{};
    for (final raw in sources) {
      final s = pluginMap(raw);
      final id = s['id']?.toString() ?? '';
      final hosts = s['allowed_hosts'];
      final capabilities = s['capabilities'];
      if (!RegExp(r'^[a-z][a-z0-9_-]{0,31}$').hasMatch(id) ||
          !ids.add(id) ||
          !const {'comic', 'novel'}.contains(s['content_type']) ||
          (s['name']?.toString().trim().isEmpty ?? true) ||
          hosts is! List ||
          hosts.isEmpty ||
          hosts.length > 32 ||
          !hosts.every((h) => h is String && pluginPublicHost(h)) ||
          capabilities is! List ||
          !capabilities.contains('work') ||
          !capabilities.contains('chapter') ||
          !capabilities.every(
            const {'work', 'chapter', 'search', 'discover'}.contains,
          ) ||
          !pluginHttpsUrl(
            s['base_url']?.toString() ?? '',
            hosts: hosts.cast<String>(),
          )) {
        throw const FormatException('插件来源声明无效');
      }
      if (s['referer'] != null &&
          !pluginHttpsUrl(
            s['referer'].toString(),
            hosts: hosts.cast<String>(),
          )) {
        throw const FormatException('插件 Referer 无效');
      }
      if (s['discover_views'] is! List ||
          (s['discover_views'] as List).length > 16 ||
          !(s['discover_views'] as List).every(
            (v) => v is String && RegExp(r'^[a-z0-9_-]{1,32}$').hasMatch(v),
          )) {
        throw const FormatException('插件发现页声明无效');
      }
      final filters = s['filter_options'];
      if (filters != null) {
        if (filters is! Map ||
            filters.keys.any(
              (key) =>
                  !const {'genre', 'status', 'region', 'sort'}.contains(key),
            ) ||
            filters.values.any(
              (values) =>
                  values is! List ||
                  values.length > 256 ||
                  values.toSet().length != values.length ||
                  values.any(
                    (value) =>
                        value is! String ||
                        value.trim().isEmpty ||
                        value.length > 64,
                  ),
            ) ||
            (filters.isNotEmpty && !capabilities.contains('discover'))) {
          throw const FormatException('插件分类筛选声明无效');
        }
      }
    }
  }
  final Map<String, dynamic> json;
  String get package => json['package_name'] as String;
  String get name => json['name'] as String;
  String get author => json['author']?.toString() ?? '未署名';
  String get description => json['description']?.toString() ?? '';
  int get minHostBuild => json['min_host_build'] as int;
  List<Map<String, dynamic>> get sources =>
      (json['sources'] as List).map(pluginMap).toList();
  String sourceId(String local) =>
      'apk_${sha256.convert(utf8.encode('$package/$local')).toString().substring(0, 40)}';
}

class InstalledApkPlugin {
  InstalledApkPlugin.fromJson(Map<String, dynamic> json)
    : package = json['package_name'] as String,
      versionCode = (json['version_code'] as num).toInt(),
      versionName = json['version_name']?.toString() ?? '',
      certificate = json['signer_sha256'] as String,
      sha256 = json['apk_sha256'] as String,
      size = (json['apk_size'] as num).toInt(),
      stopped = json['stopped'] == true,
      icon = pluginIconBytes(json),
      path = json['path']?.toString() ?? '',
      descriptor = ApkPluginDescriptor(pluginMap(json['descriptor'])) {
    if (descriptor.package != package ||
        !_digestPattern.hasMatch(certificate) ||
        !_digestPattern.hasMatch(sha256) ||
        versionCode < 1 ||
        size < 1 ||
        size > 32 * 1024 * 1024) {
      throw const FormatException('APK 插件包校验失败');
    }
  }
  final String package, versionName, certificate, sha256, path;
  final int versionCode, size;
  final bool stopped;
  final Uint8List? icon;
  final ApkPluginDescriptor descriptor;

  List<SourceDefinition> definitions() => descriptor.sources
      .map(
        (s) => SourceDefinition(
          id: descriptor.sourceId(s['id'] as String),
          name: s['name'] as String,
          contentType: s['content_type'] as String,
          adapterType: 'android_plugin',
          capabilities: (s['capabilities'] as List).cast<String>(),
          discoverViews: (s['discover_views'] as List).cast<String>(),
          filterOptions: {
            for (final entry in pluginMap(s['filter_options'] ?? {}).entries)
              entry.key: List<String>.unmodifiable(
                (entry.value as List).cast<String>(),
              ),
          },
          version: versionName,
          minClientVersion: descriptor.minHostBuild,
          config: {
            'package': package,
            'plugin_source': s['id'],
            'plugin_version': versionCode,
            'plugin_certificate': certificate,
            'plugin_sha256': sha256,
            'base_url': s['base_url'],
            'allowed_hosts': s['allowed_hosts'],
            'cdn_referer': s['referer'] ?? s['base_url'],
            'supports_https': true,
          },
        ),
      )
      .toList();
}

class MarketApkPlugin {
  MarketApkPlugin(this.json)
    : descriptor = ApkPluginDescriptor(pluginMap(json['descriptor'])),
      icon = pluginIconBytes(json) {
    if (json['package_name'] != descriptor.package ||
        !_digestPattern.hasMatch(certificate) ||
        !_digestPattern.hasMatch(sha256) ||
        versionCode < 1 ||
        size < 1 ||
        size > 32 * 1024 * 1024 ||
        !pluginHttpsUrl(url) ||
        !const {'ready', 'revoked', 'disabled'}.contains(status)) {
      throw const FormatException('插件市场条目无效');
    }
  }
  final Map<String, dynamic> json;
  final ApkPluginDescriptor descriptor;
  final Uint8List? icon;
  String get package => descriptor.package;
  int get versionCode => (json['version_code'] as num).toInt();
  String get versionName => json['version_name'] as String;
  String get certificate => json['signer_sha256'] as String;
  String get sha256 => json['apk_sha256'] as String;
  int get size => (json['apk_size'] as num).toInt();
  String get url => json['download_url'] as String;
  String get status => json['status'] as String;
  bool matches(InstalledApkPlugin installed) =>
      installed.package == package &&
      installed.versionCode == versionCode &&
      installed.certificate == certificate &&
      installed.sha256 == sha256 &&
      canonicalPluginJson(installed.descriptor.json) ==
          canonicalPluginJson(descriptor.json);
}
