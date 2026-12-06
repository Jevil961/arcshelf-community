import 'package:arcshelf/models/models.dart';
import 'package:arcshelf/services/local_bookshelf.dart';
import 'package:arcshelf/services/reading_progress_cache.dart';
import 'package:arcshelf/stores/reader_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test(
    'chapter 18 to chapter 20 page 2 persists immediately without a server',
    () async {
      final reader = ReaderStore();
      await reader.activateProgressForTest('comic', 'work', 'chapter-18');
      await reader.activateProgressForTest('comic', 'work', 'chapter-20');
      reader.setPage(2);
      await reader.flushProgress();
      final saved = await ReadingProgressCache.read('comic', 'work');
      expect(saved!.chapterId, 'chapter-20');
      expect(saved.pageIndex, 2);
      reader.dispose();
    },
  );
  test(
    'recent reading is visible immediately without a timer threshold',
    () async {
      final reader = ReaderStore();
      await reader.activateProgressForTest('json_test', 'work', 'chapter-1');
      await reader.flushProgress();
      expect((await LocalBookshelf.list(recent: true)).single.workId, 'work');
      expect(
        (await ReadingProgressCache.read('json_test', 'work'))!.chapterId,
        'chapter-1',
      );
      reader.dispose();
    },
  );
  test(
    'newer preference progress wins over an older local database snapshot',
    () {
      final old = ReadingProgress(
        source: 'comic',
        workId: 'work',
        chapterId: 'chapter-18',
        updatedAt: DateTime(2026, 7, 13, 10),
      );
      final current = ReadingProgress(
        source: 'comic',
        workId: 'work',
        chapterId: 'chapter-20',
        pageIndex: 2,
        updatedAt: DateTime(2026, 7, 13, 11),
      );
      expect(ReadingProgressCache.newest(current, old), same(current));
    },
  );
  test(
    'independent local files retain positions with identical chapter names',
    () async {
      final reader = ReaderStore();
      await reader.activateProgressForTest(
        'local',
        'book-a',
        'same-chapter-name',
      );
      reader.setPage(2);
      await reader.flushProgress();
      await reader.activateProgressForTest(
        'local',
        'book-b',
        'same-chapter-name',
      );
      reader.setPage(7);
      await reader.flushProgress();
      expect(
        (await ReadingProgressCache.read('local', 'book-a'))!.pageIndex,
        2,
      );
      expect(
        (await ReadingProgressCache.read('local', 'book-b'))!.pageIndex,
        7,
      );
      reader.dispose();
    },
  );
}
