import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../models/app_design.dart';
import 'modern_surfaces.dart';
import 'studio_motion.dart';
import '../models/interface_theme.dart';

class DesignSwitch extends StatelessWidget {
  const DesignSwitch({super.key, required this.value, required this.onChanged});
  final bool value;
  final ValueChanged<bool>? onChanged;
  @override
  Widget build(BuildContext context) => AppDesign.of(context).apple
      ? CupertinoSwitch(value: value, onChanged: onChanged)
      : Switch(value: value, onChanged: onChanged);
}

class DesignSearchField extends StatelessWidget {
  const DesignSearchField({
    super.key,
    this.controller,
    this.focusNode,
    this.hint = '搜索',
    this.onChanged,
    this.onSubmitted,
    this.onClear,
    this.autofocus = false,
  });
  final TextEditingController? controller;
  final FocusNode? focusNode;
  final String hint;
  final ValueChanged<String>? onChanged, onSubmitted;
  final VoidCallback? onClear;
  final bool autofocus;
  @override
  Widget build(BuildContext context) {
    final design = AppDesign.of(context);
    if (design.apple)
      return NavigationGlass(
        radius: 28,
        child: CupertinoSearchTextField(
          controller: controller,
          focusNode: focusNode,
          placeholder: hint,
          backgroundColor: Colors.transparent,
          onChanged: onChanged,
          onSubmitted: onSubmitted,
          autofocus: autofocus,
          onSuffixTap: () {
            controller?.clear();
            onChanged?.call('');
            onClear?.call();
          },
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        ),
      );
    if (design.google)
      return SearchBar(
        controller: controller,
        focusNode: focusNode,
        hintText: hint,
        constraints: const BoxConstraints(minHeight: 56, maxHeight: 64),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(
              InterfaceTheme.of(context).controlRadius ?? 28,
            ),
          ),
        ),
        backgroundColor: WidgetStatePropertyAll(
          Theme.of(context).colorScheme.surfaceContainerHigh,
        ),
        textStyle: const WidgetStatePropertyAll(TextStyle(fontSize: 16)),
        autoFocus: autofocus,
        textInputAction: TextInputAction.search,
        onChanged: onChanged,
        onSubmitted: onSubmitted,
        leading: const Icon(Icons.search),
        elevation: const WidgetStatePropertyAll(0),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 16),
        ),
        trailing: [
          if (controller?.text.isNotEmpty == true)
            IconButton(
              tooltip: '清空',
              icon: const Icon(Icons.close),
              onPressed: () {
                controller?.clear();
                onChanged?.call('');
                onClear?.call();
              },
            ),
        ],
      );
    return TextField(
      controller: controller,
      focusNode: focusNode,
      autofocus: autofocus,
      onChanged: onChanged,
      onSubmitted: onSubmitted,
      textInputAction: TextInputAction.search,
      decoration: InputDecoration(
        hintText: hint,
        prefixIcon: const Icon(Icons.search_rounded),
        suffixIcon: controller?.text.isNotEmpty == true
            ? IconButton(
                tooltip: '清空',
                icon: const Icon(Icons.close),
                onPressed: () {
                  controller?.clear();
                  onChanged?.call('');
                  onClear?.call();
                },
              )
            : null,
      ),
    );
  }
}

