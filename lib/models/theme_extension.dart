import 'dart:convert';

import 'package:flutter/material.dart';

import 'interface_theme.dart';

/// Appearance API 1 is data only: opaque colors, with no fonts, URLs or code.
class AppearanceTheme {
  AppearanceTheme._(
    this.json,
    this.light,
    this.dark,
    this.readerLight,
    this.readerDark,
    this.interface,
  );
  static const maxBytes = 128 * 1024;
  final Map<String, dynamic> json;
  final ExtensionColors light, dark;
  final InterfaceTheme? interface;
  final ExtensionReaderColors? readerLight, readerDark;
  String get id => json['id'] as String;
  String get name => json['name'] as String;
  String get author => json['author'] as String;
  String get description => json['description'] as String;
  String get license => json['license'] as String;
  String get versionName => json['version_name'] as String;
  int get versionCode => json['version_code'] as int;
  int get minHostBuild => json['min_host_build'] as int;
  bool get hasReader => readerLight != null;
  String? get template => json['template'] as String?;

  factory AppearanceTheme.parse(String text) {
    if (utf8.encode(text).length > maxBytes) {
      throw const FormatException('主题文件不能超过 128 KiB');
    }
    final data = _object(jsonDecode(text), const {
      'arcshelf_theme',
      'id',
      'name',
      'author',
      'description',
      'license',
      'version_name',
      'version_code',
      'min_host_build',
      'light',
      'dark',
      'reader',
      'ui',
      'template',
    });
    if (data['arcshelf_theme'] != 1) {
      throw const FormatException('主题格式不兼容');
    }
    if (data['template'] != null &&
        !const {'iphone', 'google'}.contains(data['template'])) {
      throw const FormatException('基础界面模板无效');
    }
    for (final entry in const {
      'id': 64,
      'name': 80,
      'author': 80,
      'description': 2000,
      'license': 100,
      'version_name': 40,
    }.entries) {
      final value = data[entry.key];
      if (value is! String ||
          value.trim().isEmpty ||
          value.length > entry.value ||
          value.contains(RegExp(r'[\x00-\x08\x0b-\x1f]'))) {
        throw FormatException('主题资料无效：${entry.key}');
      }
    }
    if (!RegExp(r'^[a-z][a-z0-9_-]{0,63}$').hasMatch(data['id'] as String)) {
      throw const FormatException('主题 ID 格式无效');
    }
    for (final field in ['version_code', 'min_host_build']) {
      final value = data[field];
      if (value is! int || value < 1 || value > 2147483647) {
        throw FormatException('主题版本无效：$field');
      }
    }
    final light = ExtensionColors.parse(data['light'], Brightness.light);
    final dark = ExtensionColors.parse(data['dark'], Brightness.dark);
    ExtensionReaderColors? readerLight, readerDark;
    if (data.containsKey('reader')) {
      final reader = _object(data['reader'], const {'light', 'dark'});
      readerLight = ExtensionReaderColors.parse(reader['light']);
      readerDark = ExtensionReaderColors.parse(reader['dark']);
    }
    // Freeze nested maps as well; a preview cannot be mutated after validation.
    return AppearanceTheme._(
      _freeze(data),
      light,
      dark,
      readerLight,
      readerDark,
      data.containsKey('ui') ? InterfaceTheme.parse(data['ui']) : null,
    );
  }

  ExtensionReaderColors? readerFor(Brightness brightness) =>
      brightness == Brightness.dark ? readerDark : readerLight;
}

Map<String, dynamic> _freeze(Map<String, dynamic> data) =>
    Map.unmodifiable(data.map((k, v) => MapEntry(k, _freezeValue(v))));
Object? _freezeValue(Object? value) => value is Map<String, dynamic>
    ? _freeze(value)
    : value is List
    ? List.unmodifiable(value.map(_freezeValue))
    : value;

Map<String, dynamic> _object(Object? value, Set<String> keys) {
  if (value is! Map<String, dynamic> ||
      value.keys.any((k) => !keys.contains(k))) {
    throw const FormatException('主题包含不支持的字段');
  }
  return value;
}

Color _color(Object? value) {
  if (value is! String || !RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(value)) {
    throw const FormatException('主题颜色必须使用 #RRGGBB');
  }
  return Color(0xff000000 | int.parse(value.substring(1), radix: 16));
}

double themeContrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return x > y ? (x + .05) / (y + .05) : (y + .05) / (x + .05);
}

void _contrast(Color text, Color background, double minimum) {
  if (themeContrast(text, background) < minimum) {
    throw const FormatException('主题文字与背景对比不足，请调整配色');
  }
}

class ExtensionColors {
  ExtensionColors._(this.seed, this.background, this.surface, this.text);
  final Color seed, background, surface, text;
  factory ExtensionColors.parse(Object? value, Brightness brightness) {
    final data = _object(value, const {
      'seed',
      'background',
      'surface',
      'text',
    });
    final seed = _color(data['seed']), background = _color(data['background']);
    final surface = _color(data['surface']), text = _color(data['text']);
    _contrast(text, background, 4.5);
    _contrast(text, surface, 4.5);
    if ((brightness == Brightness.light &&
            background.computeLuminance() < .5) ||
        (brightness == Brightness.dark && background.computeLuminance() > .2)) {
      throw const FormatException('浅色与深色色板的背景亮度不匹配');
    }
    return ExtensionColors._(seed, background, surface, text);
  }
}

class ExtensionReaderColors {
  ExtensionReaderColors._(
    this.background,
    this.text,
    this.title,
    this.secondary,
  );
  final Color background, text, title, secondary;
  factory ExtensionReaderColors.parse(Object? value) {
    final data = _object(value, const {
      'background',
      'text',
      'title',
      'secondary',
    });
    final background = _color(data['background']), text = _color(data['text']);
    final title = _color(data['title']), secondary = _color(data['secondary']);
    _contrast(text, background, 4.5);
    _contrast(title, background, 4.5);
    _contrast(secondary, background, 3);
    return ExtensionReaderColors._(background, text, title, secondary);
  }
}
