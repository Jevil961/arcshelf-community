import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:arcshelf/core/crawler/crawler_engine.dart';
import 'package:arcshelf/core/rules/rule_source.dart';
import 'package:arcshelf/core/theme.dart';
import 'package:arcshelf/screens/plugin_discovery_page.dart';
import 'package:arcshelf/services/plugin_discovery.dart';
import 'package:arcshelf/services/plugin_repository.dart';
import 'package:arcshelf/stores/apk_plugin_store.dart';
import 'package:arcshelf/stores/json_plugin_store.dart';
import 'package:arcshelf/stores/plugin_repository_store.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> project() => {
  'full_name': 'example/reader-plugins',
  'default_branch': 'main',
  'stargazers_count': 8,
  'pushed_at': '2026-12-01T10:00:00Z',
  'fork': false,
  'archived': false,
  'private': false,
  'topics': ['arcshelf-plugin'],
};
Map<String, dynamic> rule() => {
  'arcshelf_source': 1,
  'name': '测试小说',
  'base_url': 'https://reader.example.com',
  'content_type': 'novel',
  'search_url': '/search?q={{key}}',
  'search': {'bookList': '.book', 'name': '.title@text', 'bookUrl': 'a@href'},
  'info': {'name': 'h1@text', 'tocUrl': '#toc@href'},
  'toc': {
    'chapterList': '.chapter',
    'chapterName': 'text',
    'chapterUrl': 'href',
  },
  'content': {'content': '#content@text'},
};
Map<String, dynamic> entry({bool apk = false}) => {
  'id': 'reader',
  'kind': apk ? 'apk' : 'json',
  'name': '测试插件',
  'summary': '独立作者发布的阅读插件',
  'description': '说明与使用方法',
  'author': 'Example',
  'license': 'Noncommercial',
  'version_name': '1.0.0',
  'version_code': 1,
  'min_host_build': 81,
  'content_types': ['novel'],
  'screenshots': [],
  if (apk) ...{
    'package_name': 'com.example.reader',
    'repository_url': 'https://raw.githubusercontent.com/example/reader-plugins/main/repository.json',
  } else ...{
    'download_url': 'https://github.com/example/reader-plugins/releases/download/v1/rules.json',
    'file_size': utf8.encode(jsonEncode(rule())).length,
    'file_sha256': sha256.convert(utf8.encode(jsonEncode(rule()))).toString(),
  },
};

class _Http implements HttpClientAdapter {
  final calls = <RequestOptions>[];
  var fail = false;
  var failRaw = false;
  var file = '';
  List<Map<String, dynamic>> projects = [project()];
  Map<String, dynamic> manifest = {
    'market_version': 1,
    'plugins': [entry()],
  };
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body,
    Future<void>? cancel,
  ) async {
    calls.add(options);
    if (failRaw && options.uri.host == 'raw.githubusercontent.com') {
      throw DioException.connectionError(
        requestOptions: options,
        reason: 'CDN TLS unavailable',
      );
    }
    if (fail) {
      throw DioException.connectionError(
        requestOptions: options,
        reason: 'offline',
      );
    }
    final data = options.uri.path == '/search/repositories'
        ? jsonEncode({
            'items': projects,
            'total_count': projects.length,
            'incomplete_results': false,
          })
        : options.uri.path.endsWith('arcshelf-plugin.json')
        ? jsonEncode(manifest)
        : file;
    return ResponseBody.fromString(data, 200);
  }

  @override
  void close({bool force = false}) {}
}

class _Repo extends PluginRepositoryStore {
  var prepares = 0, adds = 0;
  @override
  Future<PluginRepositoryDescriptor> prepare(String input) async {
    prepares++;
    return PluginRepositoryDescriptor(input, {
      'repository_version': 1,
      'name': '作者仓库',
      'homepage': 'https://github.com/example/reader-plugins',
      'key_id': 'example',
      'public_key': base64Encode(List.filled(32, 1)),
      'indexes': {
        'com.arcshelf.community': 'https://raw.githubusercontent.com/example/reader-plugins/main/index.json',
      },
    });
  }