class DesignSegments<T extends Object> extends StatelessWidget {
  const DesignSegments({
    super.key,
    required this.labels,
    required this.selected,
    required this.onChanged,
  });
  final Map<T, String> labels;
  final T selected;
  final ValueChanged<T> onChanged;
  @override
  Widget build(BuildContext context) {
    final design = AppDesign.of(context);
    if (!design.original)
      return LayoutBuilder(
        builder: (context, constraints) {
          var requiredWidth = 0.0;
          for (final label in labels.values) {
            final painter = TextPainter(
              text: TextSpan(
                text: label,
                style: TextStyle(fontSize: design.apple ? 13 : 14),
              ),
              textDirection: Directionality.of(context),
              textScaler: MediaQuery.textScalerOf(context),
            )..layout();
            requiredWidth += painter.width + (design.apple ? 24 : 42);
            painter.dispose();
          }
          final controls = _controls(context, design);
          if (!constraints.hasBoundedWidth) {
            return SizedBox(width: requiredWidth, child: controls);
          }
          if (constraints.hasBoundedWidth &&
              requiredWidth > constraints.maxWidth) {
            return SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SizedBox(width: requiredWidth, child: controls),
            );
          }
          return controls;
        },
      );
    return _controls(context, design);
  }

  Widget _controls(BuildContext context, AppDesign design) {
    if (!design.original) {
      final cs = Theme.of(context).colorScheme;
      final controls = Row(
        children: [
          for (final entry in labels.entries)
            Expanded(
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: design.apple ? 0 : 2),
                child: Semantics(
                  selected: entry.key == selected,
                  button: true,
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(28),
                      onTap: () => onChanged(entry.key),
                      child: AnimatedContainer(
                        duration: StudioMotion.reduceOf(context)
                            ? Duration.zero
                            : const Duration(milliseconds: 320),
                        curve: design.apple
                            ? Curves.easeOutCubic
                            : Curves.easeOutBack,
                        constraints: const BoxConstraints(minHeight: 44),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 11,
                        ),
                        decoration: BoxDecoration(
                          color: entry.key == selected
                              ? (design.apple
                                    ? cs.surfaceContainerLowest
                                    : cs.primaryContainer)
                              : (design.apple
                                    ? Colors.transparent
                                    : cs.surfaceContainerHigh),
                          borderRadius: BorderRadius.circular(
                            entry.key == selected
                                ? 28
                                : design.apple
                                ? 24
                                : 12,
                          ),
                        ),
                        child: Text(
                          entry.value,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: design.apple ? 13 : 14,
                            fontWeight: entry.key == selected
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: entry.key == selected && !design.apple
                                ? cs.onPrimaryContainer
                                : cs.onSurface,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      );
      return design.apple
          ? NavigationGlass(
              radius: 28,
              child: Padding(padding: const EdgeInsets.all(4), child: controls),
            )
          : controls;
    }
    return Wrap(
      spacing: 8,
      children: [
        for (final e in labels.entries)
          ChoiceChip(
            label: Text(e.value),
            selected: e.key == selected,
            onSelected: (_) => onChanged(e.key),
          ),
      ],
    );
  }
}

class DesignSwitchTile extends StatelessWidget {
  const DesignSwitchTile({
    super.key,
    required this.value,
    required this.onChanged,
    required this.title,
    this.subtitle,
    this.contentPadding,
    this.secondary,
    this.dense,
    this.shape,
    this.tileColor,
  });
  final bool value;
  final ValueChanged<bool>? onChanged;
  final Widget title;
  final Widget? subtitle, secondary;
  final EdgeInsetsGeometry? contentPadding;
  final bool? dense;
  final ShapeBorder? shape;
  final Color? tileColor;
  @override
  Widget build(BuildContext context) {
    if (!AppDesign.of(context).apple)
      return SwitchListTile(
        value: value,
        onChanged: onChanged,
        title: title,
        subtitle: subtitle,
        contentPadding: contentPadding,
        secondary: secondary,
        dense: dense,
        shape: shape,
        tileColor: tileColor,
      );
    return ListTile(
      shape: shape,
      tileColor: tileColor,
      contentPadding: contentPadding,
      leading: secondary,
      title: title,
      subtitle: subtitle,
      onTap: onChanged == null ? null : () => onChanged!(!value),
      trailing: CupertinoSwitch(value: value, onChanged: onChanged),
    );
  }
}

class DesignGroup extends StatelessWidget {
  const DesignGroup({
    super.key,
    required this.children,
    this.padding = EdgeInsets.zero,
  });
  final List<Widget> children;
  final EdgeInsetsGeometry padding;
  @override
  Widget build(BuildContext context) {
    final design = AppDesign.of(context), cs = Theme.of(context).colorScheme;
    if (design.google)
      return ClipRRect(
        borderRadius: BorderRadius.circular(28),
        child: Padding(
          padding: padding,
          child: Column(
            children: [
              for (var i = 0; i < children.length; i++) ...[
                if (i > 0) const SizedBox(height: 2),
                Material(
                  color: cs.surfaceContainerLow,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.vertical(
                      top: Radius.circular(i == 0 ? 28 : 8),
                      bottom: Radius.circular(
                        i == children.length - 1 ? 28 : 8,
                      ),
                    ),
                  ),
                  child: children[i],
                ),
              ],
            ],
          ),
        ),
      );
    return Material(
      color: cs.surfaceContainerLow,
      clipBehavior: Clip.antiAlias,
      borderRadius: BorderRadius.circular(design.apple ? 20 : 22),
      child: Padding(
        padding: padding,
        child: Column(
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0 && design.apple)
                Divider(
                  height: .5,
                  thickness: .5,
                  indent: 56,
                  color: cs.outlineVariant.withValues(alpha: .3),
                ),
              children[i],
            ],
          ],
        ),
      ),
    );
  }
}

