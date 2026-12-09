import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';

import '../models/theme_extension.dart';
import '../models/interface_theme.dart';
import '../models/app_design.dart';
import '../stores/interface_style_store.dart';

/// ArcShelf 原生美学主题
///
/// 设计语言：Material 3 + 中性纸色与清透蓝色，强调圆角卡片、柔和阴影、
/// 克制的对比与留白。大封面、轻量卡片与悬浮玻璃导航共享同一套色板。
class ArcShelfTheme {
  static ThemeData styled(
    InterfaceStyle style,
    Brightness brightness, [
    AppearanceTheme? extension,
  ]) {
    style = switch (extension?.template) {
      'iphone' => InterfaceStyle.minimal,
      'google' => InterfaceStyle.soft,
      _ => style,
    };
    final layout = extension?.interface ?? style.layout;
    final design = AppDesign(style.design);
    final base = extension != null
        ? fromExtension(extension, brightness)
        : brightness == Brightness.dark
        ? dark
        : light;
    if (style == InterfaceStyle.immersive) {
      return base.copyWith(extensions: [layout, design]);
    }
    final darkMode = brightness == Brightness.dark;
    final scheme = extension != null
        ? base.colorScheme
        : ColorScheme.fromSeed(
            seedColor: style == InterfaceStyle.soft
                ? const Color(0xFF5157B8)
                : const Color(0xFF007AFF),
            brightness: brightness,
            surface: style == InterfaceStyle.soft
                ? (darkMode ? const Color(0xFF111119) : const Color(0xFFF8F7FF))
                : (darkMode ? Colors.black : const Color(0xFFF7F7F9)),
            primary: style == InterfaceStyle.minimal
                ? (darkMode ? const Color(0xFF0A84FF) : const Color(0xFF007AFF))
                : null,
            surfaceContainerLow: style == InterfaceStyle.minimal
                ? (darkMode ? const Color(0xFF1C1C1E) : Colors.white)
                : null,
          );
    final apple = style == InterfaceStyle.minimal;
    final result = _base(scheme, brightness, interface: layout);
    final radius = layout.controlRadius ?? (apple ? 10.0 : 24.0);
    return result.copyWith(
      extensions: [layout, design],
      platform: apple ? TargetPlatform.iOS : TargetPlatform.android,
      scaffoldBackgroundColor: scheme.surface,
      splashFactory: apple ? NoSplash.splashFactory : InkSparkle.splashFactory,
      visualDensity: VisualDensity.standard,
      textTheme: result.textTheme.copyWith(
        headlineLarge: TextStyle(
          color: scheme.onSurface,
          fontSize: apple ? 34 : 36,
          fontWeight: apple ? FontWeight.w700 : FontWeight.w800,
          letterSpacing: apple ? -.7 : 0,
        ),
        headlineMedium: TextStyle(
          color: scheme.onSurface,
          fontSize: 28,
          fontWeight: apple ? FontWeight.w700 : FontWeight.w800,
          letterSpacing: 0,
        ),
        titleLarge: TextStyle(
          color: scheme.onSurface,
          fontSize: apple ? 20 : 22,
          fontWeight: apple ? FontWeight.w600 : FontWeight.w700,
        ),
      ),
      cupertinoOverrideTheme: CupertinoThemeData(
        brightness: brightness,
        primaryColor: scheme.primary,
        scaffoldBackgroundColor: scheme.surface,
        barBackgroundColor: scheme.surface.withValues(alpha: .94),
      ),
      pageTransitionsTheme: apple
          ? const PageTransitionsTheme(
              builders: {
                TargetPlatform.android: CupertinoPageTransitionsBuilder(),
                TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
              },
            )
          : result.pageTransitionsTheme,
      appBarTheme: result.appBarTheme.copyWith(
        centerTitle: apple,
        backgroundColor: scheme.surface,
        foregroundColor: scheme.onSurface,
        titleTextStyle: TextStyle(
          fontSize: apple ? 17 : 22,
          fontWeight: apple ? FontWeight.w600 : FontWeight.w700,
          color: scheme.onSurface,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(44, 48),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(
              layout.controlRadius ?? (apple ? 28 : 24),
            ),
          ),
          textStyle: TextStyle(
            fontSize: apple ? 17 : 16,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          foregroundColor: apple ? scheme.primary : scheme.onSurface,
          backgroundColor: apple ? Colors.transparent : null,
          minimumSize: const Size(44, 44),
        ),
      ),
      inputDecorationTheme: result.inputDecorationTheme.copyWith(
        fillColor: apple
            ? scheme.onSurface.withValues(alpha: .06)
            : scheme.surfaceContainerHigh,
        border: OutlineInputBorder(
          borderSide: BorderSide.none,
          borderRadius: BorderRadius.circular(
            layout.controlRadius ?? (apple ? 28 : 24),
          ),
        ),
        enabledBorder: OutlineInputBorder(
          borderSide: BorderSide.none,
          borderRadius: BorderRadius.circular(
            layout.controlRadius ?? (apple ? 28 : 24),
          ),
        ),
        focusedBorder: OutlineInputBorder(
          borderSide: BorderSide(color: scheme.primary),
          borderRadius: BorderRadius.circular(
            layout.controlRadius ?? (apple ? 28 : 24),
          ),
        ),
      ),
      listTileTheme: result.listTileTheme.copyWith(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(apple ? 0 : 16),
        ),
        titleTextStyle: TextStyle(
          fontSize: apple ? 17 : 16,
          color: scheme.onSurface,
        ),
        subtitleTextStyle: TextStyle(
          fontSize: apple ? 13 : 14,
          color: scheme.onSurfaceVariant,
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: scheme.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(apple ? 14 : 28),
        ),
      ),
      bottomSheetTheme: result.bottomSheetTheme.copyWith(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(radius)),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: 76,
        indicatorColor: scheme.primaryContainer,
        backgroundColor: scheme.surfaceContainerLow,
        labelTextStyle: WidgetStatePropertyAll(
          TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            color: scheme.onSurface,
          ),
        ),
      ),
    );
  }

  static ThemeData fromExtension(
    AppearanceTheme extension,
    Brightness brightness,
  ) {
    final colors = brightness == Brightness.dark
        ? extension.dark
        : extension.light;
    final scheme = ColorScheme.fromSeed(
      seedColor: colors.seed,
      brightness: brightness,
      surface: colors.background,
      onSurface: colors.text,
      surfaceContainerLowest: colors.background,
      surfaceContainerLow: colors.surface,
      surfaceContainer: colors.surface,
      surfaceContainerHigh: Color.lerp(colors.surface, colors.text, .05),
      surfaceContainerHighest: Color.lerp(colors.surface, colors.text, .09),
      onSurfaceVariant: colors.text,
      outlineVariant: Color.lerp(colors.surface, colors.text, .2),
    );
    return _base(scheme, brightness, interface: extension.interface);
  }

  static const Color _seed = Color(0xFF85ACE5);
  static const Color _inkLight = Color(0xFF242B36);
  static const Color _paperLight = Color(0xFFF7F6F2);
  static const Color _inkDark = Color(0xFFF1F1F5);
  static const Color _paperDark = Color(0xFF11151D);

  static ThemeData get light {
    final scheme = ColorScheme.fromSeed(
      seedColor: _seed,
      brightness: Brightness.light,
      primary: const Color(0xFF426DA5),
      secondary: const Color(0xFF797987),
      surface: _paperLight,
      onSurface: _inkLight,
      surfaceContainerLow: const Color(0xFFFFFEFB),
      surfaceContainer: const Color(0xFFEEEDE9),
      surfaceContainerHigh: const Color(0xFFE7E8E6),
      onSurfaceVariant: const Color(0xFF727782),
      outlineVariant: const Color(0xFFCFD2D7),
    );
    return _base(scheme, Brightness.light);
  }

  static ThemeData get dark {
    final scheme = ColorScheme.fromSeed(
      seedColor: _seed,
      brightness: Brightness.dark,
      primary: const Color(0xFFB3CEFA),
      secondary: const Color(0xFFBCBACD),
      surface: _paperDark,
      onSurface: _inkDark,
      surfaceContainerLow: const Color(0xFF1B202A),
      surfaceContainer: const Color(0xFF232A36),
      surfaceContainerHigh: const Color(0xFF2B3341),
      onSurfaceVariant: const Color(0xFF9DA7B9),
      outlineVariant: const Color(0xFF454F60),
    );
    return _base(scheme, Brightness.dark);
  }

  static ThemeData _base(
    ColorScheme scheme,
    Brightness brightness, {
    InterfaceTheme? interface,
  }) {
    final isLight = brightness == Brightness.light;
    final cardColor = scheme.surfaceContainerLow;
    final barColor = scheme.surface;

    return ThemeData(
      useMaterial3: true,
      extensions: [if (interface != null) interface],
      colorScheme: scheme,
      scaffoldBackgroundColor: barColor,
      canvasColor: barColor,
      // Material 3 水波纹 + 页面过渡
      splashFactory: InkSparkle.splashFactory,
      visualDensity: VisualDensity.standard,
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: ZoomPageTransitionsBuilder(),
          TargetPlatform.iOS: ZoomPageTransitionsBuilder(),
          TargetPlatform.windows: ZoomPageTransitionsBuilder(),
          TargetPlatform.macOS: ZoomPageTransitionsBuilder(),
          TargetPlatform.linux: ZoomPageTransitionsBuilder(),
        },
      ),

      // 字体：系统原生字体优先，保证原生质感
      fontFamily: null,
      textTheme: const TextTheme(
        headlineLarge: TextStyle(
          fontSize: 32,
          fontWeight: FontWeight.w800,
          letterSpacing: -1.1,
        ),
        headlineMedium: TextStyle(
          fontSize: 27,
          fontWeight: FontWeight.w700,
          letterSpacing: -.8,
        ),
        titleLarge: TextStyle(
          fontSize: 21,
          fontWeight: FontWeight.w700,
          letterSpacing: -.4,
        ),
        titleMedium: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w600,
          height: 1.4,
        ),
        bodyLarge: TextStyle(fontSize: 16, height: 1.55),
        bodyMedium: TextStyle(fontSize: 15, height: 1.5),
        bodySmall: TextStyle(fontSize: 13, height: 1.45),
        labelLarge: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        labelMedium: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
      ),

      appBarTheme: AppBarTheme(
        centerTitle: false,
        elevation: 0,
        scrolledUnderElevation: 0,
        backgroundColor: barColor,
        surfaceTintColor: Colors.transparent,
        foregroundColor: scheme.onSurface,
        titleTextStyle: TextStyle(
          color: scheme.onSurface,
          fontSize: 20,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.4,
        ),
      ),

      cardTheme: CardThemeData(
        color: cardColor,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(interface?.radius ?? 24),
        ),
        surfaceTintColor: Colors.transparent,
      ),

      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: scheme.primary,
          foregroundColor: scheme.onPrimary,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(interface?.radius ?? 22),
          ),
          textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(interface?.radius ?? 18),
          ),
          textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          foregroundColor: scheme.onSurface,
          minimumSize: const Size(44, 44),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
        ),
      ),
      tabBarTheme: TabBarThemeData(
        dividerColor: Colors.transparent,
        indicatorSize: TabBarIndicatorSize.label,
        labelColor: scheme.primary,
        unselectedLabelColor: scheme.onSurfaceVariant,
        labelStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
        unselectedLabelStyle: const TextStyle(
          fontWeight: FontWeight.w500,
          fontSize: 14,
        ),
        indicator: UnderlineTabIndicator(
          borderRadius: BorderRadius.circular(4),
          borderSide: BorderSide(color: scheme.primary, width: 3),
        ),
      ),

      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: scheme.primary,
          side: BorderSide(color: scheme.outline, width: 1.2),
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 13),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(interface?.radius ?? 22),
          ),
        ),
      ),

      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: scheme.primary,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),

      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surfaceContainerLow,
        hintStyle: TextStyle(color: scheme.onSurface.withValues(alpha: 0.45)),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 14,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(interface?.radius ?? 22),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(interface?.radius ?? 22),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(interface?.radius ?? 22),
          borderSide: BorderSide(color: scheme.primary, width: 1.6),
        ),
      ),

      chipTheme: ChipThemeData(
        backgroundColor: scheme.surfaceContainerHigh,
        selectedColor: scheme.primaryContainer,
        labelStyle: TextStyle(
          color: scheme.onSurface.withValues(alpha: 0.85),
          fontSize: 13,
        ),
        side: BorderSide.none,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      ),

      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: barColor,
        elevation: 0,
        height: 68,
        indicatorColor: scheme.primaryContainer,
        surfaceTintColor: Colors.transparent,
        labelTextStyle: WidgetStateProperty.all(
          const TextStyle(fontSize: 11, fontWeight: FontWeight.w500),
        ),
      ),

      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: cardColor,
        surfaceTintColor: Colors.transparent,
        modalBackgroundColor: cardColor,
        modalBarrierColor: Colors.black.withValues(alpha: .55),
        dragHandleColor: scheme.onSurfaceVariant.withValues(alpha: .3),
        dragHandleSize: const Size(34, 4),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
        ),
      ),

      dividerTheme: DividerThemeData(
        color: scheme.onSurface.withValues(alpha: 0.08),
        thickness: 1,
        space: 1,
      ),

      listTileTheme: ListTileThemeData(
        contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 3),
        iconColor: scheme.onSurfaceVariant,
        subtitleTextStyle: TextStyle(
          color: scheme.onSurfaceVariant,
          fontSize: 12,
          height: 1.5,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),

      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: scheme.primary,
        circularTrackColor: scheme.primary.withValues(alpha: 0.15),
        linearTrackColor: scheme.primary.withValues(alpha: 0.15),
      ),

      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: isLight ? _inkLight : _inkDark,
        contentTextStyle: TextStyle(color: isLight ? _paperLight : _paperDark),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }

  /// 阅读器专用的高对比纯文本样式（不跟随主题色）
  static TextStyle readerBody({
    double size = 17,
    double height = 1.85,
    Color? color,
  }) {
    return TextStyle(
      fontSize: size,
      height: height,
      letterSpacing: 0.2,
      color: color,
    );
  }
}
