import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'theme_extension.dart';

/// UI API 1: templates and nested overrides, with no executable runtime.
class UiPackage {
  UiPackage._(this.json);
  static const maxBytes = 512 * 1024;
  final Map<String, dynamic> json;
  String get id => json['id'] as String;
  String? get parent => json['extends'] as String?;
  int get parentVersion => json['parent_min_version'] as int? ?? 1;
  int get version => json['version_code'] as int;
  Map<String, dynamic> get overrides =>
      json['overrides'] as Map<String, dynamic>;

  factory UiPackage.parse(String text) {
    if (utf8.encode(text).length > maxBytes)
      throw const FormatException('界面包超过 512 KiB');
    final Object? value;
    try {
      value = jsonDecode(text);
    } catch (_) {
      throw const FormatException('界面包 JSON 无效');
    }
    const keys = {
      'arcshelf_ui',
      'id',
      'name',
      'author',
      'description',
      'license',
      'version_name',
      'version_code',
      'min_host_build',
      'template',
      'template_revision',
      'extends',
      'parent_min_version',
      'overrides',
    };
    if (value is! Map<String, dynamic> ||
        value.keys.any((k) => !keys.contains(k)) ||
        value['arcshelf_ui'] != 1)
      throw const FormatException('界面包格式不兼容');
    final data = Map<String, dynamic>.from(value);
    if (data['extends'] != null) {
      if (data['extends'] is! String ||
          !RegExp(r'^[a-z][a-z0-9_-]{0,63}$')
              .hasMatch(data['extends'] as String) ||
          data['template'] != null ||
          data['template_revision'] != null)
        throw const FormatException('子模板须继承一个已安装界面包');
      final min = data['parent_min_version'] ?? 1;
      if (min is! int || min < 1 || min > 2147483647)
        throw const FormatException('父模板版本无效');
    } else if (!const {'iphone', 'google'}.contains(data['template']) ||
        data['template_revision'] != 1 ||
        data['parent_min_version'] != null) {
      throw const FormatException('请选择 iPhone 或 Google API 1 模板');
    }
    data['overrides'] ??= <String, dynamic>{};
    final overrides = data['overrides'];
    if (overrides is! Map<String, dynamic> ||
        overrides.keys.any(
          (k) => !const {'light', 'dark', 'reader', 'ui'}.contains(k),
        ))
      throw const FormatException('界面覆盖字段不兼容');
    // Metadata and all nested UI fields are validated before installation.
    final pack = UiPackage._(_freeze(data));
    pack.resolve(null, metadataOnly: true);
    return pack;
  }

  AppearanceTheme resolve(
    AppearanceTheme? ancestor, {
    bool metadataOnly = false,
  }) {
    if (parent != null && ancestor == null && !metadataOnly)
      throw FormatException('请先安装父模板：$parent');
    if (ancestor != null && ancestor.versionCode < parentVersion)
      throw FormatException('请先更新父模板：$parent');
    final root =
        ancestor?.json ?? defaults(json['template'] as String? ?? 'google');
    final merged = merge(
      root,
      metadataOnly && parent != null ? <String, dynamic>{} : overrides,
    );
    for (final field in [
      'id',
      'name',
      'author',
      'description',
      'license',
      'version_name',
      'version_code',
      'min_host_build',
    ]) {
      merged[field] = json[field];
    }
    merged['arcshelf_theme'] = 1;
    return AppearanceTheme.parse(jsonEncode(merged));
  }

  static Map<String, dynamic> defaults(String template) => {
    'arcshelf_theme': 1,
    'template': template,
    'light': {
      'seed': template == 'iphone' ? '#007AFF' : '#5157B8',
      'background': template == 'iphone' ? '#F7F7F9' : '#F8F7FF',
      'surface': '#FFFFFF',
      'text': '#19191F',
    },
    'dark': {
      'seed': template == 'iphone' ? '#0A84FF' : '#C5C2FF',
      'background': template == 'iphone' ? '#000000' : '#111119',
      'surface': '#1C1C22',
      'text': '#F2F2F7',
    },
    'ui': {
      'navigation': template == 'iphone' ? 'floating' : 'bar',
      'collection_view': template == 'iphone' ? 'grid' : 'list',
      'columns': 2,
      'cover_ratio': template == 'iphone' ? .75 : .72,
      'radius': template == 'iphone' ? 20 : 24,
      'spacing': template == 'iphone' ? 14 : 6,
    },
  };

  static Map<String, dynamic> merge(
    Map<String, dynamic> base,
    Map<String, dynamic> patch,
  ) {
    final result = Map<String, dynamic>.from(base);
    for (final entry in patch.entries) {
      // Layout trees and arrays are atomic replacements; tokens merge by key.
      final old = result[entry.key], next = entry.value;
      result[entry.key] =
          old is Map<String, dynamic> &&
              next is Map<String, dynamic> &&
              !next.containsKey('type')
          ? merge(old, next)
          : next;
    }
    return result;
  }

