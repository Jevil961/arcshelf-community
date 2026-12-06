import 'dart:async';

import 'package:arcshelf/models/models.dart';
import 'package:arcshelf/services/reading_progress_cache.dart';
import 'package:arcshelf/stores/reader_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('automatic next chapter is enabled by default and persists', () {
    const defaults = ReaderSettings();
    expect(defaults.autoNextChapter, isTrue);

    final disabled = defaults.copyWith(
      chapterAdvanceMode: ChapterAdvanceMode.manual,
    );
    final restored = ReaderSettings.fromMap(disabled.toMap());
    expect(restored.autoNextChapter, isFalse);

    final continuous = ReaderSettings.fromMap(
      defaults
          .copyWith(chapterAdvanceMode: ChapterAdvanceMode.continuous)
          .toMap(),
    );
    expect(continuous.continuousChapters, isTrue);

    final legacyEnabled = ReaderSettings.fromMap(const <String, dynamic>{
      'auto_next_chapter': 1,
    });
    final legacyDisabled = ReaderSettings.fromMap(const <String, dynamic>{
      'auto_next_chapter': 0,
    });
    expect(legacyEnabled.chapterAdvanceMode, ChapterAdvanceMode.automatic);
    expect(legacyDisabled.chapterAdvanceMode, ChapterAdvanceMode.manual);
  });

  test('corrupt persisted reader settings are normalized safely', () {
    final settings = ReaderSettings.fromMap(<String, dynamic>{
      'mode': '999',
      'orientation': -7.4,
      'reverse_tap': true,
      'volume_key': 'no',
      'chapter_advance_mode': '2',
      'side_padding': double.infinity,
      'edge_crop': -100,
      'double_page': 'yes',
      'strip_gap': 1000,
      'novel_font_size': '20.5',
      'novel_line_height': double.nan,
      'novel_theme': '999',
      'novel_indent': false,
    });

    expect(settings.mode, ReaderMode.values.last);
    expect(settings.orientation, ReaderOrientation.values.first);
    expect(settings.reverseTapArea, isTrue);
    expect(settings.volumeKeyTurnPage, isFalse);
    expect(settings.chapterAdvanceMode, ChapterAdvanceMode.continuous);
    expect(settings.sidePadding, 0);
    expect(settings.edgeCrop, 0);
    expect(settings.doublePageSplit, isTrue);
    expect(settings.stripGap, 24);
    expect(settings.novelFontSize, 20.5);
    expect(settings.novelLineHeight, 1.85);
    expect(settings.novelTheme, NovelTheme.values.last);
    expect(settings.novelIndent, isFalse);
  });

  test('stale chapter trigger cannot advance the current chapter', () async {
    var loadCount = 0;
    final store =
        ReaderStore(
          chapterPayloadLoader: (source, workId, chapterId) async {
            loadCount++;
            return _payload(chapterId);
          },
        )..seedChapterContextForTest(
          work: _work(),
          payload: _payload('chapter-2'),
          currentIndex: 1,
        );

    expect(await store.autoNext('chapter-1'), isFalse);
    expect(store.currentIndex, 1);
    expect(loadCount, 0);
    store.dispose();
  });

  test('disabled automatic next chapter never advances', () async {
    var loadCount = 0;
    final store =
        ReaderStore(
          chapterPayloadLoader: (source, workId, chapterId) async {
            loadCount++;
            return _payload(chapterId);
          },
        )..seedChapterContextForTest(
          work: _work(),
          payload: _payload('chapter-1'),
          settings: const ReaderSettings(
            chapterAdvanceMode: ChapterAdvanceMode.manual,
          ),
        );

    expect(await store.autoNext('chapter-1'), isFalse);
    expect(store.currentIndex, 0);
    expect(loadCount, 0);
    store.dispose();
  });

  test('duplicate automatic triggers advance exactly one chapter', () async {
    final chapter2 = Completer<ChapterPayload>();
    final loaded = <String>[];
    final store = ReaderStore(
      chapterPayloadLoader: (source, workId, chapterId) {
        loaded.add(chapterId);
        if (chapterId == 'chapter-2') return chapter2.future;
        return Future.value(_payload(chapterId));
      },
    )..seedChapterContextForTest(work: _work(), payload: _payload('chapter-1'));

    final first = store.autoNext('chapter-1');
    await Future<void>.delayed(Duration.zero);
    final duplicate = await store.autoNext('chapter-1');

    expect(duplicate, isFalse);
    chapter2.complete(_payload('chapter-2'));
    expect(await first, isTrue);
    expect(store.currentIndex, 1);
    expect(store.currentChapter?.id, 'chapter-2');
    expect(loaded, ['chapter-2']);
    store.dispose();
  });

  test(
    'failed chapter navigation preserves current content and progress',
    () async {
      final store =
          ReaderStore(
            chapterPayloadLoader: (source, workId, chapterId) async {
              throw Exception('network failed');
            },
          )..seedChapterContextForTest(
            work: _work(),
            payload: _payload('chapter-1'),
          );
      await store.activateProgressForTest('source', 'work', 'chapter-1');
      store.setPage(2);
      await store.flushProgress();

      expect(await store.next(), isFalse);
      expect(store.currentIndex, 0);
      expect(store.currentChapter?.id, 'chapter-1');
      expect(store.payload?.chapterId, 'chapter-1');
      expect(store.error, isNull);
      expect(store.chapterTransitionError, isNotNull);

      final saved = await ReadingProgressCache.read('source', 'work');
      expect(saved?.chapterId, 'chapter-1');
      expect(saved?.pageIndex, 2);
      store.dispose();
    },
  );

  test(
    'empty target chapter is rejected without replacing current chapter',
    () async {
      final store =
          ReaderStore(
            chapterPayloadLoader: (source, workId, chapterId) async =>
                ChapterPayload(
                  source: source,
                  chapterId: chapterId,
                  contentType: ContentType.novel,
                  text: '',
                ),
          )..seedChapterContextForTest(
            work: _work(),
            payload: _payload('chapter-1'),
          );

      expect(await store.next(), isFalse);
      expect(store.currentIndex, 0);
      expect(store.payload?.chapterId, 'chapter-1');
      expect(store.chapterTransitionError, contains('内容为空'));
      store.dispose();
    },
  );

  test('comic target without a usable image is rejected safely', () async {
    final store = ReaderStore(
      chapterPayloadLoader: (source, workId, chapterId) async => ChapterPayload(
        source: source,
        chapterId: chapterId,
        contentType: ContentType.comic,
        assets: const [ChapterAsset(url: '')],
      ),
    )..seedChapterContextForTest(work: _work(), payload: _payload('chapter-1'));

    expect(await store.next(), isFalse);
    expect(store.currentIndex, 0);
    expect(store.payload?.chapterId, 'chapter-1');
    expect(store.chapterTransitionError, contains('内容为空'));
    store.dispose();
  });

  test('mismatched target chapter is rejected safely', () async {
    final store = ReaderStore(
      chapterPayloadLoader: (source, workId, chapterId) async =>
          _payload('wrong-chapter'),
    )..seedChapterContextForTest(work: _work(), payload: _payload('chapter-1'));

    expect(await store.next(), isFalse);
    expect(store.currentIndex, 0);
    expect(store.payload?.chapterId, 'chapter-1');
    expect(store.chapterTransitionError, contains('标识不匹配'));
    store.dispose();
  });

  test('failed navigation can be retried successfully', () async {
    var attempts = 0;
    final store = ReaderStore(
      chapterPayloadLoader: (source, workId, chapterId) async {
        attempts++;
        if (attempts == 1) throw Exception('temporary failure');
        return _payload(chapterId);
      },
    )..seedChapterContextForTest(work: _work(), payload: _payload('chapter-1'));

    expect(await store.next(), isFalse);
    expect(await store.next(), isTrue);
    expect(store.currentIndex, 1);
    expect(store.payload?.chapterId, 'chapter-2');
    expect(attempts, 2);
    store.dispose();
  });

  test('real chapter boundaries do not request nonexistent chapters', () async {
    var loadCount = 0;
    final store = ReaderStore(
      chapterPayloadLoader: (source, workId, chapterId) async {
        loadCount++;
        return _payload(chapterId);
      },
    )..seedChapterContextForTest(work: _work(), payload: _payload('chapter-1'));

    expect(await store.prev(), isFalse);
    expect(loadCount, 0);

    store.seedChapterContextForTest(
      work: _work(),
      payload: _payload('chapter-3'),
      currentIndex: 2,
    );
    expect(await store.next(), isFalse);
    expect(loadCount, 0);
    store.dispose();
  });

  test(
    'continuous flow appends without switching then saves visible chapter',
    () async {
      final store =
          ReaderStore(
            chapterPayloadLoader: (source, workId, chapterId) async =>
                _payload(chapterId),
          )..seedChapterContextForTest(
            work: _work(),
            payload: _payload('chapter-1'),
            settings: const ReaderSettings(
              chapterAdvanceMode: ChapterAdvanceMode.continuous,
            ),
          );

      expect(store.continuousSegments.length, 1);
      await store.loadNextContinuousChapter();
      expect(store.continuousSegments.map((item) => item.chapter.id), [
        'chapter-1',
        'chapter-2',
      ]);
      expect(store.currentChapter?.id, 'chapter-1');

      await store.activateContinuousChapter(
        chapterId: 'chapter-2',
        page: 3,
        progress: 0.6,
      );
      await store.flushProgress();
      final saved = await ReadingProgressCache.read('source', 'work');
      expect(store.currentChapter?.id, 'chapter-2');
      expect(saved?.chapterId, 'chapter-2');
      expect(saved?.pageIndex, 3);
      store.dispose();
    },
  );

  test(
    'continuous flow prepends the previous chapter without switching',
    () async {
      final loaded = <String>[];
      final store =
          ReaderStore(
            chapterPayloadLoader: (source, workId, chapterId) async {
              loaded.add(chapterId);
              return _payload(chapterId);
            },
          )..seedChapterContextForTest(
            work: _work(),
            payload: _payload('chapter-2'),
            currentIndex: 1,
            settings: const ReaderSettings(
              chapterAdvanceMode: ChapterAdvanceMode.continuous,
            ),
          );

      expect(await store.loadPreviousContinuousChapter(), isTrue);
      expect(store.continuousSegments.map((item) => item.chapter.id), [
        'chapter-1',
        'chapter-2',
      ]);
      expect(store.currentChapter?.id, 'chapter-2');
      expect(loaded, ['chapter-1']);

      expect(await store.loadPreviousContinuousChapter(), isFalse);
      expect(loaded, ['chapter-1']);
      store.dispose();
    },
  );

  test(
    'continuous flow rejects a payload with the wrong content type',
    () async {
      final store =
          ReaderStore(
            chapterPayloadLoader: (source, workId, chapterId) async =>
                ChapterPayload(
                  source: source,
                  chapterId: chapterId,
                  contentType: ContentType.comic,
                  assets: const [
                    ChapterAsset(url: 'https://example.com/page.jpg'),
                  ],
                ),
          )..seedChapterContextForTest(
            work: _work(),
            payload: _payload('chapter-1'),
            settings: const ReaderSettings(
              chapterAdvanceMode: ChapterAdvanceMode.continuous,
            ),
          );

      await store.loadNextContinuousChapter();
      expect(store.continuousSegments.map((item) => item.chapter.id), [
        'chapter-1',
      ]);
      expect(store.continuousLoadError, contains('内容类型不匹配'));
      store.dispose();
    },
  );
}

Work _work() => const Work(
  source: 'source',
  workId: 'work',
  title: 'work',
  chapters: [
    ChapterRef(id: 'chapter-1', title: '1', index: 0),
    ChapterRef(id: 'chapter-2', title: '2', index: 1),
    ChapterRef(id: 'chapter-3', title: '3', index: 2),
  ],
  chapterCount: 3,
);

ChapterPayload _payload(String chapterId) => ChapterPayload(
  source: 'source',
  chapterId: chapterId,
  contentType: ContentType.novel,
  text: 'content',
);
