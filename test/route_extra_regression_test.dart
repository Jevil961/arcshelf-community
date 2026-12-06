import 'package:arcshelf/core/router.dart';
import 'package:arcshelf/models/content.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const source = SourceInfo(
    id: 'demo',
    name: 'Demo',
    contentType: ContentType.comic,
    status: 'ready',
    capabilities: ['discover'],
    discoverViews: ['updates'],
    filterOptions: {},
    isDefault: true,
  );

  test('route extra accepts an in-memory SourceInfo', () {
    expect(sourceInfoFromRouteExtra(source), same(source));
  });

  test('route extra decodes a restored JSON map', () {
    final restored = sourceInfoFromRouteExtra({
      'public_id': 'demo',
      'name': 'Demo',
      'content_type': 'comic',
      'status': 'ready',
      'capabilities': ['discover'],
      'discover_views': ['updates'],
      'filter_options': <String, dynamic>{},
      'default': true,
    });
    expect(restored?.id, 'demo');
    expect(restored?.contentType, ContentType.comic);
  });

  test('route extra ignores malformed values', () {
    expect(sourceInfoFromRouteExtra({'filter_options': 'bad'}), isNull);
    expect(sourceInfoFromRouteExtra('not-a-source'), isNull);
  });

  test('content model skips malformed list entries instead of throwing', () {
    final payload = ChapterPayload.fromJson({
      'chapter_id': 'c1',
      'content_type': 'comic',
      'assets': [
        'bad-entry',
        {'url': 'https://example.test/page.jpg', 'fallback_urls': 'bad-list'},
      ],
      'sections': [
        'bad-entry',
        {'kind': 'page'},
      ],
    });
    expect(payload.assets, hasLength(1));
    expect(payload.assets.single.url, 'https://example.test/page.jpg');
    expect(payload.sections, hasLength(1));
  });
}
