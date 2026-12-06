import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'package:arcshelf/core/crawler/base_provider.dart';
import 'package:arcshelf/core/crawler/provider_runtime.dart';
import 'package:arcshelf/core/session.dart';
import 'package:arcshelf/core/theme.dart';
import 'package:arcshelf/models/models.dart';
import 'package:arcshelf/screens/bookshelf_page.dart';
import 'package:arcshelf/screens/storage_management_page.dart';
import 'package:arcshelf/services/browsing_cache_service.dart';
import 'package:arcshelf/services/content_cache_manager.dart';
import 'package:arcshelf/services/local_bookshelf.dart';
import 'package:arcshelf/services/plugin_discovery.dart';
import 'package:arcshelf/services/reading_progress_cache.dart';
import 'package:arcshelf/stores/bookshelf_store.dart';
import 'package:arcshelf/stores/content_store.dart';
import 'package:file/file.dart' as files;
import 'package:file/memory.dart';
import 'package:flutter/material.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Files implements FileSystem {
  _Files(this.fs);
  final MemoryFileSystem fs;
  @override
  Future<files.File> createFile(String name) async {
    final file = fs.file('/images/$name');
    await file.parent.create(recursive: true);
    return file;
  }
}

ContentCacheManager manager(MemoryFileSystem fs) =>
    ContentCacheManager.forTesting(
      Config(
        'cleanup-test',
        fileSystem: _Files(fs),
        repo: JsonCacheInfoRepository.withFile(fs.file('/cache-index.json')),
      ),
    );

class _Source extends BaseProvider {
  @override
  Future<Map<String, dynamic>> getWork(String workId) async =>
      workDict(workId: workId, title: '测试');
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
  _Source()
    : super(
        const SourceDefinition(
          id: 'test',
          name: '测试',
          contentType: 'novel',
          adapterType: 'json_rule',
          capabilities: [],
          discoverViews: [],
        ),
      );
  int calls = 0;
  Completer<void>? gate;
  @override
  Future<Map<String, dynamic>> getChapter(String id) async {
    calls++;
    await gate?.future;
    return novelPayload(id, '完整正文');
  }
}

class _CacheUi extends BrowsingCacheService {
  _CacheUi()
    : super(
        images: ContentCacheManager.forTesting(
          Config(
            'fixture',
            repo: NonStoringObjectProvider(),
            fileSystem: _Files(MemoryFileSystem()),
          ),
        ),
      );
  int clears = 0;
  bool fail = false;
  @override
  Future<BrowsingCacheUsage> inspect() async => BrowsingCacheUsage(
    imageBytes: clears == 0 ? 1024 : 0,
    imageFiles: clears == 0 ? 1 : 0,
    pageBytes: 0,
    pageEntries: 0,
  );
  @override
  Future<CacheClearResult> clear({
    required bool clearImages,
    required bool clearPages,
  }) async {
    clears++;
    return fail
        ? const CacheClearResult([], ['图片缓存'])
        : const CacheClearResult(['图片缓存'], []);
  }
}

class _ShelfUi extends BookshelfStore {
  List<Bookmark> rows = const [
    Bookmark(source: 'local', workId: '1', title: '图书1'),
    Bookmark(source: 'local', workId: '2', title: '图书2'),
  ];
  @override
  List<Bookmark> get recent => rows;
  @override
  bool get loading => false;
  @override
  Future<void> refresh() async {}
  @override
  Future<void> removeRecent(String source, String workId) async {
    rows = rows.where((r) => r.source != source || r.workId != workId).toList();
    notifyListeners();
  }

  @override
  Future<void> clearRecent() async {
    rows = [];
    notifyListeners();
  }
}

class _SessionUi extends AppSession {
  @override
  List<String> get searchHistory => const [];
}

