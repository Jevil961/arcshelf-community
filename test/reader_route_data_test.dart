import 'package:arcshelf/core/reader_route_data.dart';
import 'package:arcshelf/core/router.dart';
import 'package:arcshelf/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const work = Work(
    source: 'manhuafree',
    workId: 'hip:bTox',
    title: '测试',
    chapters: [ChapterRef(id: 'hip:chapter_1', title: '第一章')],
    chapterCount: 1,
  );
  final source = SourceInfo.fromJson({
    'id': 'manhuafree',
    'name': '路线3',
    'content_type': 'comic',
  });

  test(
    'reader reuses the exact complete work from the matching detail page',
    () {
      final extra = ReaderRouteData(work: work, sourceInfo: source);
      expect(
        extra.matchingWork('manhuafree', 'hip:bTox', 'hip:chapter_1'),
        same(work),
      );
      expect(sourceInfoFromRouteExtra(extra), same(source));
    },
  );

  test('another route, work or chapter cannot reuse the detail catalog', () {
    const extra = ReaderRouteData(work: work);
    expect(extra.matchingWork('baozi', 'hip:bTox', 'hip:chapter_1'), isNull);
    expect(
      extra.matchingWork('manhuafree', 'hip:bToy', 'hip:chapter_1'),
      isNull,
    );
    expect(
      extra.matchingWork('manhuafree', 'hip:bTox', 'hip:chapter_2'),
      isNull,
    );
  });

  test('restored source metadata still supports reloading a missing work', () {
    expect(
      sourceInfoFromRouteExtra({'source_info': source.toJson()})?.id,
      source.id,
    );
    expect(sourceInfoFromRouteExtra(null), isNull);
  });
}