  /// JSON descriptor or ZIP with manifest.json and explicitly ordered layers.
  static String decode(List<int> bytes) {
    if (bytes.isEmpty || bytes.length > maxBytes)
      throw const FormatException('界面包须为 512 KiB 以内的文件');
    if (bytes.length < 4 || bytes[0] != 0x50 || bytes[1] != 0x4b) {
      final text = utf8.decode(bytes);
      UiPackage.parse(text);
      return text;
    }
    try {
      final names = <String>{};
      var declared = 0;
      for (final header in ZipDirectory().headers(
        InputMemoryStream(bytes),
        verify: true,
      )) {
        if (names.length >= 18 ||
            !names.add(header.filename) ||
            !RegExp(r'^(manifest\.json|layers/|layers/[a-zA-Z0-9_-]+\.json)$')
                .hasMatch(header.filename) ||
            (header.filename == 'layers/' && header.uncompressedSize != 0) ||
            !const {0, 8}.contains(header.compressionMethod) ||
            header.generalPurposeBitFlag & 1 != 0 ||
            (header.externalFileAttributes >> 16) & 0xf000 == 0xa000 ||
            (declared += header.uncompressedSize) > maxBytes)
          throw const FormatException('界面包目录或大小无效');
      }
      final archive = ZipDecoder().decodeBytes(bytes, verify: true);
      if (archive.files.length > 18) throw const FormatException('界面包文件过多');
      final files = <String, String>{};
      var total = 0;
      for (final file in archive) {
        // Ordinary ZIP tools may include this explicit, empty directory entry.
        if (file.name == 'layers/' && !file.isSymbolicLink && file.size == 0) {
          continue;
        }
        if (!file.isFile ||
            file.isSymbolicLink ||
            !RegExp(r'^(manifest\.json|layers/[a-zA-Z0-9_-]+\.json)$')
                .hasMatch(file.name) ||
            files.containsKey(file.name) ||
            file.size < 0 ||
            (total += file.size) > maxBytes)
          throw const FormatException('界面包目录或大小无效');
        final content = file.content;
        if (content.length != file.size)
          throw const FormatException('界面包文件不完整');
        files[file.name] = utf8.decode(content);
      }
      final raw =
          jsonDecode(files['manifest.json'] ?? '') as Map<String, dynamic>;
      final manifest = Map<String, dynamic>.from(raw);
      final layers = manifest.remove('layers') ?? <dynamic>[];
      if (layers is! List ||
          layers.length > 16 ||
          layers.toSet().length != layers.length ||
          layers.any(
            (v) =>
                v is! String || !files.containsKey(v) || v == 'manifest.json',
          ) ||
          files.length != layers.length + 1)
        throw const FormatException('界面包图层清单无效');
      var overrides = Map<String, dynamic>.from(
        manifest['overrides'] as Map? ?? {},
      );
      for (final name in layers) {
        final layer = jsonDecode(files[name]!);
        if (layer is! Map<String, dynamic>)
          throw const FormatException('界面图层必须是对象');
        overrides = merge(overrides, layer);
      }
      manifest['overrides'] = overrides;
      final text = jsonEncode(manifest);
      UiPackage.parse(text);
      return text;
    } catch (e) {
      if (e is FormatException) rethrow;
      throw const FormatException('界面包损坏或格式不兼容');
    }
  }

  Uint8List encode() {
    final content = utf8.encode(jsonEncode(json));
    return Uint8List.fromList(
      ZipEncoder().encode(
        Archive()
          ..addFile(ArchiveFile('manifest.json', content.length, content)),
      ),
    );
  }

  bool sameDocument(UiPackage other) {
    Object? sorted(Object? v) => v is Map<String, dynamic>
        ? {for (final k in (v.keys.toList()..sort())) k: sorted(v[k])}
        : v is List
        ? v.map(sorted).toList()
        : v;
    return jsonEncode(sorted(json)) == jsonEncode(sorted(other.json));
  }

  static UiPackage starter(String template) => UiPackage.parse(
    jsonEncode({
      'arcshelf_ui': 1,
      'id': 'my_$template',
      'name': template == 'iphone' ? '我的 iPhone 界面' : '我的 Google 界面',
      'author': 'Your name',
      'description': '基于内置模板的界面包',
      'license': 'PolyForm Noncommercial 1.0.0',
      'version_name': '1.0.0',
      'version_code': 1,
      'min_host_build': 102,
      'template': template,
      'template_revision': 1,
      'overrides': <String, dynamic>{},
    }),
  );
}

Map<String, dynamic> _freeze(Map<String, dynamic> value) => Map.unmodifiable(
  value.map(
    (k, v) => MapEntry(
      k,
      v is Map<String, dynamic>
          ? _freeze(v)
          : v is List
          ? List.unmodifiable(
              v.map((e) => e is Map<String, dynamic> ? _freeze(e) : e),
            )
          : v,
    ),
  ),
);
