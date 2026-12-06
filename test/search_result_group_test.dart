import 'dart:convert';

import 'package:arcshelf/core/router.dart';
import 'package:arcshelf/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> row(
  String source,
  String title, {
  String? id,
  String type = 'comic',
  String author = '',
}) => {
  'source': source,
  'work_id': id ?? source,
  'title': title,
  'content_type': type,
  'author': author,
};

void main() {
  test('exact title leads sequels regardless of upstream result order', () {
    final groups = groupSearchResults([
      row('fast', '斗罗大陆5重生唐三'),
      row('same', '斗罗大陆外传'),
      row('original-fast', '斗罗大陆'),
      row('original-slow', '《斗罗大陆》'),
    ], query: '斗罗大陆');
    expect(groups.first.title, '斗罗大陆');
    expect(groups.first.primary['source'], 'original-fast');
    expect(groups.first.sourceCount, 2);
    expect(groups[1].title, '斗罗大陆5重生唐三');
  });

  test(
    'numeric provider work IDs remain addressable after route navigation',
    () {
      final group = groupSearchResults([
        {...row('a', '斗罗大陆'), 'work_id': 123},
        row('b', '斗罗大陆', id: '456'),
      ]).single;
      expect(group.primary['work_id'], '123');
      expect(group.contains('a', '123'), isTrue);
    },
  );

  test(
    'same work collapses across routes and preserves fastest primary IDs',
    () {
      final groups = groupSearchResults([
        row('fast', '斗罗大陆', id: '100'),
        row('slow', '《斗罗大陆》', id: 'abc'),
        row('third', '斗 罗 大 陆（漫画）'),
        row('fast', '斗罗大陆', id: '100'),
      ]);
      expect(groups, hasLength(1));
      expect(groups.single.sourceCount, 3);
      expect(groups.single.primary['source'], 'fast');
      expect(groups.single.primary['work_id'], '100');
      expect(groups.single.contains('slow', 'abc'), isTrue);
      expect(() => groups.single.routes.clear(), throwsUnsupportedError);
      expect(
        () => groups.single.primary['work_id'] = 'changed',
        throwsUnsupportedError,
      );
    },
  );

  test('sequels, subtitles and editions never merge by query prefix', () {
    final groups = groupSearchResults([
      row('a', '斗罗大陆'),
      row('b', '斗罗大陆Ⅱ绝世唐门'),
      row('c', '斗罗大陆3龙王传说'),
      row('d', '斗罗大陆（重制版）'),
      row('e', '斗罗大陆外传'),
    ]);
    expect(groups, hasLength(5));
  });

  test('full width ASCII and punctuation normalize without losing numbers', () {
    expect(normalizedWorkTitle('《ＡＢＣ：２》'), normalizedWorkTitle('abc 2'));
    expect(normalizedWorkTitle('ABC 2'), isNot(normalizedWorkTitle('ABC')));
    expect(normalizedWorkTitle('斗罗大陆2'), isNot(normalizedWorkTitle('斗罗大陆')));
  });

  test('novels and comics with the same title stay separate', () {
    final groups = groupSearchResults([
      row('comic', '斗罗大陆'),
      row('novel', '斗罗大陆', type: 'novel'),
    ]);
    expect(groups, hasLength(2));
  });

  test('novel author conflicts are not bridged by missing author metadata', () {
    final groups = groupSearchResults([
      row('unknown', '同名故事', type: 'novel'),
      row('a', '同名故事', type: 'novel', author: '甲作者'),
      row('b', '同名故事', type: 'novel', author: '乙作者'),
      row('c', '同名故事', type: 'novel', author: '作者：甲作者'),
    ]);
    expect(groups, hasLength(3));
    expect(groups[0].routes, hasLength(1));
    expect(groups[1].routes.map((row) => row['source']), ['a', 'c']);
    expect(groups[2].routes, hasLength(1));
  });

  test('unknown novel author can join an otherwise unambiguous title', () {
    final groups = groupSearchResults([
      row('a', '斗罗大陆', type: 'novel', author: '未知作者'),
      row('b', '斗罗大陆', type: 'novel', author: '唐家三少'),
    ]);
    expect(groups, hasLength(1));
  });

  test('untitled and invalid rows cannot collapse unrelated work IDs', () {
    final groups = groupSearchResults([
      row('a', ''),
      row('b', ''),
      row('', '斗罗大陆'),
      row('c', '斗罗大陆', id: ''),
    ]);
    expect(groups, hasLength(2));
  });

  test('JSON navigation restores routes and original SourceInfo safely', () {
    final group = groupSearchResults([row('a', '斗罗大陆'), row('b', '斗罗大陆')])
        .single;
    final source = SourceInfo.fromJson({'public_id': 'a', 'name': '线路A'});
    final extra = jsonDecode(
      jsonEncode(
        groupedWorkRouteExtra(
          sourceInfo: source,
          group: group,
          searchRevision: 7,
        ),
      ),
    ) as Map;
    expect(sourceInfoFromRouteExtra(extra)?.id, 'a');
    expect(SearchResultGroup.fromJson(extra['search_group'])?.sourceCount, 2);
    expect(
      SearchResultGroup.fromJson({
        'routes': ['bad'],
      }),
      isNull,
    );
    expect(
      SearchResultGroup.fromJson({
        'routes': [row('a', '斗罗大陆'), row('b', '别的作品')],
      }),
      isNull,
    );
    expect(sourceInfoFromRouteExtra({'source_info': 'bad'}), isNull);
  });
}
