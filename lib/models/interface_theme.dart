import 'package:flutter/material.dart';

/// Interface API 1. Layout trees arrange native, capability-bound components.
/// Long book/chapter feeds stay lazy slivers, never nested shrink-wrapped lists.
class InterfaceTheme extends ThemeExtension<InterfaceTheme> {
  const InterfaceTheme({
    this.navigation = 'floating',
    this.navigationOrder = const [0, 1, 2, 3, 4],
    this.radius = 22,
    this.spacing = 14,
    this.textScale = 1,
    this.collectionView = 'grid',
    this.columns = 3,
    this.coverRatio = .75,
    this.discoveryHero = 'cover',
    this.home,
    this.detail,
    this.pageOrder = const {},
    this.controlRadius,
    this.glass = true,
  });
  final String navigation, collectionView, discoveryHero;
  final List<int> navigationOrder;
  final double radius, spacing, textScale, coverRatio;
  final int columns;
  final InterfaceNode? home, detail;
  final Map<String, List<String>> pageOrder;
  final double? controlRadius;
  final bool glass;
  static const pageSections = <String, List<String>>{
    'plugins': ['header', 'controls', 'apk', 'json', 'empty', 'footer'],
    'discover': [
      'header',
      'search',
      'filters',
      'status',
      'books',
      'more',
      'footer',
    ],
    'shelf': ['status', 'continue', 'books', 'footer'],
    'settings': [
      'appearance',
      'reader',
      'downloads',
      'webdav',
      'plugins',
      'advanced',
      'about',
    ],
    'search': ['search', 'summary', 'filters'],
    'downloads': ['header', 'filters'],
  };
  static InterfaceTheme of(BuildContext context) =>
      Theme.of(context).extension<InterfaceTheme>() ?? const InterfaceTheme();

