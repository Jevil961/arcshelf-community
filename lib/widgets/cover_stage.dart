import 'dart:ui';

import 'package:flutter/material.dart';

import 'common.dart';
import 'studio_motion.dart';

/// A full-bleed cover dissolving into the page, shared by home and detail.
class CoverStage extends StatelessWidget {
  const CoverStage({
    super.key,
    required this.cover,
    required this.title,
    this.subtitle = '',
    this.referer = '',
    this.action,
    this.onTap,
    this.editorial = false,
    this.kicker = '',
  });

  final String cover, title, subtitle, referer;
  final Widget? action;
  final VoidCallback? onTap;
  final bool editorial;
  final String kicker;

  @override
  Widget build(BuildContext context) {
    final paper = Theme.of(context).scaffoldBackgroundColor;
    return GestureDetector(
      onTap: onTap,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ClipRect(
            child: ImageFiltered(
              imageFilter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
              child: ProtectedImage(
                ticketOrUrl: cover,
                referer: referer,
                cacheWidth: 160,
                fit: BoxFit.cover,
              ),
            ),
          ),
          ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (rect) => const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              stops: [0, .40, .82, 1],
              colors: [
                Colors.white,
                Colors.white,
                Colors.transparent,
                Colors.transparent,
              ],
            ).createShader(rect),
            child: ProtectedImage(
              ticketOrUrl: cover,
              referer: referer,
              cacheWidth: 600,
              fit: BoxFit.cover,
              placeholder: ColoredBox(color: paper),
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: const [0, .35, .78, 1],
                colors: [
                  Colors.black.withValues(alpha: .12),
                  Colors.transparent,
                  paper.withValues(alpha: .72),
                  paper,
                ],
              ),
            ),
          ),
          Positioned(
            left: editorial ? 22 : 24,
            right: editorial ? 22 : 24,
            bottom: editorial ? 38 : 34,
            child: StudioReveal(
              replayKey: '$cover|$title',
              offset: 10,
              duration: const Duration(milliseconds: 460),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: editorial
                    ? CrossAxisAlignment.start
                    : CrossAxisAlignment.center,
                children: [
                  if (kicker.isNotEmpty) ...[
                    Row(
                      children: [
                        Container(
                          width: 18,
                          height: 2,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          kicker,
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.6,
                            color: Theme.of(context)
                                .colorScheme
                                .onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (action != null) ...[action!, const SizedBox(height: 16)],
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          textAlign: editorial
                              ? TextAlign.left
                              : TextAlign.center,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: editorial ? 30 : 28,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -.8,
                            height: 1.22,
                            color: Theme.of(context).colorScheme.onSurface,
                          ),
                        ),
                      ),
                      if (editorial && onTap != null) ...[
                        const SizedBox(width: 16),
                        Container(
                          width: 42,
                          height: 42,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: Theme.of(context).colorScheme.onSurface
                                .withValues(alpha: .08),
                            border: Border.all(
                              color: Theme.of(context).colorScheme.onSurface
                                  .withValues(alpha: .12),
                            ),
                          ),
                          child: const Icon(Icons.north_east_rounded, size: 20),
                        ),
                      ],
                    ],
                  ),
                  if (subtitle.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      subtitle,
                      textAlign: editorial ? TextAlign.left : TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.5,
                        color: Theme.of(context).colorScheme.onSurface
                            .withValues(alpha: .6),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class GlassSurface extends StatelessWidget {
  const GlassSurface({super.key, required this.child, this.radius = 30});
  final Widget child;
  final double radius;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(radius),
    child: BackdropFilter(
      filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surface.withValues(alpha: .72),
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(
            color: Theme.of(context).colorScheme.onSurface
                .withValues(alpha: .10),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: .06),
              blurRadius: 24,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: child,
      ),
    ),
  );
}
