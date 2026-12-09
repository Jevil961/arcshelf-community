import 'package:flutter/material.dart';

import '../core/performance_tier.dart';

/// Bounded motion shared by the studio UI. Respect both Android's animation
/// preference and accessibility services that ask for simpler navigation.
abstract final class StudioMotion {
  static bool reduceOf(BuildContext context) {
    final media = MediaQuery.maybeOf(context);
    return PerformanceConfig.powerSave ||
        media?.disableAnimations == true ||
        media?.accessibleNavigation == true;
  }
}

/// Reveals content once, without replacing its subtree or disturbing scroll
/// state. Ordinary rebuilds never replay the animation; [replayKey] may be
/// changed explicitly when a cover or a different section arrives.
class StudioReveal extends StatefulWidget {
  const StudioReveal({
    super.key,
    required this.child,
    this.delay = Duration.zero,
    this.duration = const Duration(milliseconds: 420),
    this.offset = 14,
    this.replayKey,
  }) : assert(offset >= 0);

  final Widget child;
  final Duration delay;
  final Duration duration;
  final double offset;
  final Object? replayKey;

  @override
  State<StudioReveal> createState() => _StudioRevealState();
}

class _StudioRevealState extends State<StudioReveal>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(vsync: this);
  bool _started = false;
  bool _reduce = false;
  bool _visible = true;

  void _reveal() {
    _controller.duration = widget.delay + widget.duration;
    if (_reduce || !_visible || widget.duration == Duration.zero) {
      _controller.stop();
      _controller.value = 1;
    } else {
      _controller.forward(from: 0);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduce = StudioMotion.reduceOf(context);
    _visible = TickerMode.valuesOf(context).enabled;
    if (!_started) {
      _started = true;
      _reveal();
    } else if (_reduce || !_visible) {
      // A hidden tab has no pending ticker or delayed callback to wake it.
      _controller.stop();
      _controller.value = 1;
    }
  }

  @override
  void didUpdateWidget(covariant StudioReveal oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.replayKey != widget.replayKey) _reveal();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _controller,
    child: widget.child,
    builder: (context, child) {
      final total = (widget.delay + widget.duration).inMicroseconds;
      final delayFraction = total == 0
          ? 0.0
          : widget.delay.inMicroseconds / total;
      final raw = delayFraction >= 1
          ? 1.0
          : ((_controller.value - delayFraction) / (1 - delayFraction))
                .clamp(0.0, 1.0)
                .toDouble();
      final progress = Curves.easeOutCubic.transform(raw);
      return Transform.translate(
        offset: Offset(0, widget.offset * (1 - progress)),
        child: Opacity(opacity: progress, child: child),
      );
    },
  );
}

/// A short tactile response for cards. Only a pointer gesture starts an
/// animation; idle list items never tick. GestureDetector retains tap and
/// long-press semantics, including cancellation while a list starts scrolling.
class StudioPressable extends StatefulWidget {
  const StudioPressable({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.borderRadius = const BorderRadius.all(Radius.circular(16)),
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final BorderRadius borderRadius;

  @override
  State<StudioPressable> createState() => _StudioPressableState();
}

class _StudioPressableState extends State<StudioPressable> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed != value) setState(() => _pressed = value);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (StudioMotion.reduceOf(context) ||
        !TickerMode.valuesOf(context).enabled) {
      _pressed = false;
    }
  }

  @override
  void didUpdateWidget(covariant StudioPressable oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.onTap == null && widget.onLongPress == null) _pressed = false;
  }

  @override
  Widget build(BuildContext context) {
    final reduce =
        StudioMotion.reduceOf(context) || !TickerMode.valuesOf(context).enabled;
    final enabled = widget.onTap != null || widget.onLongPress != null;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      onTapDown: enabled ? (_) => _setPressed(true) : null,
      onTapUp: enabled ? (_) => _setPressed(false) : null,
      onTapCancel: enabled ? () => _setPressed(false) : null,
      onLongPress: widget.onLongPress,
      onLongPressStart: widget.onLongPress == null
          ? null
          : (_) => _setPressed(true),
      onLongPressEnd: widget.onLongPress == null
          ? null
          : (_) => _setPressed(false),
      onLongPressCancel: widget.onLongPress == null
          ? null
          : () => _setPressed(false),
      child: AnimatedScale(
        scale: !reduce && _pressed ? .975 : 1,
        duration: reduce
            ? Duration.zero
            : Duration(milliseconds: _pressed ? 110 : 230),
        curve: _pressed ? Curves.easeOutCubic : Curves.easeOutBack,
        child: DecoratedBox(
          decoration: BoxDecoration(borderRadius: widget.borderRadius),
          child: widget.child,
        ),
      ),
    );
  }
}
