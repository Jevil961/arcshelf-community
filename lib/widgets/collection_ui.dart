import 'package:flutter/material.dart';

import '../core/crawler/crawler_engine.dart';
import 'common.dart';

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
              aspectRatio: 3 / 4,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(16),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: .09),
                          blurRadius: 15,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(16),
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
                  if (badge != null)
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
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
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
                  fontSize: 11,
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
}

/// Calculate a real text allowance rather than clipping large accessibility text.
SliverGridDelegate collectionGridDelegate(BuildContext context, double width) {
  final columns = width < 350 ? 2 : (width > 700 ? 5 : (width > 520 ? 4 : 3));
  final cardWidth = (width - 44 - 14 * (columns - 1)) / columns;
  final scaler = MediaQuery.textScalerOf(context);
  return SliverGridDelegateWithFixedCrossAxisCount(
    crossAxisCount: columns,
    crossAxisSpacing: 14,
    mainAxisSpacing: 20,
    mainAxisExtent:
        cardWidth * 4 / 3 +
        18 +
        scaler.scale(13) * 2.8 +
        scaler.scale(11) * 1.4,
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
