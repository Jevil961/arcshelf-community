import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:arcshelf/core/crawler/base_provider.dart';
import 'package:arcshelf/core/crawler/crawler_engine.dart';
import 'package:arcshelf/core/rules/json_rule_provider.dart';
import 'package:arcshelf/core/rules/rule_evaluator.dart';
import 'package:arcshelf/core/rules/rule_source.dart';
import 'package:arcshelf/models/models.dart';
import 'package:arcshelf/services/reading_progress_cache.dart';
import 'package:arcshelf/stores/json_plugin_store.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> source({bool comic = false}) => {
  'arcshelf_source': 1,
  'name': '自选来源',
  'base_url': 'https://reader.example.com',
  'content_type': comic ? 'comic' : 'novel',
  'search_url': '/search?q={{key}}&page={{page}}',
  'search': {
    'bookList': '.book',
    'name': '.name@text',
    'bookUrl': 'a@href',
    'coverUrl': 'img@src',
  },
  'info': {'name': 'h1@text', 'tocUrl': '#toc@href'},
  'toc': {
    'chapterList': '.chapter',
    'chapterName': 'text',
    'chapterUrl': 'href',
    'nextTocUrl': '#next@href',
  },
  'content': {
    'content': comic ? '.pages img@src' : '#content@html',
    'nextContentUrl': '#next@href',
  },
};