class _MarketHttp implements HttpClientAdapter {
  final gate = Completer<void>();
  final started = Completer<void>();
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body,
    Future<void>? cancel,
  ) async {
    started.complete();
    await gate.future;
    return ResponseBody.fromString(
      jsonEncode({'items': [], 'total_count': 0}),
      200,
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('deleting one footprint retains favorites and exact reading position, and stale saves cannot restore it', () async {
    final at = DateTime.now().subtract(const Duration(minutes: 1));
    final row = {
      'source': 'local',
      'work_id': 'book',
      'title': '本地图书',
      'last_read_at': at.toIso8601String(),
    };
    await LocalBookshelf.save(row);
    await LocalBookshelf.save(row, recent: true, touch: false);
    await LocalBookshelf.save({
      'source': 'local',
      'work_id': 'other',
      'title': '另一本',
    }, recent: true);
    await ReadingProgressCache.write(
      ReadingProgress(
        source: 'local',
        workId: 'book',
        chapterId: '20',
        pageIndex: 2,
        updatedAt: at,
      ),
    );
    final shelf = BookshelfStore();
    addTearDown(shelf.dispose);
    await shelf.refresh();
    await shelf.removeRecent('local', 'book');
    expect(shelf.recent.map((r) => r.workId), ['other']);
    expect((await LocalBookshelf.list()).single.workId, 'book');
    expect((await ReadingProgressCache.read('local', 'book'))!.pageIndex, 2);
    expect(await LocalBookshelf.isRecentVisible('local', 'book', at), isFalse);
    await LocalBookshelf.save(row, recent: true, touch: false);
    await shelf.refresh();
    expect(shelf.recent.map((r) => r.workId), ['other']);
    expect(
      (await SharedPreferences.getInstance())
          .getKeys()
          .where((k) => k.startsWith('preview_recent_'))
          .length,
      1,
    );
    final newer = {
      ...row,
      'last_read_at': DateTime.now()
          .add(const Duration(seconds: 1))
          .toIso8601String(),
    };
    await LocalBookshelf.save(newer, recent: true, touch: false);
    expect((await LocalBookshelf.list(recent: true)).length, 2);
  });

  test('clear all footprints is durable and does not touch unrelated preferences or progress', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('pref_source_comic', 'chosen');
    await prefs.setString('user_plugin_config', 'keep');
    final at = DateTime.now().subtract(const Duration(minutes: 2));
    for (final id in ['1', '2']) {
      await LocalBookshelf.save({
        'source': 'local',
        'work_id': id,
        'title': id,
      }, recent: true);
      await ReadingProgressCache.write(
        ReadingProgress(
          source: 'local',
          workId: id,
          chapterId: '20',
          pageIndex: 2,
          updatedAt: at,
        ),
      );
    }
    await LocalBookshelf.clearRecent();
    expect(await LocalBookshelf.list(recent: true), isEmpty);
    expect(
      prefs.getKeys().any((k) => k.startsWith('preview_recent_')),
      isFalse,
    );
    expect((await ReadingProgressCache.read('local', '1'))!.chapterId, '20');
    expect(prefs.getString('user_plugin_config'), 'keep');
    expect(prefs.getString('pref_source_comic'), 'chosen');
    await LocalBookshelf.save(
      {
        'source': 'local',
        'work_id': '1',
        'title': 'old',
        'last_read_at': at.toIso8601String(),
      },
      recent: true,
      touch: false,
    );
    expect(await LocalBookshelf.list(recent: true), isEmpty);
  });

  test('real image cache files and market metadata are removed while book files and trust floors survive', () async {
    final fs = MemoryFileSystem();
    fs.directory('/books/offline').createSync(recursive: true);
    fs.file('/books/offline/page.jpg').writeAsStringSync('downloaded chapter');
    final images = manager(fs);
    addTearDown(images.dispose);
    await images.putFile(
      'https://example.com/cover.png',
      utf8.encode('cached image'),
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      '${PluginDiscoveryClient.cachePrefix}fixture',
      'public metadata',
    );
    await prefs.setString('apk_repo_trust', 'signed cache and sequence');
    await prefs.setString('reading_progress_v2_fixture', 'chapter 20 page 2');
    final service = BrowsingCacheService(
      images: images,
      content: ContentStore(),
    );
    final before = await service.inspect();
    expect(before.imageBytes, 12);
    expect(before.pageBytes, 15);
    final result = await service.clear(clearImages: true, clearPages: true);
    expect(result.succeeded, isTrue);
    final after = await service.inspect();
    expect(after.knownBytes, 0);
    expect(
      await images.getFileFromCache('https://example.com/cover.png'),
      isNull,
    );
    expect(
      fs.file('/books/offline/page.jpg').readAsStringSync(),
      'downloaded chapter',
    );
    expect(prefs.getString('apk_repo_trust'), 'signed cache and sequence');
    expect(prefs.getString('reading_progress_v2_fixture'), 'chapter 20 page 2');
  });

  test('a chapter request already in flight cannot refill a cleared browsing cache', () async {
    final source = _Source()..gate = Completer<void>();
    final provider = ManagedProvider(source);
    final pending = provider.getChapter('20');
    await Future<void>.delayed(Duration.zero);
    ManagedProvider.clearBrowsingCache();
    source.gate!.complete();
    await pending;
    await provider.getChapter('20');
    expect(source.calls, 2);
    await provider.getChapter('20');
    expect(source.calls, 2);
  });

  test('market response started before cleanup cannot restore deleted disk metadata', () async {
    final http = _MarketHttp();
    final client = PluginDiscoveryClient(dio: Dio()..httpClientAdapter = http);
    final pending = client.discover();
    await http.started.future;
    await PluginDiscoveryClient.clearMetadataCache();
    http.gate.complete();
    await pending;
    final prefs = await SharedPreferences.getInstance();
    expect(
      prefs.getKeys().where(
        (k) => k.startsWith(PluginDiscoveryClient.cachePrefix),
      ),
      isEmpty,
    );
  });

  testWidgets(
    'history cancellation preserves the page; delete and clear update the actual list at large font',
    (tester) async {
      final shelf = _ShelfUi();
      addTearDown(shelf.dispose);
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        ChangeNotifierProvider<BookshelfStore>.value(
          value: shelf,
          child: MaterialApp(
            theme: ArcShelfTheme.light,
            builder: (c, child) => MediaQuery(
              data: MediaQuery.of(c)
                  .copyWith(textScaler: const TextScaler.linear(1.5)),
              child: child!,
            ),
            home: const BookshelfPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byTooltip('删除阅读足迹').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('删除阅读足迹').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(shelf.recent.length, 2);
      await tester.tap(find.byTooltip('删除阅读足迹').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      expect(shelf.recent.length, 1);
      await tester.tap(find.byTooltip('清空阅读足迹'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('清空'));
      await tester.pumpAndSettle();
      expect(shelf.recent, isEmpty);
      expect(find.byType(BookshelfPage), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'cache cleanup cancellation is harmless and a cleanup failure stays visible',
    (tester) async {
      final session = _SessionUi();
      final service = _CacheUi()..fail = true;
      addTearDown(service.images.dispose);
      await tester.pumpWidget(
        ChangeNotifierProvider<AppSession>.value(
          value: session,
          child: MaterialApp(
            theme: ArcShelfTheme.light,
            home: StorageManagementPage(service: service),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('清理所选缓存'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('清理所选缓存'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(service.clears, 0);
      await tester.tap(find.text('清理所选缓存'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('清理'));
      await tester.pumpAndSettle();
      expect(service.clears, 1);
      expect(find.text('图片缓存清理未完成，请重试'), findsOneWidget);
      expect(find.byType(StorageManagementPage), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