  @override
  Future<PluginRepositoryIndex> inspect(
    PluginRepositoryDescriptor descriptor,
  ) async => PluginRepositoryIndex({
    'plugins': [
      {
        'package_name': 'com.example.reader',
        'version_code': 1,
        'version_name': '1.0.0',
        'signer_sha256': 'a' * 64,
        'apk_sha256': 'b' * 64,
        'apk_size': 100,
        'download_url': 'https://github.com/example/reader-plugins/releases/download/v1/plugin.apk',
        'status': 'ready',
        'descriptor': {
          'api_version': 1,
          'package_name': 'com.example.reader',
          'name': '测试插件',
          'service': 'com.example.reader.ReaderService',
          'min_host_build': 81,
          'sources': [
            {
              'id': 'reader',
              'name': '小说',
              'content_type': 'novel',
              'allowed_hosts': ['reader.example.com'],
              'base_url': 'https://reader.example.com',
              'capabilities': ['work', 'chapter'],
              'discover_views': [],
            },
          ],
        },
      },
    ],
  });
  @override
  Future<void> add(PluginRepositoryDescriptor descriptor) async {
    adds++;
  }
}

class _Catalog extends PluginDiscoveryClient {
  @override
  Future<DiscoveryPageResult> discover({
    int page = 1,
    String sort = 'updated',
    String query = '',
    bool force = false,
  }) async => DiscoveryPageResult(
    [DiscoveredPlugin(DiscoveryProject.fromJson(project()), entry(apk: true))],
    false,
    0,
    false,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    CrawlerEngine.instance.applyJsonPlugins([]);
  });
  test(
    'discovery is lazy, caches metadata and exposes stale offline results',
    () async {
      final http = _Http();
      final client = PluginDiscoveryClient(
        dio: Dio()..httpClientAdapter = http,
      );
      expect(http.calls, isEmpty);
      final first = await client.discover();
      expect(first.plugins.single.name, '测试插件');
      expect(first.stale, isFalse);
      expect(http.calls.length, 2);
      await client.discover();
      expect(http.calls.length, 2);
      http.fail = true;
      expect((await client.discover(force: true)).stale, isTrue);
    },
  );
  test('unrelated or malformed repositories never become installable entries', () async {
    final http = _Http()..projects = [project()..['fork'] = true];
    final client = PluginDiscoveryClient(dio: Dio()..httpClientAdapter = http);
    final result = await client.discover();
    expect(result.plugins, isEmpty);
    expect(result.skipped, 1);
    expect(http.calls.length, 1);
    final p = DiscoveryProject.fromJson(project());
    expect(
      () => DiscoveredPlugin(
        p,
        entry()
          ..['download_url'] =
              'https://github.com/other/plugin/releases/download/v1/rules.json',
      ),
      throwsFormatException,
    );
    expect(
      p.ownsUrl(
        'https://raw.githubusercontent.com/example/reader-plugins/../other/file.json',
      ),
      isFalse,
    );
    expect(
      p.ownsUrl(
        'https://raw.githubusercontent.com/example/reader-plugins/main/%2e%2e/file.json',
      ),
      isFalse,
    );
    expect(
      () => DiscoveredPlugin(
        p,
        entry()..['screenshots'] = ['https://example.com/photo.png'],
      ),
      throwsFormatException,
    );
  });
  test('raw CDN network failure uses the same public GitHub file without credentials', () async {
    final http = _Http()..failRaw = true;
    final client = PluginDiscoveryClient(dio: Dio()..httpClientAdapter = http);
    final result = await client.discover();
    expect(result.plugins.single.project.fullName, 'example/reader-plugins');
    final fallback = http.calls.singleWhere(
      (r) => r.uri.path.contains('/contents/'),
    );
    expect(
      fallback.uri.path,
      '/repos/example/reader-plugins/contents/arcshelf-plugin.json',
    );
    expect(fallback.uri.queryParameters['ref'], 'main');
    expect(fallback.headers['Accept'], 'application/vnd.github.raw+json');
    expect(
      fallback.headers.keys.map((k) => k.toLowerCase()),
      isNot(contains('authorization')),
    );
    expect(
      fallback.headers.keys.map((k) => k.toLowerCase()),
      isNot(contains('cookie')),
    );
  });
  test(
    'JSON download rejects truncation and changed same-length content',
    () async {
      final http = _Http()..file = jsonEncode(rule());
      final client = PluginDiscoveryClient(
        dio: Dio()..httpClientAdapter = http,
      );
      final plugin = DiscoveredPlugin(
        DiscoveryProject.fromJson(project()),
        entry(),
      );
      expect(await client.jsonText(plugin), jsonEncode(rule()));
      http.file = http.file.substring(1);
      await expectLater(client.jsonText(plugin), throwsFormatException);
      http.file = 'x' * plugin.fileSize;
      await expectLater(client.jsonText(plugin), throwsFormatException);
    },
  );
  test('market JSON identity and version survive restart and toggle, without cross-plugin takeover', () async {
    final dir = await Directory.systemTemp.createTemp('arcshelf-market-test');
    addTearDown(() => dir.delete(recursive: true));
    final store = JsonPluginStore(directory: () async => dir);
    await store.start();
    final source = RuleSource.fromJson(rule());
    await store.installMarket(
      [source],
      origin: 'https://example.com/rules.json',
      marketId: 'example/reader-plugins#reader',
      marketVersion: 2,
      marketHash: 'a' * 64,
    );
    await store.setEnabled(source.id, false);
    final restored = JsonPluginStore(directory: () async => dir);
    await restored.start();
    expect(restored.records.single.marketVersion, 2);
    expect(restored.records.single.enabled, isFalse);
    await expectLater(
      restored.installMarket(
        [source],
        origin: 'https://example.com/rules.json',
        marketId: 'other/project#reader',
        marketVersion: 3,
        marketHash: 'a' * 64,
      ),
      throwsFormatException,
    );
    await expectLater(
      restored.installMarket(
        [source],
        origin: 'https://example.com/rules.json',
        marketId: 'example/reader-plugins#reader',
        marketVersion: 1,
        marketHash: 'a' * 64,
      ),
      throwsFormatException,
    );
    await expectLater(
      restored.installMarket(
        [source],
        origin: 'https://example.com/rules.json',
        marketId: 'example/reader-plugins#reader',
        marketVersion: 2,
        marketHash: 'b' * 64,
      ),
      throwsFormatException,
    );
    expect(restored.records.single.marketHash, 'a' * 64);
    await restored.removeMarket('example/reader-plugins#reader');
    expect(restored.records, isEmpty);
  });
  testWidgets(
    'browse and APK install cancellation never subscribe, including large font layouts',
    (tester) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final repos = _Repo();
      final apk = ApkPluginStore.forTesting(
        hostPackage: 'com.arcshelf.community',
        repositoryStore: repos,
      );
      final json = JsonPluginStore();
      await tester.pumpWidget(
        MaterialApp(
          theme: ArcShelfTheme.light,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.5)),
            child: child!,
          ),
          home: PluginDiscoveryPage(
            client: _Catalog(),
            apkStore: apk,
            jsonStore: json,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(repos.prepares, 0);
      expect(repos.adds, 0);
      await tester.ensureVisible(find.text('测试插件'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('测试插件'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('下载安装'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('下载安装'));
      // The initiating page keeps its progress spinner while consent is open.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(repos.prepares, 1);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(repos.adds, 0);
      expect(find.byType(PluginDiscoveryDetailPage), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
