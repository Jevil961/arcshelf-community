import 'package:arcshelf/models/models.dart';
import 'package:arcshelf/screens/immersive_home.dart';
import 'package:arcshelf/stores/content_store.dart';
import 'package:arcshelf/widgets/common.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

class _ErrorHomeStore extends ContentStore {
  String? currentError;
  void fail() {
    currentError = '来源请求超时，请重试';
    notifyListeners();
  }

  @override
  String? get error => currentError;
  @override
  bool get hasMore => false;
  @override
  List<SourceInfo> get sources => const [
    SourceInfo(
      id: 'fixture',
      name: '测试来源',
      contentType: ContentType.comic,
      status: 'ready',
      capabilities: ['discover', 'search'],
      discoverViews: [],
      filterOptions: {},
      isDefault: true,
    ),
  ];
  @override
  SourceInfo get selectedSource => sources.first;
  @override
  List<Map<String, dynamic>> get items => List.generate(
    30,
    (i) => {'source': 'fixture', 'work_id': '$i', 'title': '作品$i', 'cover': ''},
  );
  @override
  Future<void> refresh() async {}
  @override
  Future<void> loadMore() async {}
}

void main() {
  testWidgets(
    'home error details never read or overwrite the saved scroll offset',
    (tester) async {
      final store = _ErrorHomeStore();
      final bucket = PageStorageBucket();
      addTearDown(store.dispose);
      Widget app(int generation) => ChangeNotifierProvider<ContentStore>.value(
        value: store,
        child: MaterialApp(
          home: PageStorage(
            bucket: bucket,
            child: ImmersiveHome(key: ValueKey(generation)),
          ),
        ),
      );
      await tester.pumpWidget(app(0));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -520));
      await tester.pumpAndSettle();
      store.fail();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await Scrollable.ensureVisible(
        tester.element(find.text('查看原因')),
        alignment: .5,
      );
      final outer = tester.state<ScrollableState>(
        find
            .descendant(
              of: find.byType(CustomScrollView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      // ensureVisible does not account for the pinned sliver controls. Move
      // the target below them before dispatching the real tap.
      outer.position.jumpTo(
        (outer.position.pixels + tester.getCenter(find.text('查看原因')).dy - 300)
            .clamp(0, outer.position.maxScrollExtent),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('查看原因'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('来源请求超时，请重试'), findsOneWidget);
      await tester.pumpWidget(app(1));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        tester
            .state<ScrollableState>(find.byType(Scrollable).first)
            .position
            .pixels,
        isA<double>(),
      );
    },
  );

  testWidgets(
    'shared error details and its parent scroll retain separate storage',
    (tester) async {
      final bucket = PageStorageBucket();
      Widget app(bool error, int generation) => MaterialApp(
        home: Scaffold(
          body: PageStorage(
            bucket: bucket,
            child: ListView(
              key: const PageStorageKey('shared-error-scroll'),
              children: [
                const SizedBox(height: 400),
                if (error)
                  ErrorRetry(
                    key: ValueKey(generation),
                    message: '网络暂时不可用',
                    onRetry: () {},
                  ),
                const SizedBox(height: 800),
              ],
            ),
          ),
        ),
      );
      await tester.pumpWidget(app(false, 0));
      await tester.drag(find.byType(ListView), const Offset(0, -360));
      await tester.pumpAndSettle();
      await tester.pumpWidget(app(true, 0));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await Scrollable.ensureVisible(
        tester.element(find.text('查看原因')),
        alignment: .5,
      );
      await tester.tap(find.text('查看原因'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(app(true, 1));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
}
