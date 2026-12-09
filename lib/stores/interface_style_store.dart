import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/interface_theme.dart';
import '../models/app_design.dart';

enum InterfaceStyle {
  immersive('原版', '大封面 · 柔光 · 悬浮导航', Icons.auto_awesome_outlined),
  minimal('iPhone', 'Liquid Glass · 内容优先 · 悬浮工具', Icons.phone_iphone_rounded),
  soft('Google', 'Material 3 Expressive · 形状 · 动效', Icons.widgets_rounded);

  const InterfaceStyle(this.label, this.description, this.icon);
  final String label, description;
  final IconData icon;
  UiDesign get design => switch (this) {
    immersive => UiDesign.original,
    minimal => UiDesign.cupertino,
    soft => UiDesign.material,
  };

  InterfaceTheme get layout => switch (this) {
    immersive => const InterfaceTheme(),
    minimal => const InterfaceTheme(
      navigation: 'floating',
      radius: 12,
      spacing: 12,
      collectionView: 'grid',
      columns: 2,
      coverRatio: .75,
      discoveryHero: 'none',
    ),
    soft => const InterfaceTheme(
      navigation: 'bar',
      radius: 24,
      spacing: 6,
      collectionView: 'list',
      columns: 2,
      coverRatio: .72,
      discoveryHero: 'compact',
    ),
  };
}

class InterfaceStyleStore extends ChangeNotifier {
  static final instance = InterfaceStyleStore();
  InterfaceStyle _style = InterfaceStyle.immersive;
  InterfaceStyle get style => _style;
  Future<void> start() async {
    final value = (await SharedPreferences.getInstance()).getString(
      'interface_style_v1',
    );
    _style =
        InterfaceStyle.values.where((s) => s.name == value).firstOrNull ??
        InterfaceStyle.immersive;
    notifyListeners();
  }

  Future<void> select(InterfaceStyle style) async {
    if (!await (await SharedPreferences.getInstance()).setString(
      'interface_style_v1',
      style.name,
    )) {
      throw StateError('外观保存失败，请重试');
    }
    _style = style;
    notifyListeners();
  }
}
