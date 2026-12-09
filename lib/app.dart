import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import 'core/router.dart';
import 'core/theme.dart';
import 'core/session.dart';
import 'core/system_ui_controller.dart';
import 'widgets/update_banner.dart';
import 'stores/app_update_store.dart';
import 'stores/theme_extension_store.dart';
import 'stores/interface_style_store.dart';

import 'dart:async';
import 'dart:io';

import 'services/device_conditions.dart';
import 'core/performance_tier.dart';

/// 根组件：只监听 themeMode，避免其他本地偏好变化时重建整个 MaterialApp
class ArcShelfApp extends StatefulWidget {
  const ArcShelfApp({super.key});

  @override
  State<ArcShelfApp> createState() => _ArcShelfAppState();
}

class _ArcShelfAppState extends State<ArcShelfApp> with WidgetsBindingObserver {
  late final ErrorWidgetBuilder _previousErrorBuilder;
  late final ErrorWidgetBuilder _ownedErrorBuilder;

  /// Router 只创建一次；反复 buildRouter() 会丢导航栈且极卡
  late final GoRouter _router = createAppRouter();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refreshPerformance());
    // 全局错误页只装一次，不要放在 build 里
    _previousErrorBuilder = ErrorWidget.builder;
    _ownedErrorBuilder = (FlutterErrorDetails details) {
      return Material(
        color: const Color(0xFF121212),
        child: Builder(
          builder: (context) => Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.error_outline,
                    size: 56,
                    color: Colors.orange.shade300,
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    '页面渲染异常',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    kDebugMode
                        ? details.exceptionAsString()
                        : '当前页面已被隔离，请返回后重试',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white54, fontSize: 12),
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 14),
                  TextButton(
                    onPressed: () {
                      // The error widget may sit below a nested navigator.
                      // Pop the app navigator so the reader never becomes a
                      // dead-end after a render failure.
                      final navigator = Navigator.maybeOf(
                        context,
                        rootNavigator: true,
                      );
                      if (navigator?.canPop() ?? false) navigator!.pop();
                    },
                    child: const Text('返回上一页'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    };
    ErrorWidget.builder = _ownedErrorBuilder;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (identical(ErrorWidget.builder, _ownedErrorBuilder)) {
      ErrorWidget.builder = _previousErrorBuilder;
    }
    _router.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_refreshPerformance());
  }

  Future<void> _refreshPerformance() async {
    if (!Platform.isAndroid) return;
    try {
      final snapshot = await DeviceConditions.current();
      final changed = PerformanceConfig.updateAutomatic(
        lowRam: snapshot.lowRam,
        battery: snapshot.batteryPercent,
        charging: snapshot.charging,
      );
      if (changed && mounted) setState(() {});
    } catch (_) {
      /* Device introspection must not block local reading. */
    }
  }

  @override
  Widget build(BuildContext context) {
    // 只订阅主题，避免 session 其它字段变化导致全树重建
    final themeMode = context.select<AppSession, ThemeMode>((s) => s.themeMode);

    return AnimatedBuilder(
      animation: Listenable.merge([
        ThemeExtensionStore.instance,
        InterfaceStyleStore.instance,
      ]),
      builder: (context, _) {
        final appearance = ThemeExtensionStore.instance.active?.theme;
        return MaterialApp.router(
          title: 'ArcShelf 社区版',
          debugShowCheckedModeBanner: false,
          theme: ArcShelfTheme.styled(
            InterfaceStyleStore.instance.style,
            Brightness.light,
            appearance,
          ),
          darkTheme: ArcShelfTheme.styled(
            InterfaceStyleStore.instance.style,
            Brightness.dark,
            appearance,
          ),
          themeMode: themeMode,
          routerConfig: _router,
          builder: (context, child) {
            final overlayStyle = AppSystemUiController.overlayStyleFor(
              Theme.of(context).brightness,
            );
            return AnnotatedRegion<SystemUiOverlayStyle>(
              value: overlayStyle,
              child: UpdateBanner(
                onOpen: () {
                  context.read<AppUpdateStore>().dismissNotice();
                  if (_router.routeInformationProvider.value.uri.path !=
                      '/updates') {
                    _router.push('/updates');
                  }
                },
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surface,
                  ),
                  child: child ?? const SizedBox.shrink(),
                ),
              ),
            );
          },
        );
      },
    );
  }
}
