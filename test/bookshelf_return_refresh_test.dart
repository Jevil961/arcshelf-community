import 'package:arcshelf/models/models.dart';
import 'package:arcshelf/screens/bookshelf_page.dart';
import 'package:arcshelf/services/reading_progress_cache.dart';
import 'package:arcshelf/stores/bookshelf_store.dart';
import 'package:arcshelf/widgets/collection_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _sf = Bookmark(
  source: 'sfacg',
  workId: 'YSJ',
  title: '妖神记',
  lastChapter: '第1话',
);
const _manwa = Bookmark(
  source: 'manwa',
  workId: '123',
  title: '我的徒弟都是大反派',
  lastChapter: '序章',
);
const _updated = Bookmark(
  source: 'manwa',
  workId: '123',
  title: '我的徒弟都是大反派',
  lastChapter: '第二十章',
);

class _Shelf extends BookshelfStore {
  _Shelf({bool manwaFirst = false})
    : _rows = manwaFirst ? [_manwa, _sf] : [_sf, _manwa];
  List<Bookmark> _rows;
  bool savedNewProgress = false;
  int refreshes = 0;
  @override
  List<Bookmark> get recent => _rows;
  @override
  List<Bookmark> get bookmarks => const [];
  @override
  bool get loading => false;
  @override
  Future<void> refresh() async {
    refreshes++;
    if (savedNewProgress) {
      _rows = [_updated, _sf];
      notifyListeners();
    }
  }
}

Future<GoRouter> _showShelf(WidgetTester tester, _Shelf shelf) async {
  final router = GoRouter(
    routes: [
      GoRoute(path: '/', builder: (_, __) => const BookshelfPage()),
      for (final path in [
        '/work/:source/:workId',
        '/read/:source/:workId/:chapterId',
      ])
        GoRoute(
          path: path,
          builder: (context, state) => Scaffold(
            body: Column(
              children: [
                Text('opened ${state.uri.path}'),
                TextButton(
                  onPressed: () async {
                    await ReadingProgressCache.write(
                      ReadingProgress(
                        source: 'manwa',
                        workId: '123',
                        chapterId: 'chapter-20',
                        pageIndex: 2,
                        updatedAt: DateTime.now(),
                      ),
                    );
                    shelf.savedNewProgress = true;
                    if (context.mounted) context.pop();
                  },
                  child: const Text('保存阅读位置并返回'),
                ),
              ],
            ),
          ),
        ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ChangeNotifierProvider<BookshelfStore>.value(
      value: shelf,
      child: MaterialApp.router(routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
  expect(shelf.refreshes, 1);
  return router;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
    'returning from a Manwa footprint replaces the old SF continue card without manual refresh',
    (tester) async {
      final shelf = _Shelf();
      addTearDown(shelf.dispose);
      final router = await _showShelf(tester, shelf);
      expect(shelf.recent.first.source, 'sfacg');
      await tester.ensureVisible(find.byType(CollectionCoverCard).first);
      await tester.tap(find.byType(CollectionCoverCard).first);
      await tester.pumpAndSettle();
      expect(router.state.uri.path, '/work/manwa/123');
      expect(shelf.refreshes, 1);
      await tester.tap(find.text('保存阅读位置并返回'));
      await tester.pumpAndSettle();
      expect(shelf.refreshes, 2);
      expect(shelf.recent.first.source, 'manwa');
      expect(find.text('第二十章'), findsOneWidget);
      final saved = await ReadingProgressCache.read('manwa', '123');
      expect(saved!.chapterId, 'chapter-20');
      expect(saved.pageIndex, 2);
      await tester.ensureVisible(find.text('接着读'));
      await tester.tap(find.text('接着读'));
      await tester.pumpAndSettle();
      expect(router.state.uri.path, '/read/manwa/123/chapter-20');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'returning from Continue Reading refreshes its chapter without a refresh gesture',
    (tester) async {
      final shelf = _Shelf(manwaFirst: true);
      addTearDown(shelf.dispose);
      await ReadingProgressCache.write(
        const ReadingProgress(
          source: 'manwa',
          workId: '123',
          chapterId: 'chapter-1',
          pageIndex: 0,
        ),
      );
      final router = await _showShelf(tester, shelf);
      await tester.tap(find.text('接着读'));
      await tester.pumpAndSettle();
      expect(router.state.uri.path, '/read/manwa/123/chapter-1');
      await tester.tap(find.text('保存阅读位置并返回'));
      await tester.pumpAndSettle();
      expect(shelf.refreshes, 2);
      expect(find.text('第二十章'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
