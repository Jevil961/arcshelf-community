import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';

import '../models/app_design.dart';

import '../core/crawler/crawler_engine.dart';
import 'common.dart';
import '../models/interface_theme.dart';
import 'modern_surfaces.dart';

/// The same cover treatment is used for saved and downloaded works.
class CollectionCoverCard extends StatelessWidget {
  const CollectionCoverCard({
    super.key,
    required this.title,
    required this.cover,
    required this.source,
    required this.onTap,
    this.subtitle = '',
    this.badge,
    this.onLongPress,
    this.onMore,
    this.remove = false,
    this.actionTooltip,
  });

  final String title;
  final String cover;
  final String source;
  final String subtitle;
  final String? badge;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onMore;
  final bool remove;
  final String? actionTooltip;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final referer =
        CrawlerEngine.instance
            .sourceDef(source)
            ?.config['cdn_referer']
            ?.toString() ??
        '';
    final layout = InterfaceTheme.of(context);
    final design = AppDesign.of(context);
    if (!design.original && layout.collectionView == 'grid')
      return _modernGrid(context, design);
    if (design.google && layout.collectionView == 'list')
      return _expressiveRow(context);
    if (AppDesign.of(context).apple)
      return Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 12),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: cs.outlineVariant.withValues(alpha: .45),
                  width: .5,
                ),
              ),
            ),
            child: Row(
              children: [
                SizedBox(
                  width: 54,
                  height: 76,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(5),
                    child: cover.isEmpty
                        ? TitleCoverPlaceholder(title: title)
                        : ProtectedImage(ticketOrUrl: cover, referer: referer),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                          color: cs.onSurface,
                        ),
                      ),
                      if (subtitle.isNotEmpty) ...[
                        const SizedBox(height: 5),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (onMore != null)
                  CupertinoButton(
                    padding: const EdgeInsets.all(10),
                    onPressed: onMore,
                    child: Icon(
                      remove
                          ? CupertinoIcons.minus_circle
                          : CupertinoIcons.ellipsis,
                      semanticLabel: actionTooltip ?? '作品选项',
                      size: 22,
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    if (layout.collectionView == 'list') {
      return Material(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(layout.radius),
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          borderRadius: BorderRadius.circular(layout.radius),
          child: Padding(
            padding: EdgeInsets.all(layout.spacing),
            child: Row(
              children: [
                SizedBox(
                  width: 64,
                  child: AspectRatio(
                    aspectRatio: layout.coverRatio,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(layout.radius * .45),
                      child: cover.isEmpty
                          ? TitleCoverPlaceholder(title: title)
                          : ProtectedImage(
                              ticketOrUrl: cover,
                              referer: referer,
                              fit: BoxFit.cover,
                              placeholder: TitleCoverPlaceholder(title: title),
                            ),
                    ),
                  ),
                ),
                SizedBox(width: layout.spacing),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16 * layout.textScale,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (subtitle.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            subtitle,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ),
                      if (badge != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            badge!,
                            style: TextStyle(fontSize: 11, color: cs.primary),
                          ),
                        ),
                    ],
                  ),
                ),
                if (onMore != null)
                  IconButton(
                    tooltip: actionTooltip ?? (remove ? '移出书架' : '作品选项'),
                    onPressed: onMore,
                    icon: Icon(
                      remove ? Icons.remove_rounded : Icons.more_horiz,
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    }
    return Semantics(
      button: true,
      label: title,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        borderRadius: BorderRadius.circular(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: layout.coverRatio,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(layout.radius * .7),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: .09),
                          blurRadius: 15,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(layout.radius * .7),
                      child: cover.trim().isEmpty
                          ? TitleCoverPlaceholder(title: title)
                          : ProtectedImage(
                              ticketOrUrl: cover,
                              referer: referer,
                              placeholder: TitleCoverPlaceholder(title: title),
                              fit: BoxFit.cover,
                            ),
                    ),
                  ),
                  if (badge != null && !AppDesign.of(context).google)
                    Positioned(
                      left: 7,
                      bottom: 7,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xD9222730),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          badge!,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  if (onMore != null)
                    Positioned(
                      top: 0,
                      right: 0,
                      child: IconButton(
                        tooltip: actionTooltip ?? (remove ? '移出书架' : '作品选项'),
                        onPressed: onMore,
                        style: IconButton.styleFrom(
                          backgroundColor: const Color(0xD9222730),
                          foregroundColor: Colors.white,
                          minimumSize: const Size(38, 38),
                        ),
                        icon: Icon(
                          remove ? Icons.remove_rounded : Icons.more_horiz,
                          size: 19,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: AppDesign.of(context).google ? 16 : 13,
                fontWeight: AppDesign.of(context).google
                    ? FontWeight.w500
                    : FontWeight.w700,
                height: 1.4,
              ),
            ),
            if (subtitle.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: AppDesign.of(context).google ? 12 : 11,
                  height: 1.4,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  String get _coverReferer =>
      CrawlerEngine.instance
          .sourceDef(source)
          ?.config['cdn_referer']
          ?.toString() ??
      '';

  Widget _modernGrid(BuildContext context, AppDesign design) {
    final cs = Theme.of(context).colorScheme;
    final layout = InterfaceTheme.of(context);
    final coverImage = ClipRRect(
      borderRadius: BorderRadius.circular(design.apple ? 12 : 22),
      child: cover.isEmpty
          ? TitleCoverPlaceholder(title: title)
          : ProtectedImage(
              ticketOrUrl: cover,
              referer: _coverReferer,
              fit: BoxFit.cover,
              placeholder: TitleCoverPlaceholder(title: title),
            ),
    );
    return Semantics(
      button: true,
      label: title,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          borderRadius: BorderRadius.circular(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AspectRatio(
                aspectRatio: layout.coverRatio,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    coverImage,
                    if (onMore != null)
                      Positioned(
                        right: 5,
                        bottom: 5,
                        child: design.apple
                            ? NavigationGlass(
                                radius: 24,
                                child: CupertinoButton(
                                  padding: const EdgeInsets.all(10),
                                  onPressed: onMore,
                                  child: Icon(
                                    remove
                                        ? CupertinoIcons.minus
                                        : CupertinoIcons.ellipsis,
                                    size: 20,
                                    color: cs.onSurface,
                                    semanticLabel: actionTooltip ?? '作品选项',
                                  ),
                                ),
                              )
                            : IconButton.filledTonal(
                                tooltip: actionTooltip ?? '作品选项',
                                onPressed: onMore,
                                icon: Icon(
                                  remove ? Icons.remove : Icons.more_horiz,
                                ),
                              ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: design.apple ? 15 : 16,
                  fontWeight: design.apple ? FontWeight.w600 : FontWeight.w700,
                  height: 1.3,
                ),
              ),
              if (subtitle.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.4,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _expressiveRow(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surfaceContainerLow,
      borderRadius: BorderRadius.circular(28),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(20),
                  topRight: Radius.circular(8),
                  bottomLeft: Radius.circular(8),
                  bottomRight: Radius.circular(20),
                ),
                child: SizedBox(
                  width: 68,
                  height: 94,
                  child: cover.isEmpty
                      ? TitleCoverPlaceholder(title: title)
                      : ProtectedImage(
                          ticketOrUrl: cover,
                          referer: _coverReferer,
                          fit: BoxFit.cover,
                          placeholder: TitleCoverPlaceholder(title: title),
                        ),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: cs.onSurface,
                        height: 1.25,
                      ),
                    ),
                    if (subtitle.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                        subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (onMore != null) ...[
                const SizedBox(width: 4),
                IconButton.filledTonal(
                  tooltip: actionTooltip ?? '作品选项',
                  onPressed: onMore,
                  icon: Icon(remove ? Icons.remove : Icons.more_horiz),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Calculate a real text allowance rather than clipping large accessibility text.
SliverGridDelegate collectionGridDelegate(
  BuildContext context,
  double width, {
  bool contentWidth = false,
}) {
  final layout = Theme.of(context).extension<InterfaceTheme>();
  final columns = layout == null
      ? (width < 350 ? 2 : (width > 700 ? 5 : (width > 520 ? 4 : 3)))
      : layout.columns.clamp(2, ((width - 44) / 100).floor().clamp(2, 6));
  final cardWidth =
      (width - (contentWidth ? 0 : 44) - 14 * (columns - 1)) / columns;
  final scaler = MediaQuery.textScalerOf(context);
  return SliverGridDelegateWithFixedCrossAxisCount(
    crossAxisCount: columns,
    crossAxisSpacing: 14,
    mainAxisSpacing: 20,
    mainAxisExtent:
        cardWidth / (layout?.coverRatio ?? .75) +
        18 +
        scaler.scale(
              AppDesign.of(context).google
                  ? 16
                  : AppDesign.of(context).apple
                  ? 15
                  : 13,
            ) *
            2.8 +
        scaler.scale(AppDesign.of(context).original ? 11 : 12) * 1.4,
  );
}

class CollectionEmpty extends StatelessWidget {
  const CollectionEmpty({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
  });
  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) =>
      EmptyState(icon: icon, title: title, subtitle: subtitle);
}

Widget collectionStateScroll(Widget child) => CustomScrollView(
  physics: const AlwaysScrollableScrollPhysics(),
  slivers: [
    SliverFillRemaining(
      hasScrollBody: false,
      child: Padding(padding: const EdgeInsets.only(bottom: 24), child: child),
    ),
  ],
);

class CollectionPill extends StatelessWidget {
  const CollectionPill({super.key, required this.label, this.icon});
  final String label;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: cs.primary.withValues(alpha: .09),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 13, color: cs.primary),
            const SizedBox(width: 5),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              color: cs.primary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

/// Keep both presentations lazy for large libraries.
class AppearanceCollectionSliver extends StatelessWidget {
  const AppearanceCollectionSliver({
    super.key,
    required this.gridDelegate,
    required this.delegate,
  });
  final SliverGridDelegate gridDelegate;
  final SliverChildBuilderDelegate delegate;
  @override
  Widget build(BuildContext context) =>
      InterfaceTheme.of(context).collectionView == 'list'
      ? SliverList(
          delegate: SliverChildBuilderDelegate(
            (context, index) => Padding(
              padding: EdgeInsets.only(
                bottom: AppDesign.of(context).google
                    ? 6
                    : AppDesign.of(context).apple
                    ? 0
                    : InterfaceTheme.of(context).spacing,
              ),
              child: delegate.builder(context, index),
            ),
            childCount: delegate.childCount,
          ),
        )
      : SliverGrid(gridDelegate: gridDelegate, delegate: delegate);
}