class Pages implements HttpClientAdapter {
  Pages(this.pages);
  final Map<String, Object> pages;
  final calls = <RequestOptions>[];
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body,
    Future<void>? cancel,
  ) async {
    calls.add(options);
    final value = pages[options.uri.path];
    if (value is Exception) throw value;
    return ResponseBody.fromString(
      value?.toString() ?? '',
      value == null ? 404 : 200,
      headers: {
        Headers.contentTypeHeader: ['text/plain; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    JsonRuleProvider.authorization = (_) => true;
    CrawlerEngine.instance.applyJsonPlugins([]);
    CrawlerEngine.instance.applyApkPlugins([]);
  });

  test('fresh registry has no source and no site-specific adapter', () {
    expect(CrawlerEngine.instance.listSources(), isEmpty);
    expect(CrawlerEngine.instance.providerFor('anything'), isNull);
  });
  test('normalizes ArcShelf, Legado 3 and flat YiCiYuan without executing a script', () {
    final own = RuleSource.fromJson(source());
    final legado = RuleSource.fromJson({
      'bookSourceName': '阅读格式',
      'bookSourceUrl': 'https://reader.example.com',
      'bookSourceType': 0,
      'searchUrl': '/?q={{key}}',
      'ruleSearch': {
        'bookList': '.book',
        'name': '.name@text',
        'bookUrl': 'a@href',
      },
      'ruleToc': {
        'chapterList': '.chapter',
        'chapterName': 'text',
        'chapterUrl': 'href',
      },
      'ruleContent': {'content': '#content@text'},
    });
    final flat = RuleSource.fromJson({
      'bookSourceName': '漫画格式',
      'bookSourceUrl': 'https://comic.example.com',
      'bookSourceType': '漫画/图片',
      'ruleChapterList': '.chapter',
      'ruleChapterName': 'text',
      'ruleChapterUrl': 'href',
      'ruleBookContent': 'img@src',
    });
    expect([
      own.compatible,
      legado.compatible,
      flat.compatible,
    ], everyElement(isTrue));
    expect(legado.type, 'novel');
    expect(flat.type, 'comic');
    expect(flat.toc['chapterUrl'], 'href');
    expect(own.id, RuleSource.fromJson({...source(), 'name': '更名'}).id);
    expect(
      own.digest,
      isNot(RuleSource.fromJson({...source(), 'name': '更名'}).digest),
    );
  });
  test('unsupported Java, WebView and external libraries report compatibility issues', () {
    for (final code in [
      'java.ajax("https://example.com")',
      'Packages.java.io.File',
      'source.get("cookie")',
      'java.webView()',
    ]) {
      final rule = RuleSource.fromJson({
        ...source(),
        'content': {'content': '@js:$code'},
      });
      expect(rule.compatible, false, reason: code);
      expect(rule.issues, isNotEmpty);
    }
    expect(
      RuleSource.fromJson({...source(), 'jsLib': 'https://example.com/lib.js'})
          .compatible,
      false,
    );
  });
  for (final url in [
    'http://127.0.0.1',
    'https://localhost',
    'https://box.local',
    'file:///sdcard/book',
    'https://user:pass@example.com',
    'https://example.com:8443',
    'https://0x7f000001',
  ]) {
    test('refuses non-public source URL $url', () {
      expect(
        () => RuleSource.fromJson({...source(), 'base_url': url}),
        throwsFormatException,
      );
    });
  }
  test(
    'source credentials and request header injection cannot be imported',
    () {
      for (final key in [
        'Cookie',
        'Authorization',
        'Proxy-Authorization',
        'Host',
        'X-Api-Key',
      ]) {
        expect(
          () => RuleSource.fromJson({
            ...source(),
            'headers': {key: 'private'},
          }),
          throwsFormatException,
        );
      }
    },
  );
  test('CSS chains, XPath attributes and JSONPath arrays retain all selected entries', () async {
    const evaluator = RuleEvaluator();
    const doc =
        '<ul><li><a href="/1">一</a></li><li><a href="/2">二</a></li></ul>';
    expect(await evaluator.text(doc, 'ul@li@a@text'), '一\n二');
    expect(await evaluator.text(doc, '//a/@href'), '/1\n/2');
    expect(await evaluator.text(doc, '//a/text()'), '一\n二');
    expect(await evaluator.text(doc, '.missing@text||a@text'), '一\n二');
    expect(await evaluator.text(doc, 'a.0@href&&a.-1@href'), '/1\n/2');
    expect(
      await evaluator.list({
        'data': [
          {'id': 1},
          {'id': 2},
        ],
      }, r'$.data'),
      [
        {'id': 1},
        {'id': 2},
      ],
    );
    expect(
      await evaluator.text({
        'data': {'title': '完整'},
      }, r'$.data.title'),
      '完整',
    );
  });
  test('URL templates encode only the search keyword', () async {
    expect(
      await const RuleEvaluator(
        key: '你好 &?/',
        page: 3,
      ).template('/?q={{key}}&page={{page}}', encodeKey: true),
      '/?q=${Uri.encodeQueryComponent('你好 &?/')}&page=3',
    );
  });

  JsonRuleProvider provider(Map<String, dynamic> rule, Pages transport) {
    final result = JsonRuleProvider(RuleSource.fromJson(rule).definition());
    result.http.httpClientAdapter = transport;
    return result;
  }

  test(
    'search resolves relative IDs and upgrades mixed cover links to HTTPS',
    () async {
      final pages = Pages({
        '/search': '<article class="book"><a href="/work/1"><b class="name">完整故事</b></a><img src="http://cdn.example.com/cover.jpg"></article>',
      });
      final result = await provider(source(), pages).search('完整');
      expect(result.single['title'], '完整故事');
      expect(result.single['cover'], 'https://cdn.example.com/cover.jpg');
      expect(pages.calls.single.uri.queryParameters['q'], '完整');
    },
  );
  test('GET and form POST preserve the submitted query', () async {
    final pages = Pages({
      '/post': '<article class="book"><a href="/1"><i class="name">一</i></a></article>',
    });
    final rule = {
      ...source(),
      'search_url': '/post,{"method":"POST","body":"q={{key}}&page={{page}}"}',
    };
    expect(await provider(rule, pages).search('甲&乙'), hasLength(1));
    expect(pages.calls.single.method, 'POST');
    expect(
      pages.calls.single.data,
      'q=${Uri.encodeQueryComponent('甲&乙')}&page=1',
    );
  });
  test('directory pagination follows every page, keeps stable chapter IDs and deduplicates overlap', () async {
    final pages = Pages({
      '/work': '<h1>完整故事</h1><a id="toc" href="/toc1">目录</a>',
      '/toc1': '<a class="chapter" href="/c1">第一章</a><a id="next" href="/toc2">下页</a>',
      '/toc2': '<a class="chapter" href="/c1">第一章</a><a class="chapter" href="/c2">第二章</a>',
    });
    final result = await provider(source(), pages).getWork('/work');
    expect(result['chapter_count'], 2);
    expect((result['chapters'] as List).map((c) => c['chapter_id']), [
      'https://reader.example.com/c1',
      'https://reader.example.com/c2',
    ]);
  });
  test('novel pagination includes the last paragraph and stops at the next known chapter', () async {
    final pages = Pages({
      '/work': '<h1>故事</h1><a class="chapter" href="/c1">第一章</a><a class="chapter" href="/c2">第二章</a>',
      '/c1':
          '<div id="content"><p>开头</p></div><a id="next" href="/c1-2">下页</a>',
      '/c1-2':
          '<div id="content"><p>完整结尾</p></div><a id="next" href="/c2">下一章</a>',
    });
    final p = provider(source(), pages);
    await p.getWork('/work');
    expect((await p.getChapter('/c1'))['text'], '开头\n\n完整结尾');
    expect(pages.calls.where((r) => r.uri.path == '/c2'), isEmpty);
  });
  test(
    'reversed chapter selectors reorder the complete paged directory',
    () async {
      final pages = Pages({
        '/work': '<h1>故事</h1><a class="chapter" href="/3">第三章</a><a id="next" href="/toc2">下页</a>',
        '/toc2': '<a class="chapter" href="/2">第二章</a><a class="chapter" href="/1">第一章</a>',
      });
      final raw = source();
      raw['toc'] = {...raw['toc'] as Map, 'chapterList': '-.chapter'};
      final result = await provider(raw, pages).getWork('/work');
      expect((result['chapters'] as List).map((c) => c['title']), [
        '第一章',
        '第二章',
        '第三章',
      ]);
      expect((result['chapters'] as List).map((c) => c['index']), [0, 1, 2]);
    },
  );
  test(
    'missing, looping or failed novel pages fail the complete chapter',
    () async {
      for (final tail in [
        null,
        '<div id="content"></div>',
        '<div id="content">重复</div><a id="next" href="/c1">循环</a>',
      ]) {
        final pages = Pages({
          '/c1': '<div id="content">前半段</div><a id="next" href="/tail">下页</a>',
          if (tail != null) '/tail': tail,
        });
        await expectLater(
          provider(source(), pages).getChapter('/c1'),
          throwsA(anything),
        );
      }
    },
  );
  test('comic pagination preserves image order and refuses an empty intermediate page', () async {
    final pages = Pages({
      '/c1': '<div class="pages"><img src="/1.jpg"><img src="/2.jpg"></div><a id="next" href="/tail">下页</a>',
      '/tail': '<div class="pages"><img src="/3.jpg"></div>',
    });
    final result = await provider(source(comic: true), pages).getChapter('/c1');
    expect((result['assets'] as List).map((a) => Uri.parse(a['url']).path), [
      '/1.jpg',
      '/2.jpg',
      '/3.jpg',
    ]);
    pages.pages['/tail'] = '<html>验证页面</html>';
    await expectLater(
      provider(source(comic: true), pages).getChapter('/c1'),
      throwsFormatException,
    );
  });
  test(
    'a removed or replaced source cannot finish a queued content request',
    () async {
      final rule = RuleSource.fromJson(source());
      final engine = CrawlerEngine.instance;
      engine.applyJsonPlugins([rule.definition()]);
      final held = engine.providerFor(rule.id)!;
      engine.applyJsonPlugins([]);
      await expectLater(held.search('一'), throwsStateError);
    },
  );

  group('device JSON registry', () {
    late Directory root;
    late JsonPluginStore store;
    setUp(() async {
      root = await Directory.systemTemp.createTemp('arcshelf-json-test-');
      store = JsonPluginStore(directory: () async => root);
      await store.start();
    });
    tearDown(() async {
      store.dispose();
      await root.delete(recursive: true);
      CrawlerEngine.instance.applyJsonPlugins([]);
    });
    test(
      'preview reports duplicate and unsupported entries before installation',
      () async {
        final items = await store.inspectText(
          jsonEncode([
            source(),
            source(),
            {'invalid': true},
          ]),
        );
        expect(items.map((e) => e.compatible), [true, false, false]);
        expect(store.records, isEmpty);
      },
    );
    test('reads rule JSON embedded in the shared page pre element', () async {
      final candidates = await store.inspectText(
        '<html><pre>${jsonEncode(source())}</pre></html>',
      );
      expect(candidates.single.compatible, true);
    });
    test('install, update, disable and remove preserve reading progress and the other APK adapter', () async {
      const apk = SourceDefinition(
        id: 'apk_fixture',
        name: 'APK',
        contentType: 'novel',
        adapterType: 'android_plugin',
        capabilities: [],
        discoverViews: [],
      );
      CrawlerEngine.instance.applyApkPlugins([apk]);
      final rule = RuleSource.fromJson(source());
      await ReadingProgressCache.write(
        ReadingProgress(
          source: rule.id,
          workId: 'work',
          chapterId: 'c20',
          pageIndex: 2,
        ),
      );
      await store.install([rule]);
      expect(CrawlerEngine.instance.providerFor(rule.id), isNotNull);
      final old = CrawlerEngine.instance.providerFor(rule.id)!;
      await store.install([
        RuleSource.fromJson({...source(), 'name': '来源更新'}),
      ]);
      await expectLater(old.search('一'), throwsStateError);
      await store.setEnabled(rule.id, false);
      expect(CrawlerEngine.instance.providerFor(rule.id), isNull);
      expect(CrawlerEngine.instance.providerFor(apk.id), isNotNull);
      final reloaded = JsonPluginStore(directory: () async => root);
      await reloaded.start();
      expect(reloaded.records.single.enabled, false);
      reloaded.dispose();
      await store.remove(rule.id);
      final progress = await ReadingProgressCache.read(rule.id, 'work');
      expect(progress!.chapterId, 'c20');
      expect(progress.pageIndex, 2);
    });
    test(
      'an atomic write failure keeps the current in-memory source selection',
      () async {
        final rule = RuleSource.fromJson(source());
        await store.install([rule]);
        final pending = Directory(
          '${root.path}/json-plugins/registry.json.pending',
        );
        await pending.create();
        await expectLater(
          store.setEnabled(rule.id, false),
          throwsA(isA<FileSystemException>()),
        );
        expect(store.records.single.enabled, true);
        expect(CrawlerEngine.instance.providerFor(rule.id), isNotNull);
      },
    );
  });
}
