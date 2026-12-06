import 'package:arcshelf/services/local_bookshelf.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test('concurrent work saves are independent and empty progress metadata retains the title', () async {
    await Future.wait([
      LocalBookshelf.save({
        'source': 'a',
        'work_id': '1',
        'title': '第一本',
      }, recent: true),
      LocalBookshelf.save({
        'source': 'a',
        'work_id': '2',
        'title': '第二本',
      }, recent: true),
    ]);
    await LocalBookshelf.save({
      'source': 'a',
      'work_id': '1',
      'title': '',
      'last_chapter': '第20章',
    }, recent: true);
    final rows = await LocalBookshelf.list(recent: true);
    expect(rows, hasLength(2));
    expect(rows.firstWhere((r) => r.workId == '1').title, '第一本');
    expect(rows.firstWhere((r) => r.workId == '1').lastChapter, '第20章');
  });
  test(
    'removing a favorite preserves recent reading and another work',
    () async {
      final first = {'source': 'a', 'work_id': '1', 'title': '第一本'};
      await LocalBookshelf.save(first);
      await LocalBookshelf.save(first, recent: true);
      await LocalBookshelf.save({
        'source': 'a',
        'work_id': '2',
        'title': '第二本',
      });
      await LocalBookshelf.remove('a', '1');
      expect((await LocalBookshelf.list()).single.workId, '2');
      expect((await LocalBookshelf.list(recent: true)).single.workId, '1');
    },
  );
}
