import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../services/content_cache_manager.dart';
import '../services/cover_file_resolver.dart';
import '../core/performance_tier.dart';
import '../models/interface_theme.dart';
import '../stores/interface_style_store.dart';

/// The surrounding paper follows the loaded cover, including late loads and
/// carousel changes. A tiny decode bounds palette work and image memory.
class CoverAtmosphere extends StatefulWidget {
  const CoverAtmosphere({
    super.key,
    required this.cover,
    required this.child,
    this.referer = '',
    this.imageProvider,
  });
  final String cover, referer;
  final Widget child;
  final ImageProvider? imageProvider;

  @override
  State<CoverAtmosphere> createState() => _CoverAtmosphereState();
}

class _CoverAtmosphereState extends State<CoverAtmosphere> {
  ImageStream? _stream;
  ImageStreamListener? _listener;
  Color? _color;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void didUpdateWidget(CoverAtmosphere oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.cover != widget.cover ||
        oldWidget.referer != widget.referer ||
        oldWidget.imageProvider != widget.imageProvider) {
      _resolve();
    }
  }

  Future<void> _resolve() async {
    final generation = ++_generation;
    if (_listener != null) _stream?.removeListener(_listener!);
    _stream = null;
    _listener = null;
    _color = null;
    ImageProvider? local;
    if (widget.imageProvider == null && !widget.cover.startsWith('http')) {
      try {
        final file = await resolveCoverFile(widget.cover);
        if (file != null) local = FileImage(file);
      } catch (_) {
        return;
      }
      if (local == null || !mounted || generation != _generation) return;
    }
    final provider =
        widget.imageProvider ??
        local ??
        CachedNetworkImageProvider(
          widget.cover,
          cacheManager: ContentCacheManager.instance,
          headers: {
            if (widget.referer.isNotEmpty) 'Referer': widget.referer,
            'User-Agent': 'Mozilla/5.0 (Linux; Android 12) AppleWebKit/537.36 Chrome/114.0.0.0 Mobile Safari/537.36',
          },
        );
    _stream = ResizeImage(
      provider,
      width: 32,
      height: 32,
    ).resolve(ImageConfiguration.empty);
    _listener = ImageStreamListener(
      (info, synchronousCall) async {
        try {
          final pixels = await info.image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          );
          if (!mounted || generation != _generation || pixels == null) return;
          double red = 0, green = 0, blue = 0, weights = 0;
          for (var i = 0; i + 3 < pixels.lengthInBytes; i += 4) {
            final r = pixels.getUint8(i),
                g = pixels.getUint8(i + 1),
                b = pixels.getUint8(i + 2);
            final hi = [r, g, b].reduce((a, b) => a > b ? a : b);
            final lo = [r, g, b].reduce((a, b) => a < b ? a : b);
            // Favor color over white lettering / black borders.
            final weight =
                (.1 + (hi - lo) / 255) * pixels.getUint8(i + 3) / 255;
            red += r * weight;
            green += g * weight;
            blue += b * weight;
            weights += weight;
          }
          if (weights > 0) {
            setState(
              () => _color = Color.fromARGB(
                255,
                (red / weights).round(),
                (green / weights).round(),
                (blue / weights).round(),
              ),
            );
          }
        } finally {
          info.dispose();
        }
      },
      onError: (Object error, StackTrace? stack) {
        // Failed covers keep neutral paper; never retain a previous book's tint.
      },
    );
    _stream!.addListener(_listener!);
  }

  @override
  void dispose() {
    _generation++;
    if (_listener != null) _stream?.removeListener(_listener!);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (InterfaceTheme.of(context).discoveryHero == 'compact' ||
        InterfaceStyleStore.instance.style == InterfaceStyle.soft ||
        PerformanceConfig.powerSave)
      return widget.child;
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final hsl = _color == null ? null : HSLColor.fromColor(_color!);
    final paper =
        hsl
            ?.withSaturation((hsl.saturation * .5).clamp(.08, .28))
            .withLightness(dark ? .135 : .94)
            .toColor() ??
        theme.scaffoldBackgroundColor;
    return TweenAnimationBuilder<Color?>(
      tween: ColorTween(end: paper),
      duration:
          MediaQuery.disableAnimationsOf(context) ||
              MediaQuery.accessibleNavigationOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 220),
      builder: (context, color, child) => Theme(
        data: theme.copyWith(
          scaffoldBackgroundColor: color,
          appBarTheme: theme.appBarTheme.copyWith(backgroundColor: color),
        ),
        child: child!,
      ),
      child: widget.child,
    );
  }
}
