import 'package:flutter/material.dart';

import 'studio_motion.dart';
import '../models/interface_theme.dart';
import '../models/app_design.dart';

/// Shared visual vocabulary for the collection, discovery and account pages.
class StudioPageHeader extends StatelessWidget implements PreferredSizeWidget {
  const StudioPageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.eyebrow,
    this.actions = const [],
  });

  final String title;
  final String? subtitle;
  final String? eyebrow;
  final List<Widget> actions;

  @override
  Size get preferredSize => Size.fromHeight(eyebrow == null ? 112 : 144);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final design = AppDesign.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 18, 16, 14),
      child: Row(
        children: [
          Expanded(
            child: StudioReveal(
              offset: 10,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (eyebrow != null) ...[
                    Text(
                      eyebrow!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10,
                        letterSpacing: 2.2,
                        color: cs.primary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 7),
                  ],
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: design.apple
                          ? 34
                          : design.google
                          ? 32
                          : InterfaceTheme.of(context).navigation == 'floating'
                          ? 30
                          : 26,
                      height: 1.15,
                      letterSpacing: -1,
                      fontWeight: design.apple
                          ? FontWeight.w700
                          : design.google
                          ? FontWeight.w400
                          : FontWeight.w800,
                    ),
                  ),
                  if (subtitle != null && design.original) ...[
                    const SizedBox(height: 7),
                    Text(
                      subtitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.35,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (actions.isNotEmpty) ...[const SizedBox(width: 8), ...actions],
        ],
      ),
    );
  }
}

class StudioPanel extends StatelessWidget {
  const StudioPanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(20),
  });
  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final design = AppDesign.of(context);
    return Material(
      color: design.original
          ? cs.surfaceContainerLow.withValues(alpha: .88)
          : cs.surfaceContainerLow,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(
          design.apple ? 10 : InterfaceTheme.of(context).radius,
        ),
        side: design.original
            ? BorderSide(color: cs.outlineVariant.withValues(alpha: .28))
            : BorderSide.none,
      ),
      child: Padding(padding: padding, child: child),
    );
  }
}

class StudioSectionTitle extends StatelessWidget {
  const StudioSectionTitle({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
  });
  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w700,
                letterSpacing: -.5,
              ),
            ),
            if (subtitle != null) ...[
              const SizedBox(height: 5),
              Text(
                subtitle!,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.5,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
      ),
      if (trailing != null) ...[const SizedBox(width: 12), trailing!],
    ],
  );
}
