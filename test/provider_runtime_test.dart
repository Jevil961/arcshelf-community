import 'dart:async';

import 'package:arcshelf/core/crawler/base_provider.dart';
import 'package:arcshelf/core/crawler/provider_runtime.dart';
import 'package:flutter_test/flutter_test.dart';

class _Source extends BaseProvider {
  _Source({String type = 'comic'})
    : super(
        SourceDefinition(
          id: 'test_source',
          name: '测试',
          contentType: type,
          adapterType: 'biquge',
          capabilities: const [],
          discoverViews: const [],
        ),
      );
  int chapterCalls = 0;
  int workCalls = 0;
  Completer<void>? gate;
  bool invalid = false;
  bool undeclaredCount = false;
  @override
  Future<Map<String, dynamic>> getChapter(String id) async {
    chapterCalls++;
    await gate?.future;
    if (invalid) {
      return {
        'source': this.id,
        'chapter_id': id,
        'content_type': 'comic',
        'declared_page_count': 2,
        'assets': [
          {'url': 'https://example.com/1.jpg'},
        ],
      };
    }
    final value = contentType == 'novel'
        ? novelPayload(id, '完整小说正文，段落保留。')
        : comicPayload(id, [
            'https://example.com/1.jpg',
            'https://example.com/2.jpg',
          ]);
    if (undeclaredCount) value['declared_page_count'] = 0;
    return value;
  }

  @override
  Future<Map<String, dynamic>> getWork(String workId) async {
    workCalls++;
    await gate?.future;
    return workDict(workId: workId, title: '测试书籍');
  }

  @override
  Future<List<Map<String, dynamic>>> search(
    String query, {
    int page = 1,
  }) async => [];
  @override
  Future<List<Map<String, dynamic>>> discover({
    String view = 'updates',
    int page = 1,
    String? genre,
    String? status,
    String? region,
    String? sort,
  }) async => [];
}

void main() {
  for (final type in ['comic', 'novel']) {
    test(
      '$type preload and reader join one request and reuse a validated chapter',
      () async {
        final source = _Source(type: type)..gate = Completer<void>();
        final managed = ManagedProvider(source);
        final first = managed.getChapter('one');
        final second = managed.getChapter('one');
        source.gate!.complete();
        final values = await Future.wait([first, second]);
        expect(source.chapterCalls, 1);
        values.first['text'] = '外部修改';
        if (type == 'comic') (values.first['assets'] as List).clear();
        final cached = await managed.getChapter('one');
        expect(source.chapterCalls, 1);
        expect(cached['text'], type == 'novel' ? '完整小说正文，段落保留。' : null);
        if (type == 'comic') expect(cached['assets'], hasLength(2));
        expect(managed.stats.joinedRequests, 1);
        expect(managed.stats.cacheHits, 1);
      },
    );
  }
  test(
    'catalog refresh is fresh while duplicate simultaneous opens are joined',
    () async {
      final source = _Source()..gate = Completer<void>();
      final managed = ManagedProvider(source);
      final a = managed.getWork('book');
      final b = managed.getWork('book');
      source.gate!.complete();
      await Future.wait([a, b]);
      expect(source.workCalls, 1);
      await managed.getWork('book');
      expect(source.workCalls, 2);
    },
  );
  test(
    'expired cache reloads; a disabled provider rejects cached reads until restored',
    () async {
      var now = DateTime.utc(2026, 11, 7);
      var current = true;
      final source = _Source();
      final managed = ManagedProvider(
        source,
        now: () => now,
        isCurrent: () => current,
      );
      await managed.getChapter('one');
      now = now.add(const Duration(minutes: 2));
      await managed.getChapter('one');
      expect(source.chapterCalls, 2);
      current = false;
      await expectLater(managed.getChapter('one'), throwsStateError);
      current = true;
      expect((await managed.getChapter('one'))['assets'], hasLength(2));
      expect(source.chapterCalls, 2);
    },
  );
  test('incomplete payload is never cached as a successful chapter', () async {
    final source = _Source()..invalid = true;
    final managed = ManagedProvider(source);
    await expectLater(managed.getChapter('one'), throwsFormatException);
    source.invalid = false;
    expect((await managed.getChapter('one'))['assets'], hasLength(2));
    expect(source.chapterCalls, 2);
  });
  test(
    'Python schema zero count means unspecified; nonempty assets remain intact',
    () async {
      final source = _Source()..undeclaredCount = true;
      final managed = ManagedProvider(source);
      expect((await managed.getChapter('one'))['assets'], hasLength(2));
      expect((await managed.getChapter('one'))['assets'], hasLength(2));
      expect(source.chapterCalls, 1);
    },
  );
  test(
    'revocation during an in-flight chapter discards its response',
    () async {
      var current = true;
      final source = _Source()..gate = Completer<void>();
      final managed = ManagedProvider(source, isCurrent: () => current);
      final pending = managed.getChapter('one');
      current = false;
      source.gate!.complete();
      await expectLater(pending, throwsStateError);
    },
  );
}
