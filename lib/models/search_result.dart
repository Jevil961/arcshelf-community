import 'content.dart';

/// A presentation identity only. Provider IDs, chapters, downloads and progress
/// always keep their original source/work identity.
String normalizedWorkTitle(String title) {
  var text = String.fromCharCodes(
    sanitizeNovelText(title).runes.map((rune) {
      return rune >= 0xff01 && rune <= 0xff5e ? rune - 0xfee0 : rune;
    }),
  ).toLowerCase();
  text = text.replaceAll(
    RegExp(r'[\(（\[【]\s*(?:漫画|小说|连载中|已完结|完结)\s*[\)）\]】]\s*$'),
    '',
  );
  // Keep sequel numbers, subtitles and edition names. Never use a query prefix
  // or substring match: 斗罗大陆 and 斗罗大陆Ⅱ must remain different works.
  return text.replaceAll(
    RegExp(
      r'''[\s\u3000\u200b-\u200f\u2060\ufeff《》〈〉「」『』【】\[\]()（）“”‘’"'·•:：,，.。!?！？_\-]''',
    ),
    '',
  );
}

String _authorKey(Object? value) {
  final key = normalizedWorkTitle((value ?? '').toString())
      .replaceFirst(RegExp(r'^作者'), '');
  return const {'', '未知', '未知作者', '佚名', '暂无', '无', 'none', 'null'}.contains(key)
      ? ''
      : key;
}

String searchRouteKey(Map<String, dynamic> item) =>
    '${item['source']}::${item['work_id']}';

class SearchResultGroup {
  SearchResultGroup(Iterable<Map<String, dynamic>> items)
    : routes = List.unmodifiable(
        items.map((item) => Map<String, dynamic>.unmodifiable(item)),
      );

  final List<Map<String, dynamic>> routes;
  Map<String, dynamic> get primary => routes.first;
  String get id => searchRouteKey(primary);
  String get title => primary['title']?.toString() ?? '';
  ContentType get contentType => parseContentType(primary['content_type']);
  late final int sourceCount = routes
      .map((item) => item['source'])
      .toSet()
      .length;

  bool contains(String source, String workId) => routes.any(
    (item) => item['source'] == source && item['work_id'] == workId,
  );

  Map<String, dynamic> toJson() => {'routes': routes};

  static SearchResultGroup? fromJson(Object? raw) {
    if (raw is! Map || raw['routes'] is! List) return null;
    final rows = raw['routes'] as List;
    if (rows.isEmpty) return null;
    try {
      final groups = groupSearchResults(
        rows.whereType<Map>().map((item) => Map<String, dynamic>.from(item)),
      );
      // Restored route extras must not combine unrelated books.
      return groups.length == 1 ? groups.single : null;
    } catch (_) {
      return null;
    }
  }
}

/// Results stay in first-response order; late routes enrich an existing card.
/// Conflicting known novel authors are partitioned before unknown authors, so
/// an unknown row cannot bridge two unrelated books with the same name.
List<SearchResultGroup> groupSearchResults(
  Iterable<Map<String, dynamic>> results, {
  String query = '',
}) {
  final seen = <String>{};
  final buckets = <String, List<Map<String, dynamic>>>{};
  final order = <String, int>{};
  for (final item in results) {
    final source = item['source']?.toString() ?? '';
    final workId = item['work_id']?.toString() ?? '';
    if (source.isEmpty || workId.isEmpty) continue;
    final routeKey = searchRouteKey(item);
    if (!seen.add(routeKey)) continue;
    order[routeKey] = order.length;
    final title = normalizedWorkTitle(item['title']?.toString() ?? '');
    final type = parseContentType(item['content_type']);
    final key = '${type.name}:${title.isEmpty ? routeKey : title}';
    buckets.putIfAbsent(key, () => []).add({
      ...item,
      'source': source,
      'work_id': workId,
    });
  }
  final groups = <SearchResultGroup>[];
  for (final rows in buckets.values) {
    final authors = rows.map((row) => _authorKey(row['author'])).toSet()
      ..remove('');
    if (parseContentType(rows.first['content_type']) != ContentType.novel ||
        authors.length <= 1) {
      groups.add(SearchResultGroup(rows));
    } else {
      final byAuthor = <String, List<Map<String, dynamic>>>{};
      for (final row in rows) {
        byAuthor.putIfAbsent(_authorKey(row['author']), () => []).add(row);
      }
      groups.addAll(byAuthor.values.map(SearchResultGroup.new));
    }
  }
  final keyword = normalizedWorkTitle(query);
  int relevance(SearchResultGroup group) {
    if (keyword.isEmpty) return 0;
    final title = normalizedWorkTitle(group.title);
    if (title == keyword) return 0;
    if (title.startsWith(keyword)) return 1;
    if (title.contains(keyword)) return 2;
    if (group.routes.any(
      (row) => _authorKey(row['author']).contains(keyword),
    )) {
      return 3;
    }
    return 4;
  }

  final ranks = {for (final group in groups) group.id: relevance(group)};
  groups.sort((a, b) {
    final match = ranks[a.id]!.compareTo(ranks[b.id]!);
    return match != 0 ? match : order[a.id]!.compareTo(order[b.id]!);
  });
  return List.unmodifiable(groups);
}

/// JSON-safe navigation payload. The optional live-search revision lets a
/// detail page pick up slower results without accepting a different query.
Map<String, dynamic> groupedWorkRouteExtra({
  SourceInfo? sourceInfo,
  required SearchResultGroup group,
  required int searchRevision,
}) => {
  'source_info': sourceInfo?.toJson(),
  'search_group': group.toJson(),
  'search_revision': searchRevision,
};

List<SearchResultGroup> groupSearchSnapshot(
  (List<Map<String, dynamic>>, String) input,
) => groupSearchResults(input.$1, query: input.$2);
