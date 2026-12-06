import 'package:arcshelf/core/theme.dart';
import 'package:arcshelf/models/models.dart';
import 'package:arcshelf/screens/immersive_home.dart';
import 'package:arcshelf/stores/content_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

class _SearchSource extends ContentStore {
  @override
  List<SourceInfo> get sources => const [
    SourceInfo(
      id: 'json_fixture',
      name: '搜索来源',
      contentType: ContentType.novel,
      status: 'ready',
      capabilities: ['search', 'work', 'chapter'],
      discoverViews: [],
      filterOptions: {},
      isDefault: false,
      adapterType: 'json_rule',
      internalId: 'json_fixture',
    ),
  ];
  @override
  ContentType get contentType => ContentType.novel;
  @override
  Future<void> refresh() async {}
}

void main() {
  testWidgets(
    'a search-only plugin shows a working search entry instead of a source failure',
    (tester) async {
      final store = _SearchSource();
      addTearDown(store.dispose);
      final router = GoRouter(
        routes: [
          GoRoute(path: '/', builder: (_, __) => const ImmersiveHome()),
          GoRoute(
            path: '/search',
            builder: (_, __) => const Scaffold(body: Text('多源搜索可用')),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ChangeNotifierProvider<ContentStore>.value(
          value: store,
          child: MaterialApp.router(
            theme: ArcShelfTheme.light,
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('从搜索 开始下一本'), findsOneWidget);
      expect(find.text('暂时无法载入此来源'), findsNothing);
      await tester.tap(find.text('搜索作品'));
      await tester.pumpAndSettle();
      expect(find.text('多源搜索可用'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