class DesignIconButton extends StatelessWidget {
  const DesignIconButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.appleIcon,
    this.tonal = false,
  });
  final IconData icon;
  final IconData? appleIcon;
  final String label;
  final VoidCallback? onPressed;
  final bool tonal;
  @override
  Widget build(BuildContext context) {
    if (AppDesign.of(context).apple)
      return Tooltip(
        message: label,
        child: Semantics(
          button: true,
          label: label,
          child: NavigationGlass(
            radius: 25,
            child: CupertinoButton(
              padding: const EdgeInsets.all(11),
              onPressed: onPressed,
              child: Icon(appleIcon ?? icon, size: 22),
            ),
          ),
        ),
      );
    return tonal
        ? IconButton.filledTonal(
            tooltip: label,
            onPressed: onPressed,
            icon: Icon(icon),
          )
        : IconButton(tooltip: label, onPressed: onPressed, icon: Icon(icon));
  }
}

class DesignPrimaryButton extends StatelessWidget {
  const DesignPrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
  });
  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  @override
  Widget build(BuildContext context) {
    if (AppDesign.of(context).apple)
      return CupertinoButton.filled(
        borderRadius: BorderRadius.circular(28),
        onPressed: onPressed,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 19),
              const SizedBox(width: 8),
            ],
            Flexible(child: Text(label, textAlign: TextAlign.center)),
          ],
        ),
      );
    return icon == null
        ? FilledButton(onPressed: onPressed, child: Text(label))
        : FilledButton.icon(
            onPressed: onPressed,
            icon: Icon(icon),
            label: Text(label),
          );
  }
}

class DesignSliverHeader extends StatelessWidget {
  const DesignSliverHeader({
    super.key,
    required this.title,
    this.actions = const [],
    this.leading,
    this.compact = false,
  });
  final String title;
  final List<Widget> actions;
  final Widget? leading;
  final bool compact;
  @override
  Widget build(BuildContext context) {
    final design = AppDesign.of(context);
    if (design.apple)
      return CupertinoSliverNavigationBar(
        largeTitle: Text(
          title,
          style: const TextStyle(
            fontSize: 34,
            fontWeight: FontWeight.w700,
            letterSpacing: -.8,
          ),
        ),
        border: null,
        leading: leading,
        trailing: actions.isEmpty
            ? null
            : Row(mainAxisSize: MainAxisSize.min, children: actions),
        transitionBetweenRoutes: false,
        backgroundColor: Theme.of(context).colorScheme.surface
            .withValues(alpha: MediaQuery.highContrastOf(context) ? 1 : .82),
      );
    return SliverAppBar(
      pinned: true,
      expandedHeight: compact ? 100 : 120,
      toolbarHeight: 60,
      leading: leading,
      actions: actions,
      backgroundColor: Theme.of(context).colorScheme.surface,
      scrolledUnderElevation: 0,
      flexibleSpace: FlexibleSpaceBar(
        expandedTitleScale: 1.25,
        titlePadding: const EdgeInsetsDirectional.only(start: 20, bottom: 15),
        title: Text(
          title,
          style: TextStyle(
            fontSize: 25,
            fontWeight: FontWeight.w700,
            letterSpacing: -.6,
            color: Theme.of(context).colorScheme.onSurface,
          ),
        ),
      ),
    );
  }
}

class DesignPinnedHeader extends StatelessWidget {
  const DesignPinnedHeader({super.key, required this.child, this.height = 60});
  final Widget child;
  final double height;
  @override
  Widget build(BuildContext context) => SliverPersistentHeader(
    pinned: true,
    delegate: _Pinned(
      height * MediaQuery.textScalerOf(context).scale(14).clamp(14, 22) / 14,
      Material(
        color: Theme.of(context).colorScheme.surface,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: child,
        ),
      ),
    ),
  );
}

class _Pinned extends SliverPersistentHeaderDelegate {
  _Pinned(this.height, this.child);
  final double height;
  final Widget child;
  @override
  double get minExtent => height;
  @override
  double get maxExtent => height;
  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) => SizedBox.expand(child: child);
  @override
  bool shouldRebuild(covariant _Pinned oldDelegate) =>
      oldDelegate.height != height || oldDelegate.child != child;
}
