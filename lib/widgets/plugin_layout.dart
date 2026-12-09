import 'package:flutter/material.dart';

import '../models/interface_theme.dart';

/// Native plugin pages share the same quiet surfaces as the reading library.
class PluginShortcut extends StatelessWidget {
  const PluginShortcut({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.highlight = false,
  });
  final IconData icon;
  final String title, subtitle;
  final VoidCallback? onTap;
  final bool highlight;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: highlight
          ? Color.alphaBlend(
              cs.primary.withValues(alpha: .08),
              cs.surfaceContainerLow,
            )
          : cs.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(InterfaceTheme.of(context).radius),
        side: BorderSide(color: cs.outlineVariant.withValues(alpha: .18)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(13),
          child: LayoutBuilder(
            builder: (context, size) {
              final vertical =
                  size.maxWidth < 112 ||
                  MediaQuery.textScalerOf(context).scale(14) > 18;
              final badge = Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: cs.primary.withValues(alpha: .10),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, size: 21, color: cs.primary),
              );
              final text = Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 2,
                    style: TextStyle(
                      fontSize: 14,
                      height: 1.3,
                      fontWeight: FontWeight.w700,
                      color: cs.onSurface,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    maxLines: 2,
                    style: TextStyle(
                      fontSize: 10,
                      height: 1.35,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ],
              );
              if (vertical)
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [badge, const SizedBox(height: 9), text],
                );
              return Row(
                children: [
                  badge,
                  const SizedBox(width: 10),
                  Expanded(child: text),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class PluginFilterChip extends StatelessWidget {
  const PluginFilterChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onSelected,
  });
  final String label;
  final bool selected;
  final VoidCallback onSelected;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      showCheckmark: false,
      onSelected: (_) => onSelected(),
      labelStyle: TextStyle(
        fontSize: 12,
        fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
        color: selected ? cs.primary : cs.onSurfaceVariant,
      ),
      selectedColor: cs.primary.withValues(alpha: .12),
      backgroundColor: Colors.transparent,
      side: BorderSide.none,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
      padding: const EdgeInsets.symmetric(horizontal: 3),
      visualDensity: const VisualDensity(horizontal: -1, vertical: -1),
    );
  }
}

InputDecoration pluginSearchDecoration(
  BuildContext context, {
  required String hint,
  Widget? suffix,
}) {
  final cs = Theme.of(context).colorScheme;
  OutlineInputBorder border(Color color) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(16),
    borderSide: BorderSide(color: color, width: .8),
  );
  return InputDecoration(
    hintText: hint,
    isDense: true,
    hintStyle: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
    prefixIcon: Icon(
      Icons.search_rounded,
      size: 21,
      color: cs.onSurfaceVariant,
    ),
    suffixIcon: suffix,
    filled: true,
    fillColor: cs.surfaceContainerLow,
    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
    border: border(Colors.transparent),
    enabledBorder: border(Colors.transparent),
    focusedBorder: border(cs.primary.withValues(alpha: .45)),
  );
}
