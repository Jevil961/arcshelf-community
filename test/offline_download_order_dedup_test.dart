import 'dart:io';

import 'package:arcshelf/core/storage/offline_store.dart';
import 'package:arcshelf/models/models.dart';
import 'package:arcshelf/stores/download_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('offline chapter ordering', () {
    test('reversed UI selection is restored to the work catalogue order', () {
      const catalogue = <ChapterRef>[
        ChapterRef(id: 'c1', title: '第1章', index: 91),
        ChapterRef(id: 'c2', title: '第2章', index: 92),
        ChapterRef(id: 'c3', title: '第3章', index: 93),
      ];
      const work = Work(
        source: 'source',
        workId: 'work',
        title: 'work',
        chapters: catalogue,
        chapterCount: 3,
      );

      final ordered = DownloadStore.canonicalizeDownloadChapters(work, [
        catalogue[2],
        catalogue[1],
        catalogue[0],
        catalogue[1],
      ]);

      expect(ordered.map((chapter) => chapter.id), ['c1', 'c2', 'c3']);
      expect(ordered.map((chapter) => chapter.index), [0, 1, 2]);
    });

    test(
      'legacy fully reversed chapter indices are repaired by title order',
      () {
        final ordered = OfflineStore.orderChaptersForLibrary(const [
          ChapterRef(id: 'c3', title: '第3章', index: 0),
          ChapterRef(id: 'c2', title: '第2章', index: 1),
          ChapterRef(id: 'c1', title: '第1章', index: 2),
        ]);

        expect(ordered.map((chapter) => chapter.id), ['c1', 'c2', 'c3']);
      },
    );

    test('legacy range-download index collisions are repaired', () {
      final ordered = OfflineStore.orderChaptersForLibrary(const [
        ChapterRef(id: 'c1', title: '第1章', index: 0),
        ChapterRef(id: 'c3', title: '第3章', index: 0),
        ChapterRef(id: 'c2', title: '第2章', index: 1),
        ChapterRef(id: 'c4', title: '第4章', index: 1),
      ]);

      expect(ordered.map((chapter) => chapter.id), ['c1', 'c2', 'c3', 'c4']);
    });

    test('non-numeric source ordering is not guessed', () {
      final ordered = OfflineStore.orderChaptersForLibrary(const [
        ChapterRef(id: 'prologue', title: '序章', index: 0),
        ChapterRef(id: 'extra', title: '番外', index: 0),
      ]);

      expect(ordered.map((chapter) => chapter.id), ['prologue', 'extra']);
    });
  });

  group('offline file completeness detection', () {
    late Directory root;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('arcshelf-offline-test-');
    });

    tearDown(() async {
      if (await root.exists()) await root.delete(recursive: true);
    });

    test('existing novel content is reusable', () async {
      await File('${root.path}${Platform.pathSeparator}content.txt')
          .writeAsString('完整章节内容');

      expect(
        await OfflineStore.inspectChapterFiles(root, ContentType.novel),
        1,
      );
    });

    test(
      'complete comic files are reusable but incomplete sets are not',
      () async {
        await File('${root.path}${Platform.pathSeparator}0000.jpg')
            .writeAsBytes(List<int>.filled(120, 1));
        await File('${root.path}${Platform.pathSeparator}0001.webp')
            .writeAsBytes(List<int>.filled(180, 2));

        expect(
          await OfflineStore.inspectChapterFiles(root, ContentType.comic),
          2,
        );
        expect(
          await OfflineStore.inspectChapterFiles(
            root,
            ContentType.comic,
            expectedImageCount: 3,
          ),
          isNull,
        );
      },
    );

    test('truncated comic file prevents a false downloaded marker', () async {
      await File('${root.path}${Platform.pathSeparator}0000.jpg')
          .writeAsBytes(List<int>.filled(99, 1));

      expect(
        await OfflineStore.inspectChapterFiles(root, ContentType.comic),
        isNull,
      );
    });
  });
}
