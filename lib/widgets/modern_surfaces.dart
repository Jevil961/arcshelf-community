import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../core/performance_tier.dart';
import '../models/interface_theme.dart';

/// Navigation material only; book covers and reading paper stay opaque.
class NavigationGlass extends StatelessWidget {
  const NavigationGlass({
    super.key,
    required this.child,
    this.radius = 32,
    this.tint,
  });
  final Widget child;
  final double radius;
  final Color? tint;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), media = MediaQuery.of(context);
    final dark = theme.brightness == Brightness.dark;
    final opaque =
        PerformanceConfig.powerSave ||
        !InterfaceTheme.of(context).glass ||
        media.highContrast ||
        media.accessibleNavigation;
    final shape = BorderRadius.circular(
      InterfaceTheme.of(context).controlRadius ?? radius,
    );
    Widget surface = DecoratedBox(
      decoration: BoxDecoration(
        color:
            tint ??
            (dark ? const Color(0xFF252527) : const Color(0xFFFDFDFE))
                .withValues(
                  alpha: opaque
                      ? 1
                      : dark
                      ? .78
                      : .73,
                ),
        borderRadius: shape,
        border: Border.all(
          color: dark
              ? Colors.white.withValues(alpha: .18)
              : Colors.white.withValues(alpha: .95),
          width: 1,
        ),
        gradient: opaque
            ? null
            : LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Colors.white.withValues(alpha: dark ? .10 : .30),
                  Colors.white.withValues(alpha: .015),
                  Colors.white.withValues(alpha: dark ? .025 : .16),
                ],
                stops: const [0, .55, 1],
              ),
      ),
      child: child,
    );
    if (!opaque)
      surface = BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: surface,
      );
    return RepaintBoundary(
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: shape,
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: dark ? .16 : .05),
              blurRadius: 16,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: ClipRRect(borderRadius: shape, child: surface),
      ),
    );
  }
}

class LiquidNavigationDock extends StatelessWidget {
  const LiquidNavigationDock({
    super.key,
    required this.selected,
    required this.items,
    required this.onSelected,
    required this.onSearch,
    this.compact = false,
  });
  final int selected;
  final List<({IconData icon, String label})> items;
  final ValueChanged<int> onSelected;
  final VoidCallback onSearch;
  final bool compact;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final scale = MediaQuery.textScalerOf(context).scale(11) / 11;
    final horizontal = compact && scale <= 1.2;
    final search = MediaQuery.sizeOf(context).width >= 340 && scale <= 1.2;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 320);
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(12, 8, 12, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: NavigationGlass(
              child: Padding(
                padding: const EdgeInsets.all(5),
                child: AnimatedSize(
                  duration: duration,
                  curve: Curves.easeOutCubic,
                  child: Row(
                    children: [
                      for (var i = 0; i < items.length; i++)
                        Expanded(
                          child: Semantics(
                            label: items[i].label,
                            selected: i == selected,
                            button: true,
                            onTap: () => onSelected(i),
                            excludeSemantics: true,
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () => onSelected(i),
                              child: AnimatedContainer(
                                duration: duration,
                                curve: Curves.easeOutCubic,
                                constraints: BoxConstraints(
                                  minHeight: horizontal
                                      ? 46
                                      : 58 + (scale - 1).clamp(0, 2) * 14,
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 2,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: i == selected
                                      ? cs.onSurface.withValues(alpha: .085)
                                      : Colors.transparent,
                                  borderRadius: BorderRadius.circular(28),
                                ),
                                child: horizontal
                                    ? Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          Icon(
                                            items[i].icon,
                                            size: 19,
                                            color: i == selected
                                                ? cs.primary
                                                : cs.onSurface,
                                          ),
                                          const SizedBox(width: 4),
                                          Flexible(
                                            child: Text(
                                              items[i].label,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 10,
                                                color: i == selected
                                                    ? cs.primary
                                                    : cs.onSurface,
                                              ),
                                            ),
                                          ),
                                        ],
                                      )
                                    : Column(
                                        mainAxisSize: MainAxisSize.min,
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          Icon(
                                            items[i].icon,
                                            size: 24,
                                            color: i == selected
                                                ? cs.primary
                                                : cs.onSurface,
                                          ),
                                          const SizedBox(height: 3),
                                          Text(
                                            items[i].label,
                                            maxLines: 1,
                                            style: TextStyle(
                                              fontSize: 10,
                                              fontWeight: FontWeight.w600,
                                              color: i == selected
                                                  ? cs.primary
                                                  : cs.onSurface,
                                            ),
                                          ),
                                        ],
                                      ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (search) ...[
            const SizedBox(width: 8),
            NavigationGlass(
              radius: 30,
              child: CupertinoButton(
                padding: const EdgeInsets.all(16),
                onPressed: onSearch,
                child: Icon(
                  CupertinoIcons.search,
                  semanticLabel: '搜索作品',
                  size: 24,
                  color: cs.onSurface,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class ExpressiveBadge extends StatelessWidget {
  const ExpressiveBadge({
    super.key,
    required this.icon,
    this.size = 48,
    this.color,
  });
  final IconData icon;
  final double size;
  final Color? color;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color ?? cs.secondaryContainer,
        borderRadius: BorderRadius.only(
          topLeft: Radius.circular(size * .45),
          topRight: Radius.circular(size * .45),
          bottomLeft: Radius.circular(size * .45),
          bottomRight: Radius.circular(size * .16),
        ),
      ),
      child: Icon(icon, color: cs.onSecondaryContainer, size: size * .48),
    );
  }
}
