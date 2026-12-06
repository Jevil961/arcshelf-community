import 'package:arcshelf/core/session.dart';
import 'package:arcshelf/core/theme.dart';
import 'package:arcshelf/models/models.dart';
import 'package:arcshelf/screens/bookshelf_page.dart';
import 'package:arcshelf/screens/downloads_page.dart';
import 'package:arcshelf/screens/offline_library_page.dart';
import 'package:arcshelf/services/reading_progress_cache.dart';
import 'package:arcshelf/stores/bookshelf_store.dart';
import 'package:arcshelf/stores/download_store.dart';
import 'package:arcshelf/stores/library_store.dart';
import 'package:arcshelf/widgets/studio_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _ShelfFixture extends BookshelfStore {
  final saved = List.generate(
    5,
    (index) => Bookmark(
      source: 'layout-fixture',
      workId: '$index',
      title: '很长的作品名称与续篇第 $index 卷',
      author: '作者',
      lastChapter: '第二十章 远行之后再相逢',
    ),
  );

  int removals = 0;

  @override
  List<Bookmark> get bookmarks => saved;
  @override
  List<Bookmark> get recent => saved;
  @override
  bool get loading => false;
  @override
  Future<void> refresh() async {}
  @override
  Future<bool> remove(String source, String workId) async {
    removals++;
    saved.removeWhere((bookmark) => bookmark.workId == workId);
    notifyListeners();
    return true;
  }
}

class _DownloadFixture extends DownloadStore {
  _DownloadFixture() : super(AppSession());

  static const _chapters = [
    ChapterRef(id: '1', title: '第一章', index: 0),
    ChapterRef(id: '2', title: '第二章', index: 1),
    ChapterRef(id: '3', title: '第三章', index: 2),
  ];
  static const _work = Work(
    source: 'layout-fixture',
    workId: 'download-work',
    title: '这是用来验证窄屏布局的很长的漫画作品名称',
    chapters: _chapters,
  );

  int pauses = 0;
  int cancellations = 0;
  int removals = 0;

  @override
  List<LocalDownloadTask> get activeTasks => const [
    LocalDownloadTask(
      id: 'running',
      work: _work,
      chapters: _chapters,
      status: 'running',
      progress: 56,
      completedChapters: 1,
      currentChapterTitle: '第二章 一段非常长的章节标题也应完整保留下载操作',
      currentChapterIndex: 12,
      currentChapterTotal: 40,
      receivedBytes: 12345678,
      speedBps: 1456789,
    ),
  ];

  @override
  List<LocalDownloadTask> get history => const [
    LocalDownloadTask(
      id: 'completed',
      work: _work,
      chapters: _chapters,
      status: 'completed',
      progress: 100,
      completedChapters: 3,
      receivedBytes: 32345678,
    ),
  ];

  @override
  Future<void> pause(String taskId) async {
    pauses++;
  }

  @override
  void cancel(String taskId) {
    cancellations++;
  }

  @override
  void removeTask(String taskId) {
    removals++;
  }
}

class _LibraryFixture extends ChangeNotifier implements LibraryStore {
  @override
  List<LocalReadingEntry> get recent => const [];
  @override
  DateTime? lastReadAt(Work work) => null;
  final saved = <Work>[
    const Work(source: 'layout-fixture', workId: 'comic', title: '已下载的漫画'),
    const Work(
      source: 'layout-fixture',
      workId: 'novel',
      title: '已下载的小说',
      contentType: ContentType.novel,
    ),
  ];
  int refreshes = 0;
  int deletions = 0;

  @override
  List<Work> get works => saved;
  @override
  bool get loading => false;
  @override
  String? get error => null;
  @override
  Future<void> refresh() async => refreshes++;
  @override
  Future<List<ChapterRef>> chapters(String source, String workId) async => [];
  @override
  Future<void> delete(String source, String workId) async {
    deletions++;
    saved.removeWhere((work) => work.source == source && work.workId == workId);
    notifyListeners();
  }
}

Widget _app(Widget page, {bool dark = false}) => MaterialApp(
  theme: dark ? ArcShelfTheme.dark : ArcShelfTheme.light,
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context)
        .copyWith(textScaler: const TextScaler.linear(1.4)),
    child: child!,
  ),
  // MainShell reserves this area for the floating navigation.
  home: Padding(padding: const EdgeInsets.only(bottom: 84), child: page),
);

void _narrowScreen(WidgetTester tester) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(320, 640);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
}

