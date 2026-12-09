import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../models/models.dart';
import '../models/feature_plugin.dart';
import '../screens/feature_plugins_page.dart';
import 'reader_route_data.dart';
import 'page_visibility.dart';
import 'session.dart';
import '../screens/main_shell.dart';
import '../screens/search_page.dart';
import '../screens/library_page.dart';
import '../screens/offline_library_page.dart';
import '../screens/bookshelf_page.dart';
import '../screens/downloads_page.dart';
import '../screens/work_detail_screen.dart';
import '../screens/reader_screen.dart';
import '../screens/settings_screen.dart';
import '../screens/storage_location_page.dart';
import '../screens/webdav_pages.dart';
import '../screens/theme_extensions_page.dart';
import '../screens/app_update_page.dart';
import '../screens/storage_management_page.dart';
import '../screens/immersive_home.dart';
import '../screens/plugin_discovery_page.dart';
import '../screens/plugin_repositories_page.dart';
import '../stores/apk_plugin_store.dart';
import '../screens/plugin_hub_page.dart';
import '../screens/community_space_page.dart';
import '../widgets/reading_backdrop.dart';

SourceInfo? sourceInfoFromRouteExtra(Object? extra) {
  if (extra is ReaderRouteData) return extra.sourceInfo;
  if (extra is SourceInfo) return extra;
  if (extra is Map) {
    try {
      final raw = extra.containsKey('source_info')
          ? extra['source_info']
          : extra;
      if (raw is! Map) return null;
      final info = SourceInfo.fromJson(Map<String, dynamic>.from(raw));
      return info.id.trim().isEmpty ? null : info;
    } catch (_) {
      return null;
    }
  }
  return null;
}

String _decodedPathParameter(GoRouterState state, String name) {
  final value = state.pathParameters[name];
  if (value == null || value.isEmpty) return '';
  return Uri.decodeComponent(value);
}

CustomTransitionPage<void> _fadeSlidePage(GoRouterState state, Widget child) {
  return CustomTransitionPage<void>(
    key: state.pageKey,
    child: child,
    transitionDuration: const Duration(milliseconds: 280),
    reverseTransitionDuration: const Duration(milliseconds: 220),
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      if (MediaQuery.disableAnimationsOf(context) ||
          MediaQuery.accessibleNavigationOf(context)) {
        return child;
      }
      final curved = animation.drive(CurveTween(curve: Curves.easeOutCubic));
      return FadeTransition(
        opacity: curved,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0.04, 0.02),
            end: Offset.zero,
          ).animate(curved),
          child: child,
        ),
      );
    },
  );
}

void attachSessionToRouter(AppSession session) {}
String? appRouteRedirect({required bool loggedIn, required String location}) =>
    null;
GoRouter createAppRouter() => GoRouter(
  initialLocation: '/',
  observers: [appPageObserver],
  routes: [
    GoRoute(
      path: '/features',
      builder: (c, s) => FeaturePluginsPage(
        invocation: s.extra is FeatureInvocation
            ? s.extra as FeatureInvocation
            : const FeatureInvocation(),
      ),
    ),
    GoRoute(
      path: '/search',
      builder: (c, s) => ReadingBackdrop(
        search: true,
        child: SearchPage(
          initialQuery: s.uri.queryParameters['q'],
          initialSource: s.uri.queryParameters['source'],
        ),
      ),
    ),
    GoRoute(path: '/offline', builder: (c, s) => const OfflineLibraryPage()),
    GoRoute(path: '/downloads', builder: (c, s) => const DownloadsPage()),
    GoRoute(path: '/storage', builder: (c, s) => const StorageManagementPage()),
    GoRoute(path: '/settings', builder: (c, s) => const SettingsScreen()),
    GoRoute(
      path: '/settings/:section',
      builder: (c, s) => SettingsScreen(section: s.pathParameters['section']),
    ),
    GoRoute(
      path: '/storage/location',
      builder: (c, s) => const StorageLocationPage(),
    ),
    GoRoute(path: '/webdav', builder: (c, s) => const WebDavPage()),
    GoRoute(path: '/sync', builder: (c, s) => const WebDavSyncPage()),
    GoRoute(
      path: '/plugins/themes',
      builder: (c, s) => const ThemeExtensionsPage(),
    ),
    GoRoute(path: '/updates', builder: (c, s) => const AppUpdatePage()),
    GoRoute(path: '/help', builder: (c, s) => const CommunityHelpPage()),
    GoRoute(
      path: '/plugins/apk',
      builder: (c, s) => PluginDiscoveryPage(
        initialTab: s.uri.queryParameters['tab'] == 'installed' ? 1 : 0,
      ),
    ),
    GoRoute(
      path: '/plugins/repositories',
      builder: (c, s) =>
          PluginRepositoriesPage(store: ApkPluginStore.instance.repositories),
    ),
    GoRoute(path: '/plugins/builtin', redirect: (c, s) => '/plugins'),
    GoRoute(path: '/explore', builder: (c, s) => const LibraryPage()),
    GoRoute(
      path: '/browse',
      redirect: (c, s) => Uri(
        path: '/explore',
        queryParameters: s.uri.queryParameters,
      ).toString(),
    ),
    StatefulShellRoute.indexedStack(
      builder: (c, s, shell) => MainShell(navigationShell: shell),
      branches: [
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/',
              builder: (c, s) => const OfflineLibraryPage(home: true),
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/bookshelf',
              builder: (c, s) => const BookshelfPage(),
            ),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(path: '/library', builder: (c, s) => const ImmersiveHome()),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(path: '/plugins', builder: (c, s) => const PluginHubPage()),
          ],
        ),
        StatefulShellBranch(
          routes: [
            GoRoute(
              path: '/account',
              builder: (c, s) => const SettingsScreen(home: true),
            ),
          ],
        ),
      ],
    ),
    GoRoute(
      path: '/work/:source/:workId',
      pageBuilder: (c, s) => _fadeSlidePage(
        s,
        WorkDetailScreen(
          source: s.pathParameters['source'] ?? '',
          workId: _decodedPathParameter(s, 'workId'),
          sourceInfo: sourceInfoFromRouteExtra(s.extra),
          searchGroup: s.extra is Map
              ? SearchResultGroup.fromJson((s.extra as Map)['search_group'])
              : null,
          searchRevision:
              s.extra is Map && (s.extra as Map)['search_revision'] is int
              ? (s.extra as Map)['search_revision'] as int
              : null,
        ),
      ),
    ),
    GoRoute(
      path: '/read/:source/:workId/:chapterId',
      pageBuilder: (c, s) => _fadeSlidePage(
        s,
        ReaderScreen(
          source: s.pathParameters['source'] ?? '',
          workId: _decodedPathParameter(s, 'workId'),
          chapterId: _decodedPathParameter(s, 'chapterId'),
          sourceInfo: sourceInfoFromRouteExtra(s.extra),
          work: s.extra is ReaderRouteData
              ? (s.extra as ReaderRouteData).matchingWork(
                  s.pathParameters['source'] ?? '',
                  _decodedPathParameter(s, 'workId'),
                  _decodedPathParameter(s, 'chapterId'),
                )
              : null,
        ),
      ),
    ),
  ],
);
GoRouter buildRouter() => createAppRouter();
