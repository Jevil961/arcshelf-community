import 'package:arcshelf/core/theme.dart';
import 'package:arcshelf/models/models.dart';
import 'package:arcshelf/screens/offline_library_page.dart';
import 'package:arcshelf/stores/content_store.dart';
import 'package:arcshelf/stores/library_store.dart';
import 'package:arcshelf/widgets/plugin_empty_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:go_router/go_router.dart';
import 'package:arcshelf/services/reading_progress_cache.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Library extends ChangeNotifier implements LibraryStore {
  _Library({this.books = const [], this.entries = const []});
  final List<Work> books;
  final List<LocalReadingEntry> entries;
  @override
  List<Work> get works => books;
  @override
  List<LocalReadingEntry> get recent => entries;
  @override
  DateTime? lastReadAt(Work work) => null;
  @override
  bool get loading => false;
  @override
  String? get error => null;
  @override
  Future<void> refresh() async {}
  @override
  Future<void> delete(String source, String workId) async {}
  @override
  Future<List<ChapterRef>> chapters(String source, String workId) async =>
      books.firstWhere((w) => w.workId == workId).chapters;
}

void main() {
  testWidgets(
    'recent card rechecks durable progress before opening a stale chapter',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final work = Work.fromJson({
        'source': 'local',
        'work_id': 'book',
        'title': '进度测试',
        'chapters': [
          {'id': '18', 'title': '第18章'},
          {'id': '20', 'title': '第20章'},
        ],
      });
      final old = ReadingProgress(
        source: 'local',
        workId: 'book',
        chapterId: '18',
        pageIndex: 0,
        updatedAt: DateTime(2026, 1),
      );
      await ReadingProgressCache.write(
        ReadingProgress(
          source: 'local',
          workId: 'book',
          chapterId: '20',
          pageIndex: 2,
          updatedAt: DateTime(2026, 2),
        ),
      );
      final library = _Library(
        books: [work],
        entries: [LocalReadingEntry(work, work.chapters.first, old)],
      );
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, __) => const OfflineLibraryPage(home: true),
          ),
          GoRoute(
            path: '/read/:source/:work/:chapter',
            builder: (_, state) => Scaffold(
              body: Text('opened:${state.pathParameters['chapter']}'),
            ),
          ),
        ],
      );
      addTearDown(library.dispose);
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ChangeNotifierProvider<LibraryStore>.value(
          value: library,
          child: MaterialApp.router(
            theme: ArcShelfTheme.light,
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('继续阅读'));
      await tester.tap(find.text('继续阅读'));
      await tester.pumpAndSettle();
      expect(find.text('opened:20'), findsOneWidget);
    },
  );
  testWidgets(
    'local search works with a visible keyboard on a narrow large-text screen',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      final library = _Library(
        books: [
          const Work(source: 'local', workId: '1', title: '故事2'),
          const Work(source: 'local', workId: '2', title: '故事10'),
        ],
      );
      addTearDown(library.dispose);
      await tester.pumpWidget(
        ChangeNotifierProvider<LibraryStore>.value(
          value: library,
          child: MaterialApp(
            theme: ArcShelfTheme.dark,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(1.4)),
              child: child!,
            ),
            home: const OfflineLibraryPage(home: true),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byType(TextField));
      await tester.enterText(find.byType(TextField), '故事2');
      tester.view.viewInsets = const FakeViewPadding(bottom: 250);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('故事10'), findsNothing);
      await tester.ensureVisible(find.byTooltip('清除搜索'));
      await tester.tap(find.byTooltip('清除搜索'));
      await tester.pumpAndSettle();
      expect(find.text('没有找到这本书'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  for (final dark in [false, true]) {
    testWidgets(
      'local import and discovery controls fit 320px / 1.4 text dark=$dark',
      (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final library = _Library();
        final content = ContentStore();
        addTearDown(library.dispose);
        addTearDown(content.dispose);
        Widget wrap(Widget child) => MultiProvider(
          providers: [
            ChangeNotifierProvider<LibraryStore>.value(value: library),
            ChangeNotifierProvider<ContentStore>.value(value: content),
          ],
          child: MaterialApp(
            theme: dark ? ArcShelfTheme.dark : ArcShelfTheme.light,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(1.4)),
              child: child!,
            ),
            home: child,
          ),
        );
        await tester.pumpWidget(wrap(const OfflineLibraryPage(home: true)));
        await tester.pumpAndSettle();
        expect(find.byTooltip('导入图书'), findsOneWidget);
        expect(find.text('导入图书'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(wrap(const PluginEmptyState()));
        await tester.pumpAndSettle();
        expect(find.text('漫画'), findsOneWidget);
        expect(find.text('小说'), findsOneWidget);
        await tester.tap(find.text('小说'));
        await tester.pumpAndSettle();
        expect(content.contentType, ContentType.novel);
        expect(find.textContaining('尚无可浏览的小说来源'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
