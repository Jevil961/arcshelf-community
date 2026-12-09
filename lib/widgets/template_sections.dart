import 'package:flutter/material.dart';

import '../models/interface_theme.dart';

/// Reorders lazy native sections without replacing their callbacks or feeds.
List<Widget> templateSections(
  BuildContext context,
  String page,
  Map<String, List<Widget>> sections,
) {
  final order =
      InterfaceTheme.of(context).pageOrder[page] ?? sections.keys.toList();
  return [for (final name in order) ...sections[name] ?? const <Widget>[]];
}