  factory InterfaceTheme.parse(Object? value) {
    final data = _map(value, const {
      'navigation',
      'navigation_order',
      'radius',
      'spacing',
      'text_scale',
      'collection_view',
      'columns',
      'cover_ratio',
      'discovery_hero',
      'home',
      'detail',
      'page_order',
      'control_radius',
      'glass',
    });
    final navigation = _choice(data['navigation'], const {
      'floating',
      'bar',
      'rail',
    }, 'floating');
    final view = _choice(data['collection_view'], const {
      'grid',
      'list',
    }, 'grid');
    final hero = _choice(data['discovery_hero'], const {
      'cover',
      'compact',
      'none',
    }, 'cover');
    final pageOrder = <String, List<String>>{};
    if (data['page_order'] != null) {
      final pages = _map(data['page_order'], pageSections.keys.toSet());
      for (final entry in pages.entries) {
        final names = entry.value, expected = pageSections[entry.key]!;
        if (names is! List ||
            names.length != expected.length ||
            names.toSet().length != expected.length ||
            !names.every(expected.contains))
          throw const FormatException('页面分区须完整保留且不重复');
        pageOrder[entry.key] = List<String>.unmodifiable(names);
      }
    }
    if (data['glass'] != null && data['glass'] is! bool)
      throw const FormatException('玻璃材质选项无效');
    const ids = ['local', 'shelf', 'discover', 'plugins', 'settings'];
    final order = data['navigation_order'] ?? ids;
    if (order is! List ||
        order.length != 5 ||
        order.toSet().length != 5 ||
        !order.every(ids.contains)) {
      throw const FormatException('导航必须保留五个入口且不重复');
    }
    final columns = _number(data['columns'], 3, 2, 6);
    if (columns != columns.roundToDouble())
      throw const FormatException('网格列数必须是整数');
    InterfaceNode? tree(String key, Set<String> slots, Set<String> required) {
      if (!data.containsKey(key)) return null;
      var count = 0;
      final seen = <String>{};
      InterfaceNode read(Object? raw, int depth, bool boxed) {
        if (++count > 64 || depth > 8) throw const FormatException('界面布局过于复杂');
        final node = _map(raw, const {
          'type',
          'action',
          'label',
          'children',
          'child',
          'name',
          'text',
          'size',
          'weight',
          'tone',
          'padding',
          'gap',
          'radius',
        });
        final type = node['type'];
        final allowed = switch (type) {
          'column' || 'row' => const {'type', 'children', 'gap', 'padding'},
          'card' => const {'type', 'child', 'padding', 'radius', 'tone'},
          'action' => const {'type', 'action', 'label'},
          'slot' => const {'type', 'name'},
          'text' => const {'type', 'text', 'size', 'weight', 'tone'},
          'gap' => const {'type', 'size'},
          _ => throw const FormatException('界面组件不受支持'),
        };
        if (node.keys.any((k) => !allowed.contains(k))) {
          throw const FormatException('界面组件字段不兼容');
        }
        if (type == 'slot') {
          final name = node['name'];
          if (name is! String ||
              !slots.contains(name) ||
              !seen.add(name) ||
              (boxed && const {'books', 'chapters'}.contains(name))) {
            throw const FormatException('布局组件重复、缺失或列表被嵌入卡片');
          }
        }
        if (type == 'action') {
          final id = node['action'], label = node['label'];
          if (id is! String ||
              !RegExp(
                r'^[a-z][a-z0-9_]*(?:\.[a-z][a-z0-9_]*){2,12}/[a-z][a-z0-9_.-]{0,79}$',
              ).hasMatch(id) ||
              label is! String ||
              label.trim().isEmpty ||
              label.length > 80)
            throw const FormatException('功能按钮声明无效');
        }
        if (type == 'text') {
          final text = node['text'];
          if (text is! String || text.trim().isEmpty || text.length > 200) {
            throw const FormatException('布局文字无效');
          }
          _number(node['size'], 18, 10, 48);
          _choice(node['weight'], const {
            'regular',
            'medium',
            'bold',
          }, 'regular');
        }
        _number(node['padding'], 0, 0, 32);
        _number(node['gap'], 0, 0, 32);
        _number(node['radius'], 22, 0, 32);
        if (type == 'gap') _number(node['size'], 14, 0, 64);
        _choice(node['tone'], const {'surface', 'accent', 'muted'}, 'surface');
        final children = <InterfaceNode>[];
        if (type == 'row' || type == 'column') {
          final list = node['children'];
          if (list is! List || list.isEmpty || list.length > 16) {
            throw const FormatException('布局子组件无效');
          }
          for (final child in list) {
            children.add(read(child, depth + 1, boxed || type == 'row'));
          }
        } else if (type == 'card') {
          children.add(read(node['child'], depth + 1, true));
        }
        return InterfaceNode(
          Map.unmodifiable(node),
          List.unmodifiable(children),
        );
      }

      final result = read(data[key], 0, false);
      if (result.type != 'column' || !seen.containsAll(required)) {
        throw const FormatException('页面须使用 column 并保留必要功能入口');
      }
      return result;
    }

    return InterfaceTheme(
      navigation: navigation,
      navigationOrder: List.unmodifiable(
        order.map((v) => ids.indexOf(v as String)),
      ),
      radius: _number(data['radius'], 22, 0, 32),
      spacing: _number(data['spacing'], 14, 4, 28),
      textScale: _number(data['text_scale'], 1, .9, 1.2),
      collectionView: view,
      columns: columns.toInt(),
      coverRatio: _number(data['cover_ratio'], .75, .6, 1.2),
      discoveryHero: hero,
      pageOrder: Map.unmodifiable(pageOrder),
      controlRadius: data['control_radius'] == null
          ? null
          : _number(data['control_radius'], 24, 0, 48),
      glass: data['glass'] as bool? ?? true,
      home: tree(
        'home',
        const {'import', 'search', 'filters', 'continue', 'books', 'summary'},
        const {'import', 'search', 'filters', 'books'},
      ),
      detail: tree(
        'detail',
        const {'poster', 'title', 'routes', 'description', 'chapters'},
        const {'title', 'routes', 'description', 'chapters'},
      ),
    );
  }

  @override
  InterfaceTheme copyWith() => this;
  @override
  InterfaceTheme lerp(covariant InterfaceTheme? other, double t) =>
      t < .5 ? this : other ?? this;
}

class InterfaceNode {
  const InterfaceNode(this.data, this.children);
  final Map<String, dynamic> data;
  final List<InterfaceNode> children;
  String get type => data['type'] as String;
  double number(String key, double fallback) =>
      (data[key] as num?)?.toDouble() ?? fallback;
}

Map<String, dynamic> _map(Object? value, Set<String> keys) {
  if (value is! Map<String, dynamic> ||
      value.keys.any((k) => !keys.contains(k))) {
    throw const FormatException('界面包含不支持的字段');
  }
  return value;
}

String _choice(Object? value, Set<String> choices, String fallback) {
  if (value == null) return fallback;
  if (value is! String || !choices.contains(value))
    throw const FormatException('界面选项无效');
  return value;
}

double _number(Object? value, double fallback, double min, double max) {
  if (value == null) return fallback;
  if (value is! num || !value.isFinite || value < min || value > max) {
    throw const FormatException('界面尺寸超出支持范围');
  }
  return value.toDouble();
}
