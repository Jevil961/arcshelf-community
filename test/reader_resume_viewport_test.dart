import 'dart:async';

import 'package:arcshelf/core/session.dart';
import 'package:arcshelf/models/models.dart';
import 'package:arcshelf/screens/reader_screen.dart';
import 'package:arcshelf/stores/reader_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SharedReader extends ReaderStore {
  final bootstrap = Completer<void>();
  bool resume = false;
  int revision = 3;
  Work? receivedWork;
  @override
  bool get hasResumePage => resume;
  @override
  int get resumePageIndex => 1;
  @override
  int get chapterLoadRevision => revision;
  @override
  void clearResumePage() => resume = false;
  @override
  Future<void> preloadNextChapter() async {}
  @override
  Future<void> init({
    required String source,
    required String workId,
    required String chapterId,
    Work? work,
    SourceInfo? sourceInfo,
  }) async {
    receivedWork = work;
    revision++;
    // The real shared store first flushes the previous route and restores
    // settings/local progress. Its cached payload can remain the same object.
    await bootstrap.future;
    resume = true;
    setPage(1);
    revision++;
    notifyListeners();
  }
}

void main() {
  testWidgets('resume waits for bootstrap and restores actual novel viewport', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final store = _SharedReader();
    final session = AppSession();
    await session.init();
    store.seedChapterContextForTest(
      work: Work.fromJson({
        'source': 'test',
        'work_id': 'book',
        'title': 'Test book',
        'content_type': 'novel',
        'chapters': [
          {'chapter_id': 'one', 'title': 'Test chapter', 'index': 0},
        ],
      }),
      payload: ChapterPayload.fromJson({
        'source': 'test',
        'chapter_id': 'one',
        'content_type': 'novel',
        'text': List.generate(
          120,
          (i) => 'Paragraph $i: ${'A complete original test sentence. ' * 5}',
        ).join('\n'),
      }),
      settings: const ReaderSettings(mode: ReaderMode.singlePage),
    );
    final completeWork = store.work!;
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ReaderStore>.value(value: store),
          ChangeNotifierProvider.value(value: session),
        ],
        child: MaterialApp(
          home: ReaderScreen(
            source: 'test',
            workId: 'book',
            chapterId: 'one',
            work: completeWork,
          ),
        ),
      ),
    );
    // Do not render/consume the previous route's ready chapter before init.
    final stalePageWasHidden = find.byType(PageView).evaluate().isEmpty;
    store.bootstrap.complete();
    await tester.pumpAndSettle();
    final view = tester.widget<PageView>(find.byType(PageView));
    expect(view.controller!.page, closeTo(1, 0.001));
    expect(stalePageWasHidden, isTrue);
    expect(store.receivedWork, same(completeWork));
    expect(store.page, 1);
    expect(store.hasResumePage, isFalse);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    store.dispose();
    session.dispose();
  });
}
