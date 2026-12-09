import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../models/feature_plugin.dart';

import '../models/interface_theme.dart';

/// Slots are supplied by the page itself, never arbitrary routes or script APIs.
class InterfaceComposer {
  InterfaceComposer(
    this.context, {
    required this.slots,
    required this.feeds,
    this.interactive = true,
    this.invocation = const FeatureInvocation(),
  });
  final bool interactive;
  final FeatureInvocation invocation;
  final BuildContext context;
  final Map<String, Widget> slots, feeds;
  List<Widget> slivers(InterfaceNode node) {
    if (node.type == 'slot' && feeds.containsKey(node.data['name'])) {
      return [
        SliverPadding(
          padding: EdgeInsets.symmetric(
            horizontal: InterfaceTheme.of(context).spacing,
          ),
          sliver: feeds[node.data['name']]!,
        ),
      ];
    }
    if (node.type == 'column') {
      final gap = node.number('gap', 0);
      return [
        SliverPadding(
          padding: EdgeInsets.all(node.number('padding', 0)),
          sliver: SliverMainAxisGroup(
            slivers: [
              for (var i = 0; i < node.children.length; i++) ...[
                if (i > 0 && gap > 0)
                  SliverToBoxAdapter(child: SizedBox(height: gap)),
                ...slivers(node.children[i]),
              ],
            ],
          ),
        ),
      ];
    }
    return [SliverToBoxAdapter(child: box(node))];
  }

  Widget box(InterfaceNode node) {
    final cs = Theme.of(context).colorScheme;
    final tone = node.data['tone'];
    final foreground = tone == 'accent'
        ? cs.primary
        : tone == 'muted'
        ? cs.onSurfaceVariant
        : cs.onSurface;
    switch (node.type) {
      case 'action':
        return FilledButton.tonalIcon(
          onPressed: !interactive
              ? null
              : () => context.push(
                  '/features',
                  extra: FeatureInvocation(
                    action: node.data['action'] as String,
                    context: invocation.context,
                    text: invocation.text,
                  ),
                ),
          icon: const Icon(Icons.extension_outlined),
          label: Text(node.data['label'] as String),
        );
      case 'slot':
        return slots[node.data['name']] ?? const SizedBox.shrink();
      case 'gap':
        return SizedBox(
          height: node.number('size', 14),
          width: node.number('size', 14),
        );
      case 'text':
        return Text(
          node.data['text'] as String,
          style: TextStyle(
            color: foreground,
            fontSize:
                node.number('size', 18) * InterfaceTheme.of(context).textScale,
            height: 1.35,
            fontWeight: switch (node.data['weight']) {
              'bold' => FontWeight.w800,
              'medium' => FontWeight.w600,
              _ => FontWeight.w400,
            },
          ),
        );
      case 'card':
        return Container(
          padding: EdgeInsets.all(node.number('padding', 18)),
          decoration: BoxDecoration(
            color: tone == 'accent'
                ? cs.primaryContainer
                : cs.surfaceContainerLow,
            borderRadius: BorderRadius.circular(
              node.number('radius', InterfaceTheme.of(context).radius),
            ),
          ),
          child: box(node.children.single),
        );
      case 'row':
        return Padding(
          padding: EdgeInsets.all(node.number('padding', 0)),
          child: LayoutBuilder(
            builder: (_, constraints) {
              // Large text and narrow displays fall back to a readable column.
              final horizontal =
                  constraints.maxWidth >= 360 &&
                  MediaQuery.textScalerOf(context).scale(16) < 24;
              final gap = node.number('gap', 12);
              if (!horizontal)
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var i = 0; i < node.children.length; i++) ...[
                      if (i > 0) SizedBox(height: gap),
                      box(node.children[i]),
                    ],
                  ],
                );
              return Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  for (var i = 0; i < node.children.length; i++) ...[
                    if (i > 0) SizedBox(width: gap),
                    Expanded(child: box(node.children[i])),
                  ],
                ],
              );
            },
          ),
        );
      case 'column':
        return Padding(
          padding: EdgeInsets.all(node.number('padding', 0)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < node.children.length; i++) ...[
                if (i > 0) SizedBox(height: node.number('gap', 0)),
                box(node.children[i]),
              ],
            ],
          ),
        );
      default:
        return const SizedBox.shrink();
    }
  }
}
