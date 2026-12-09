import 'dart:convert';
import 'dart:typed_data';

import '../services/apk_plugin_manifest.dart';

final featureId = RegExp(r'^[a-z][a-z0-9_.-]{0,79}$');
final featurePackage = RegExp(r'^[a-z][a-z0-9_]*(?:\.[a-z][a-z0-9_]*){2,12}$');
const featurePermissions = {
  'selection.read': '读取你提供的文字',
  'work.read': '读取当前作品与章节信息',
  'notes.write': '向本机笔记添加内容',
  'files.read': '读取你本次选择的文件（最多 1 MB）',
  'network': '声明需要联网（实际网络权限由 Android 管理）',
};

String featureText(dynamic value, int max, {bool empty = false}) {
  if (value is! String ||
      value.length > max ||
      (!empty && value.trim().isEmpty)) {
    throw const FormatException('功能插件文字字段无效');
  }
  return value;
}

class FeatureField {
  FeatureField(Map<String, dynamic> data)
    : id = featureText(data['id'], 80),
      label = featureText(data['label'], 80),
      type = featureText(data['type'], 20),
      options = List<String>.from(data['options'] as List? ?? const []),
      required = data['required'] == true {
    if (!featureId.hasMatch(id) ||
        !const {
          'text',
          'multiline',
          'number',
          'boolean',
          'enum',
        }.contains(type) ||
        options.length > 32 ||
        options.any((e) => e.isEmpty || e.length > 100) ||
        (type == 'enum' && options.isEmpty)) {
      throw const FormatException('功能参数声明无效');
    }
  }
  final String id, label, type;
  final List<String> options;
  final bool required;
}

class FeatureAction {
  FeatureAction(Map<String, dynamic> data)
    : id = featureText(data['id'], 80),
      title = featureText(data['title'], 80),
      description = featureText(data['description'] ?? '', 1000, empty: true),
      category = featureText(data['category'] ?? 'tools', 40),
      permissions = List<String>.from(data['permissions'] as List? ?? const []),
      contexts = List<String>.from(
        data['contexts'] as List? ?? const ['global'],
      ),
      fields = (data['fields'] as List? ?? const [])
          .map((e) => FeatureField(pluginMap(e)))
          .toList(growable: false),
      timeoutSeconds = data['timeout_seconds'] as int? ?? 60 {
    if (!featureId.hasMatch(id) ||
        permissions.length > featurePermissions.length ||
        permissions.toSet().length != permissions.length ||
        !permissions.every(featurePermissions.containsKey) ||
        contexts.isEmpty ||
        !contexts.every(
          const {'global', 'reader', 'selection', 'work'}.contains,
        ) ||
        fields.length > 16 ||
        fields.map((e) => e.id).toSet().length != fields.length ||
        timeoutSeconds < 10 ||
        timeoutSeconds > 300) {
      throw const FormatException('功能动作声明不兼容');
    }
  }
  final String id, title, description, category;
  final List<String> permissions, contexts;
  final List<FeatureField> fields;
  final int timeoutSeconds;
}

class FeaturePlugin {
  FeaturePlugin.fromJson(Map<String, dynamic> data)
    : package = featureText(data['package_name'], 240),
      certificate = featureText(data['signer_sha256'], 64),
      sha256 = featureText(data['apk_sha256'], 64),
      version = data['version_code'] as int,
      versionName = featureText(data['version_name'] ?? '', 80, empty: true),
      size = data['apk_size'] as int,
      path = data['path'] as String? ?? '',
      stopped = data['stopped'] == true,
      androidPermissions = List<String>.from(
        data['requested_permissions'] as List? ?? const [],
      ),
      descriptor = pluginMap(data['descriptor']),
      icon = pluginIconBytes(data) {
    if (!featurePackage.hasMatch(package) ||
        version < 1 ||
        size < 1 ||
        size > 96 * 1024 * 1024 ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(certificate) ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(sha256) ||
        descriptor['package_name'] != package ||
        descriptor['kind'] != 'feature' ||
        descriptor['api_version'] != 1 ||
        !(descriptor['service'] is String &&
            (descriptor['service'] as String).startsWith('$package.')) ||
        descriptor['min_host_build'] is! int ||
        minHostBuild < 1 ||
        utf8.encode(jsonEncode(descriptor)).length > 65536) {
      throw const FormatException('功能插件 API、身份或大小无效');
    }
    featureText(descriptor['name'], 80);
    featureText(descriptor['author'], 80);
    featureText(descriptor['description'] ?? '', 4000, empty: true);
    featureText(descriptor['license'], 100);
    final raw = descriptor['actions'];
    if (raw is! List || raw.isEmpty || raw.length > 64)
      throw const FormatException('功能清单无效');
    actions = raw
        .map((e) => FeatureAction(pluginMap(e)))
        .toList(growable: false);
    if (actions.map((e) => e.id).toSet().length != actions.length)
      throw const FormatException('功能 ID 重复');
  }
  final String package, certificate, sha256, versionName, path;
  final int version, size;
  final bool stopped;
  final List<String> androidPermissions;
  final Map<String, dynamic> descriptor;
  final Uint8List? icon;
  late final List<FeatureAction> actions;
  String get name => descriptor['name'] as String;
  String get author => descriptor['author'] as String;
  int get minHostBuild => descriptor['min_host_build'] as int;
  Map<String, dynamic> get identity => {
    'package': package,
    'certificate': certificate,
    'sha256': sha256,
    'version': version,
  };
}

class FeatureResult {
  FeatureResult(Map<String, dynamic> data)
    : title = featureText(data['title'] ?? '处理结果', 120),
      text = featureText(data['text'] ?? '', 200000, empty: true),
      items = List<String>.from(data['items'] as List? ?? const []),
      note = data['note'] == null ? null : pluginMap(data['note']),
      attachment = data['attachment'] == null
          ? null
          : pluginMap(data['attachment']) {
    if (utf8.encode(jsonEncode(data)).length > 2 * 1024 * 1024 ||
        items.length > 1000 ||
        items.any((e) => e.length > 1000)) {
      throw const FormatException('功能结果过大');
    }
    if (note != null) {
      featureText(note!['text'], 100000);
    }
    if (attachment != null) {
      final name = featureText(attachment!['name'], 100);
      if (!RegExp(
            r'^[^/\\\x00-\x1f]{1,90}\.(txt|md|json|epub|csv)$',
            caseSensitive: false,
          ).hasMatch(name) ||
          name.startsWith('.')) {
        throw const FormatException('导出文件名称或类型无效');
      }
      featureText(attachment!['mime'], 100);
      final encoded = featureText(attachment!['base64'], 1398104);
      if (base64Decode(encoded).length > 1024 * 1024)
        throw const FormatException('导出文件超过 1 MB');
    }
  }
  final String title, text;
  final List<String> items;
  final Map<String, dynamic>? note, attachment;
}

class FeatureInvocation {
  const FeatureInvocation({
    this.action,
    this.context = const {},
    this.text = '',
  });
  final String? action;
  final Map<String, dynamic> context;
  final String text;
}

class FeatureInput {
  FeatureInput(this.name, this.mime, this.bytes) {
    if (bytes.isEmpty ||
        bytes.length > 1024 * 1024 ||
        name.isEmpty ||
        name.length > 100 ||
        name.contains('/') ||
        name.contains('\\') ||
        name.runes.any((c) => c < 32)) {
      throw const FormatException('请选择不超过 1 MB 的有效文件');
    }
  }
  final String name, mime;
  final Uint8List bytes;
}
