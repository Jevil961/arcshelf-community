import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:arcshelf/models/models.dart';
import 'package:arcshelf/stores/reader_store.dart';
import 'package:arcshelf/screens/reader_screen.dart';
import 'package:arcshelf/core/session.dart';
import 'package:shared_preferences/shared_preferences.dart';

class DelayedReader extends ReaderStore {
  @override
  Future<void> init({
    required String source,
    required String workId,
    required String chapterId,
    Work? work,
    SourceInfo? sourceInfo,
  }) async {}

  @override
  Future<void> preloadNextChapter() async {}

  void finish({int paragraphs = 2, String title = '测试'}) {
    seedChapterContextForTest(
      work: Work.fromJson({
        'source': 'test',
        'work_id': 'book',
        'title': title,
        'content_type': 'novel',
        'chapters': [
          {'chapter_id': 'one', 'title': '第一章', 'index': 0},
          {'chapter_id': 'two', 'title': '第二章', 'index': 1},
        ],
      }),
      payload: ChapterPayload.fromJson({
        'source': 'test',
        'chapter_id': 'one',
        'content_type': 'novel',
        'text': List.generate(
          paragraphs,
          (index) => '第 $index 段正文，故事仍在继续。',
        ).join('\n'),
      }),
    );
    notifyListeners();
  }
}

Widget _readerApp(DelayedReader store, {double textScale = 1}) => MultiProvider(
  providers: [
    ChangeNotifierProvider<ReaderStore>.value(value: store),
    ChangeNotifierProvider(create: (_) => AppSession()),
  ],
  child: MaterialApp(
    theme: ThemeData.dark(useMaterial3: true),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.linear(textScale)),
      child: child!,
    ),
    home: const ReaderScreen(source: 'test', workId: 'book', chapterId: 'one'),
  ),
);

BoxDecoration _chromeDecoration(WidgetTester tester, Finder child) {
  final containers = tester.widgetList<Container>(
    find.ancestor(of: child, matching: find.byType(Container)),
  );
  return containers
      .map((widget) => widget.decoration)
      .whereType<BoxDecoration>()
      .firstWhere((decoration) => decoration.color != null);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('chapter metadata refreshes toolbar without a page change', (
    tester,
  ) async {
    final store = DelayedReader();
    await tester.pumpWidget(_readerApp(store));
    expect(find.text('正在准备你的故事'), findsOneWidget);
    store.finish();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(store.page, 0);
    expect(find.text('第一章'), findsWidgets);
    expect(find.text('小说  ·  第 1 / 2 章'), findsOneWidget);
    expect(find.textContaining('/ 0 章'), findsNothing);
    final next = tester.widget<TextButton>(
      find.widgetWithText(TextButton, '下一章'),
    );
    expect(next.onPressed, isNotNull);
    await tester.pumpWidget(const SizedBox());
    store.dispose();
  });

  testWidgets(
    'novel reading controls and paper preview fit a narrow enlarged layout',
    (tester) async {
      tester.view.physicalSize = const Size(320, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = DelayedReader();
      await tester.pumpWidget(_readerApp(store, textScale: 1.4));
      store.finish(paragraphs: 80, title: '这是一本名字很长但仍然应当清晰显示的小说');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
      expect(find.text('上一章'), findsOneWidget);
      expect(find.text('下一章'), findsOneWidget);
      await tester.tap(find.byTooltip('阅读设置'));
      await tester.pumpAndSettle();
      expect(find.text('你的阅读方式'), findsOneWidget);
      expect(find.text('阅读效果预览'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pumpAndSettle();
      expect(find.byType(ReaderScreen), findsOneWidget);
      expect(find.text('你的阅读方式'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      store.dispose();
    },
  );

  testWidgets(
    'novel toolbars cover body text with an opaque matching paper surface',
    (tester) async {
      final store = DelayedReader();
      await tester.pumpWidget(_readerApp(store));
      store.finish(paragraphs: 80);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      final paper = NovelThemePalette.of(store.settings.novelTheme).background;
      final top = _chromeDecoration(tester, find.byTooltip('返回作品'));
      final bottom = _chromeDecoration(tester, find.text('章节进度'));
      expect(top.color, paper);
      expect(bottom.color, paper);
      expect(top.color!.a, 1);
      expect(bottom.color!.a, 1);
      final bars = tester
          .widget<AnnotatedRegion<SystemUiOverlayStyle>>(
            find
                .descendant(
                  of: find.byType(ReaderScreen),
                  matching: find.byWidgetPredicate(
                    (w) => w is AnnotatedRegion<SystemUiOverlayStyle>,
                  ),
                )
                .first,
          )
          .value;
      expect(bars.statusBarIconBrightness, Brightness.dark);
      expect(bars.systemNavigationBarIconBrightness, Brightness.dark);
      store.updateSettings(
        store.settings.copyWith(novelTheme: NovelTheme.dark),
      );
      await tester.pumpAndSettle();
      final nightBars = tester
          .widget<AnnotatedRegion<SystemUiOverlayStyle>>(
            find
                .descendant(
                  of: find.byType(ReaderScreen),
                  matching: find.byWidgetPredicate(
                    (w) => w is AnnotatedRegion<SystemUiOverlayStyle>,
                  ),
                )
                .first,
          )
          .value;
      expect(nightBars.statusBarIconBrightness, Brightness.light);
      expect(nightBars.systemNavigationBarIconBrightness, Brightness.light);
      expect(find.text('第一章'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      store.dispose();
    },
  );
}
