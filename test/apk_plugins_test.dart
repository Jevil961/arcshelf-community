import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:arcshelf/core/crawler/base_provider.dart';
import 'package:arcshelf/core/crawler/crawler_engine.dart';
import 'package:arcshelf/core/crawler/provider_runtime.dart';
import 'package:arcshelf/core/crawler/providers/android_plugin_provider.dart';
import 'package:arcshelf/screens/apk_plugin_market_page.dart';
import 'package:arcshelf/services/apk_plugin_manifest.dart';
import 'package:arcshelf/stores/apk_plugin_store.dart';
import 'package:arcshelf/stores/plugin_repository_store.dart';
import 'package:arcshelf/services/plugin_repository.dart';
import 'package:cryptography/cryptography.dart';
import 'package:crypto/crypto.dart' as hashes;
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> descriptor() => {
  'api_version': 1,
  'package_name': 'com.example.comics',
  'service': 'com.example.comics.SourceService',
  'name': '独立漫画插件',
  'author': '测试作者',
  'description': '漫画和小说的独立 APK 插件',
  'min_host_build': 65,
  'sources': [
    {
      'id': 'comics',
      'name': '测试漫画来源',
      'content_type': 'comic',
      'base_url': 'https://example.com',
      'allowed_hosts': ['example.com'],
      'capabilities': ['search', 'discover', 'work', 'chapter'],
      'discover_views': ['updates'],
    },
  ],
};
Map<String, dynamic> installedJson({int version = 1, String? digest}) => {
  'package_name': 'com.example.comics',
  'version_code': version,
  'version_name': '1.0.$version',
  'signer_sha256': 'a' * 64,
  'apk_sha256': digest ?? 'b' * 64,
  'apk_size': 4096,
  'path': '/cache/plugin.apk',
  'descriptor': descriptor(),
};
Map<String, dynamic> marketEntry({
  int version = 1,
  String status = 'ready',
  String? digest,
}) => {
  ...installedJson(version: version, digest: digest)..remove('path'),
  'download_url': 'https://example.com/plugin.apk',
  'status': status,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('arcshelf/source_plugins');
  late SimpleKeyPair key;
  late Map<String, String> keys;
  late ApkPluginStore store;
  var nativeInstalled = <Map<String, dynamic>>[];
  var executeData = <String, dynamic>{};
  Completer<void>? delay;
  late Map<String, dynamic> currentIndex;
  late Map<String, dynamic> repositoryDescriptor;
  late PluginRepositoryStore repositories;
  Future<Map<String, dynamic>> envelope(
    int sequence, {
    String status = 'ready',
    int version = 1,
    String? digest,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final json = <String, dynamic>{
      'repository_version': 1,
      'sequence': sequence,
      'host_package': 'com.arcshelf.community',
      'issued_at': now - 60,
      'expires_at': now + 86400,
      'plugins': [
        marketEntry(status: status, version: version, digest: digest),
      ],
      'key_id': 'test',
      'signature_alg': 'ed25519',
    };
    final signature = await Ed25519().sign(
      PluginRepositoryIndex(json).signingBytes(),
      keyPair: key,
    );
    return {...json, 'signature': base64Encode(signature.bytes)};
  }

  Future<void> accept(Map<String, dynamic> json) async {
    currentIndex = json;
    if (repositories.repositories.isEmpty) {
      final prepared = await repositories.prepare(
        'https://example.com/repository.json',
      );
      await repositories.add(prepared);
    } else {
      await repositories.refresh(force: true);
      final error = repositories.repositories.single.error;
      if (error != null) throw FormatException(error);
    }
    await store.scan();
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    key = await Ed25519().newKeyPair();
    keys = {'test': base64Encode((await key.extractPublicKey()).bytes)};
    repositoryDescriptor = {
      'repository_version': 1,
      'name': 'Synthetic test repository',
      'homepage': 'https://example.com',
      'key_id': 'test',
      'public_key': keys['test'],
      'indexes': {'com.arcshelf.community': 'https://example.com/index.json'},
    };
    repositories = PluginRepositoryStore(
      dio: Dio()
        ..httpClientAdapter = _RepositoryAdapter(
          () => repositoryDescriptor,
          () => currentIndex,
        ),
    )..hostPackage = 'com.arcshelf.community';
    store = ApkPluginStore.forTesting(
      hostPackage: 'com.arcshelf.community',
      repositoryStore: repositories,
    );
    nativeInstalled = [];
    executeData = {};
    delay = null;

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'scan') return nativeInstalled;
          if (call.method == 'execute') {
            if (delay != null) await delay!.future;
            return jsonEncode({'ok': true, 'data': executeData});
          }
          if (call.method == 'uninstall') return true;
          if (call.method == 'activate') {
            for (final p in nativeInstalled) {
              p['stopped'] = false;
            }
            return true;
          }
          return null;
        });
  });
  tearDown(() {
    CrawlerEngine.instance.applyApkPlugins([]);
    AndroidPluginProvider.authorization = null;
    store.dispose();

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test(
    'APK repository verifies domain, channel, hashes, sequence and expiry',
    () async {
      final json = await envelope(1);
      expect(
        await PluginRepositoryIndex(json).verify(
          PluginRepositoryDescriptor(
            'https://example.com/repository.json',
            repositoryDescriptor,
          ),
          'com.arcshelf.community',
        ),
        isTrue,
      );
      expect(
        await PluginRepositoryIndex(json).verify(
          PluginRepositoryDescriptor(
            'https://example.com/repository.json',
            repositoryDescriptor,
          ),
          'com.example.otherhost',
        ),
        isFalse,
      );
      expect(
        await PluginRepositoryIndex(json).verify(
          PluginRepositoryDescriptor(
            'https://example.com/repository.json',
            repositoryDescriptor,
          ),
          'com.arcshelf.community',
          floor: 2,
        ),
        isFalse,
      );
      final tampered = jsonDecode(jsonEncode(json)) as Map<String, dynamic>;
      (tampered['plugins'] as List).first['apk_sha256'] = 'c' * 64;
      expect(
        await PluginRepositoryIndex(tampered).verify(
          PluginRepositoryDescriptor(
            'https://example.com/repository.json',
            repositoryDescriptor,
          ),
          'com.arcshelf.community',
        ),
        isFalse,
      );
      expect(
        await PluginRepositoryIndex({...json, 'expires_at': 1}).verify(
          PluginRepositoryDescriptor(
            'https://example.com/repository.json',
            repositoryDescriptor,
          ),
          'com.arcshelf.community',
        ),
        isFalse,
      );
    },
  );
  test('source namespace survives plugin version and domain changes', () {
    final first = InstalledApkPlugin.fromJson(installedJson());
    final secondJson = installedJson(version: 2);
    final source =
        ((secondJson['descriptor'] as Map)['sources'] as List).first as Map;
    source['base_url'] = 'https://new.example.com';
    final second = InstalledApkPlugin.fromJson(secondJson);
    expect(first.definitions().single.id, second.definitions().single.id);
    expect(first.definitions().single.id, startsWith('apk_'));
  });
  test('APK icons are bounded PNG data covered by a content hash', () {
    final bytes = File('test/fixtures/plugin_icon.png').readAsBytesSync();
    final json = {
      ...installedJson(),
      'icon_base64': base64Encode(bytes),
      'icon_sha256': hashes.sha256.convert(bytes).toString(),
    };
    expect(InstalledApkPlugin.fromJson(json).icon, bytes);
    expect(InstalledApkPlugin.fromJson(installedJson()).icon, isNull);
    expect(
      () => InstalledApkPlugin.fromJson({...json, 'icon_sha256': 'f' * 64}),
      throwsFormatException,
    );
    expect(
      () => InstalledApkPlugin.fromJson({...json, 'icon_base64': 'A' * 44000}),
      throwsFormatException,
    );
    expect(
      () => ApkPluginDescriptor({
        ...descriptor(),
        'icon': 'https://example.com/logo.png',
      }),
      throwsFormatException,
    );
    final huge = bytes.toList();
    huge[16] = 1;
    expect(
      () => pluginIconBytes({
        'icon_base64': base64Encode(huge),
        'icon_sha256': hashes.sha256.convert(huge).toString(),
      }),
      throwsFormatException,
    );
  });
  test(
    'descriptor refuses private origins, unsupported API and duplicate IDs',
    () {
      final bad = descriptor();
      ((bad['sources'] as List).first as Map)['base_url'] = 'http://127.0.0.1';
      expect(() => ApkPluginDescriptor(bad), throwsFormatException);
      expect(
        () => ApkPluginDescriptor({...descriptor(), 'api_version': 2}),
        throwsFormatException,
      );
      final duplicate = descriptor();
      (duplicate['sources'] as List).add((duplicate['sources'] as List).first);
      expect(() => ApkPluginDescriptor(duplicate), throwsFormatException);
    },
  );
  test('system installed trusted APK enables a provider; disable/uninstall preserves trust and namespace', () async {
    await accept(await envelope(2));
    nativeInstalled = [installedJson()];
    await store.scan();
    final plugin = store.installed.single;
    final id = plugin.definitions().single.id;
    expect(store.trusted(plugin), isTrue);
    expect(CrawlerEngine.instance.providerFor(id), isNotNull);
    final provider = CrawlerEngine.instance.providerFor(id);
    await store.scan();
    expect(identical(provider, CrawlerEngine.instance.providerFor(id)), isTrue);
    await store.setEnabled(plugin.package, false);
    expect(CrawlerEngine.instance.providerFor(id), isNull);
    await store.setEnabled(plugin.package, true);
    expect(CrawlerEngine.instance.providerFor(id), isNotNull);
    await store.uninstall(plugin.package);
    await store.scan();
    expect(
      CrawlerEngine.instance.providerFor(id),
      isNotNull,
      reason: 'cancelled Android uninstall must not remove the provider',
    );
    nativeInstalled = [];
    await store.scan();
    expect(CrawlerEngine.instance.providerFor(id), isNull);
    nativeInstalled = [installedJson()];
    await store.scan();
    expect(store.trusted(store.installed.single), isTrue);
  });
  test('revocation wins over local trust, old repository replay', () async {
    final old = await envelope(3);
    await accept(old);
    nativeInstalled = [installedJson()];
    await store.scan();
    final plugin = store.installed.single;
    final id = plugin.definitions().single.id;
    expect(CrawlerEngine.instance.providerFor(id), isNotNull);
    await accept(await envelope(4, status: 'revoked'));
    expect(CrawlerEngine.instance.providerFor(id), isNull);
    await expectLater(store.trustLocal(plugin), throwsStateError);
    await expectLater(accept(old), throwsFormatException);
  });
  test(
    'new APK requires matching signer and hash and cannot roll back',
    () async {
      await accept(await envelope(5));
      nativeInstalled = [installedJson()];
      await store.scan();
      nativeInstalled = [installedJson(version: 2, digest: 'c' * 64)];
      await store.scan();
      expect(store.trusted(store.installed.single), isFalse);
      await accept(await envelope(6, version: 2, digest: 'c' * 64));
      await store.scan();
      expect(store.trusted(store.installed.single), isTrue);
      nativeInstalled = [installedJson()];
      await store.scan();
      expect(store.trusted(store.installed.single), isFalse);
      await expectLater(
        store.trustLocal(store.installed.single),
        throwsStateError,
      );
    },
  );
  test(
    'local SDK APK stays inactive until author is explicitly trusted',
    () async {
      nativeInstalled = [installedJson()];
      await store.scan();
      final p = store.installed.single;
      expect(store.usable(p), isFalse);
      await store.trustLocal(p);
      expect(store.usable(p), isTrue);
      final changed = installedJson();
      changed['signer_sha256'] = 'f' * 64;
      await expectLater(
        store.trustLocal(InstalledApkPlugin.fromJson(changed)),
        throwsStateError,
      );
    },
  );
  test('stopped APK stays inactive until trusted user activation', () async {
    nativeInstalled = [
      {...installedJson(), 'stopped': true},
    ];
    await store.scan();
    final p = store.installed.single;
    await expectLater(store.activate(p), throwsStateError);
    await store.trustLocal(p);
    expect(store.usable(p), isFalse);
    await store.setEnabled(p.package, true);
    expect(store.installed.single.stopped, isFalse);
    expect(store.usable(store.installed.single), isTrue);
  });

  test(
    'plugin cannot change requested work or fetch undeclared image hosts',
    () async {
      nativeInstalled = [installedJson()];
      await store.scan();
      final p = store.installed.single;
      await store.trustLocal(p);
      final provider = CrawlerEngine.instance.providerFor(
        p.definitions().single.id,
      )!;
      executeData = {
        'work_id': 'wrong',
        'title': '书',
        'chapters': [
          {'chapter_id': 'c', 'title': '一'},
        ],
      };
      await expectLater(provider.getWork('book'), throwsFormatException);
      executeData = {
        'chapter_id': 'c',
        'content_type': 'comic',
        'assets': [
          {'url': 'https://private.example.net/1.jpg'},
        ],
      };
      await expectLater(provider.getChapter('c'), throwsFormatException);
      executeData = {
        'chapter_id': 'c',
        'content_type': 'comic',
        'assets': [
          {'url': 'https://example.com/1.jpg'},
        ],
      };
      expect(
        (await provider.getChapter('c'))['source'],
        p.definitions().single.id,
      );
    },
  );
  test('late plugin response is discarded when disabled during IPC', () async {
    nativeInstalled = [installedJson()];
    await store.scan();
    final p = store.installed.single;
    await store.trustLocal(p);
    final provider = CrawlerEngine.instance.providerFor(
      p.definitions().single.id,
    )!;
    executeData = {
      'work_id': 'book',
      'title': '书',
      'chapters': [
        {'chapter_id': 'c', 'title': '一'},
      ],
    };
    delay = Completer<void>();
    final pending = provider.getWork('book');
    final assertion = expectLater(pending, throwsStateError);
    await Future<void>.delayed(Duration.zero);
    await store.setEnabled(p.package, false);
    delay!.complete();
    await assertion;
  });
  testWidgets(
    'market, installed and developer entry fit a narrow large-text screen',
    (tester) async {
      await tester.runAsync(() async {
        await accept(await envelope(8));
        nativeInstalled = [installedJson()];
        await store.scan();
      });
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(1.4)),
            child: ApkPluginMarketPage(store: store),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('独立漫画插件'));
      await tester.tap(find.text('独立漫画插件'));
      await tester.pumpAndSettle();
      expect(find.text('关于这个插件'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('关闭插件详情'));
      await tester.pumpAndSettle();
      expect(find.byType(ApkPluginMarketPage), findsOneWidget);
      await tester.ensureVisible(find.text('开发者'));
      await tester.tap(find.text('开发者'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('下载开发包'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
  test(
    'download wrappers forward image bytes and reject stale completion',
    () async {
      final underlying = _ByteProvider();
      var current = true;
      final wrapper = ManagedProvider(underlying, isCurrent: () => current);
      expect(await wrapper.downloadAsset('https://example.com/1.jpg'), [
        1,
        2,
        3,
      ]);
      underlying.wait = Completer<Uint8List>();
      final pending = wrapper.downloadAsset('https://example.com/2.jpg');
      final assertion = expectLater(pending, throwsStateError);
      current = false;
      underlying.wait!.complete(Uint8List.fromList([4, 5]));
      await assertion;
    },
  );
}

class _ByteProvider extends BaseProvider {
  _ByteProvider()
    : super(
        const SourceDefinition(
          id: 'byte_test',
          name: 'bytes',
          contentType: 'comic',
          adapterType: 'test',
          capabilities: [],
          discoverViews: [],
        ),
      );
  Completer<Uint8List>? wait;
  @override
  Future<Uint8List> downloadAsset(
    String url, {
    CancelToken? cancelToken,
    void Function(int, int)? onReceiveProgress,
  }) async => wait == null ? Uint8List.fromList([1, 2, 3]) : wait!.future;
  @override
  Future<List<Map<String, dynamic>>> search(
    String query, {
    int page = 1,
  }) async => [];
  @override
  Future<Map<String, dynamic>> getWork(String workId) async => {};
  @override
  Future<Map<String, dynamic>> getChapter(String chapterId) async => {};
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

class _RepositoryAdapter implements HttpClientAdapter {
  _RepositoryAdapter(this.descriptor, this.index);
  final Map<String, dynamic> Function() descriptor;
  final Map<String, dynamic> Function() index;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => ResponseBody.fromString(
    jsonEncode(
      options.uri.path.endsWith('repository.json') ? descriptor() : index(),
    ),
    200,
    headers: {
      Headers.contentTypeHeader: ['application/json'],
    },
  );
  @override
  void close({bool force = false}) {}
}