void main() {
  testWidgets('continue restores the newest local chapter and page', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await ReadingProgressCache.write(
      const ReadingProgress(
        source: 'layout-fixture',
        workId: '0',
        chapterId: 'chapter-20',
        pageIndex: 2,
      ),
    );
    final store = _ShelfFixture();
    addTearDown(store.dispose);
    var detailsVisited = false;
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, __) => const BookshelfPage()),
        GoRoute(
          path: '/work/:source/:workId',
          builder: (_, __) {
            detailsVisited = true;
            return const Scaffold(body: Text('作品详情'));
          },
        ),
        GoRoute(
          path: '/read/:source/:workId/:chapterId',
          builder: (_, state) =>
              Scaffold(body: Text('恢复章节 ${state.pathParameters['chapterId']}')),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider<BookshelfStore>.value(
        value: store,
        child: MaterialApp.router(
          theme: ArcShelfTheme.light,
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('接着读'));
    await tester.pumpAndSettle();
    expect(router.state.uri.path, '/read/layout-fixture/0/chapter-20');
    expect(find.text('恢复章节 chapter-20'), findsOneWidget);
    expect(detailsVisited, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    '320px large text keeps continue card and saved-book controls usable',
    (tester) async {
      _narrowScreen(tester);
      final store = _ShelfFixture();
      addTearDown(store.dispose);
      await tester.pumpWidget(
        ChangeNotifierProvider<BookshelfStore>.value(
          value: store,
          child: _app(const BookshelfPage()),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('上次翻开的故事'), findsOneWidget);
      await tester.ensureVisible(find.text('接着读'));
      await tester.pumpAndSettle();
      expect(find.text('接着读').hitTestable(), findsOneWidget);

      await tester.tap(find.text('我的收藏'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('管理'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('移出书架').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('移出书架'));
      await tester.pumpAndSettle();
      expect(store.removals, 1);
      expect(find.text('我的书架'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    '320px large text preserves download progress, pause and cancellation',
    (tester) async {
      _narrowScreen(tester);
      final store = _DownloadFixture();
      final library = _LibraryFixture();
      addTearDown(store.dispose);
      addTearDown(library.dispose);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<DownloadStore>.value(value: store),
            ChangeNotifierProvider<LibraryStore>.value(value: library),
          ],
          child: _app(const DownloadsPage(), dark: true),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('1/3 章'), findsOneWidget);
      expect(find.text('56%'), findsOneWidget);
      await tester.ensureVisible(find.text('暂停'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('暂停'));
      expect(store.pauses, 1);
      await tester.tap(find.text('取消下载'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消任务'));
      await tester.pumpAndSettle();
      expect(store.cancellations, 1);
      expect(find.text('下载'), findsOneWidget);
      await tester.tap(find.text('记录'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('移除记录'));
      await tester.tap(find.text('移除记录'));
      expect(store.removals, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('downloads exposes offline works without a second page header', (
    tester,
  ) async {
    _narrowScreen(tester);
    final store = _DownloadFixture();
    final library = _LibraryFixture();
    addTearDown(store.dispose);
    addTearDown(library.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<DownloadStore>.value(value: store),
          ChangeNotifierProvider<LibraryStore>.value(value: library),
        ],
        child: _app(const DownloadsPage()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('下载中'), findsOneWidget);
    expect(find.text('离线作品'), findsOneWidget);
    expect(find.text('记录'), findsOneWidget);
    await tester.tap(find.text('离线作品'));
    await tester.pumpAndSettle();
    expect(find.byType(StudioPageHeader), findsOneWidget);
    expect(find.byKey(const ValueKey('offline-library-app-bar')), findsNothing);
    expect(find.text('已下载的漫画'), findsWidgets);
    expect(find.text('已下载的小说'), findsWidgets);
    expect(library.refreshes, 1);
    await tester.tap(find.widgetWithText(ChoiceChip, '小说'));
    await tester.pumpAndSettle();
    expect(find.text('已下载的漫画'), findsNothing);
    expect(find.text('已下载的小说'), findsWidgets);
    await tester.tap(find.byTooltip('刷新离线作品'));
    await tester.pumpAndSettle();
    expect(library.refreshes, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'standalone offline deletion closes overlays and keeps page alive',
    (tester) async {
      final library = _LibraryFixture();
      addTearDown(library.dispose);
      await tester.pumpWidget(
        ChangeNotifierProvider<LibraryStore>.value(
          value: library,
          child: MaterialApp(
            theme: ArcShelfTheme.light,
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const OfflineLibraryPage(),
                    ),
                  ),
                  child: const Text('打开离线作品'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开离线作品'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('作品选项').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除离线作品'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      expect(library.deletions, 1);
      expect(find.byType(AlertDialog), findsNothing);
      expect(
        find.byKey(const ValueKey('offline-library-app-bar')),
        findsOneWidget,
      );
      expect(find.text('已下载的小说'), findsWidgets);
      await tester.tap(find.byTooltip('返回'));
      await tester.pumpAndSettle();
      expect(find.text('打开离线作品'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
