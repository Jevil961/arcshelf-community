import 'dart:async';
import 'dart:convert';

import 'package:arcshelf/services/plugin_repository.dart';
import 'package:arcshelf/services/arcshelf_plugin_repository.dart';
import 'package:arcshelf/stores/plugin_repository_store.dart';
import 'package:arcshelf/stores/apk_plugin_store.dart';
import 'package:arcshelf/core/crawler/crawler_engine.dart';
import 'package:flutter/services.dart';
import 'package:cryptography/cryptography.dart';
import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Adapter implements HttpClientAdapter {
  _Adapter(this.respond);
  final FutureOr<ResponseBody> Function(RequestOptions) respond;
  final requests = <RequestOptions>[];
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return respond(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(Object value, {String etag = '"fixture"'}) =>
    ResponseBody.fromString(
      jsonEncode(value),
      200,
      headers: {
        'etag': [etag],
      },
    );
Map<String, dynamic> _entry({
  String certificate = '',
  int version = 1,
  String status = 'ready',
}) => {
  'package_name': 'com.example.source',
  'version_code': version,
  'version_name': '1.0.$version',
  'signer_sha256': certificate.isEmpty ? 'a' * 64 : certificate,
  'apk_sha256': 'b' * 64,
  'apk_size': 4096,
  'download_url': 'https://example.com/plugin.apk',
  'status': status,
  'descriptor': {
    'api_version': 1,
    'package_name': 'com.example.source',
    'name': '测试插件',
    'author': '作者',
    'service': 'com.example.source.Service',
    'min_host_build': 72,
    'sources': [
      {
        'id': 'comic',
        'name': '漫画',
        'content_type': 'comic',
        'base_url': 'https://example.com',
        'allowed_hosts': ['example.com'],
        'capabilities': ['search', 'work', 'chapter'],
        'discover_views': [],
      },
    ],
  },
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SimpleKeyPair key;
  late Map<String, dynamic> descriptor;
  late Map<String, dynamic> index;
  late _Adapter adapter;
  late PluginRepositoryStore store;
  Future<Map<String, dynamic>> signed(
    int sequence, {
    List<Map<String, dynamic>>? plugins,
    int? expires,
    String host = 'com.arcshelf.preview',
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final data = <String, dynamic>{
      'repository_version': 1,
      'sequence': sequence,
      'host_package': host,
      'issued_at': now - 60,
      'expires_at': expires ?? now + 3600,
      'plugins': plugins ?? [_entry()],
      'signature_alg': 'ed25519',
      'key_id': 'test',
    };
    final signature = await Ed25519().sign(
      PluginRepositoryIndex(data).signingBytes(),
      keyPair: key,
    );
    return {...data, 'signature': base64Encode(signature.bytes)};
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    key = await Ed25519().newKeyPair();
    descriptor = {
      'repository_version': 1,
      'name': '测试仓库',
      'homepage': 'https://github.com/example/extensions',
      'key_id': 'test',
      'public_key': base64Encode((await key.extractPublicKey()).bytes),
      'indexes': {
        'com.arcshelf.preview': 'https://example.com/index.preview.json',
      },
    };
    index = await signed(1);
    adapter = _Adapter(
      (request) => _json(
        request.path.endsWith('repository.json') ||
                request.path.endsWith('repository.community.json')
            ? descriptor
            : index,
      ),
    );
    store = PluginRepositoryStore(dio: Dio()..httpClientAdapter = adapter);
    await store.start('com.arcshelf.preview');
  });
  Future<void> add() async =>
      store.add(await store.prepare('https://example.com/repository.json'));

  test('first launch and refresh do not contact any default market', () async {
    expect(store.repositories, isEmpty);
    expect(store.available, isEmpty);
    await store.refresh();
    expect(adapter.requests, isEmpty);
  });
  test(
    'community and debug use their own signed index and reject host swaps',
    () async {
      for (final host in [
        'com.arcshelf.community',
        'com.arcshelf.community.debug',
      ]) {
        SharedPreferences.setMockInitialValues({});
        FlutterSecureStorage.setMockInitialValues({});
        descriptor['indexes'] = {host: 'https://example.com/index.json'};
        index = await signed(1, host: host);
        final target = PluginRepositoryStore(
          dio: Dio()..httpClientAdapter = adapter,
        );
        await target.start(host);
        await target.add(
          await target.prepare('https://example.com/repository.json'),
        );
        expect(target.available, hasLength(1));
        index = await signed(
          2,
          host: host == 'com.arcshelf.community'
              ? 'com.arcshelf.community.debug'
              : 'com.arcshelf.community',
        );
        await target.refresh();
        expect(target.repositories.single.sequence, 1);
        expect(target.repositories.single.error, isNotNull);
        target.dispose();
      }
    },
  );
  test(
    'ArcShelf shorthand resolves community descriptor without subscribing',
    () async {
      await store.start('com.arcshelf.community');
      descriptor['public_key'] = 'T94yLopZOSYdwcUjrrhdUhKRkxoISV60lFf7/Hl9Kn0=';
      descriptor['indexes'] = {
        'com.arcshelf.community': 'https://example.com/index.json',
      };
      final prepared = await store.prepare(arcShelfPluginRepositoryInput);
      expect(
        adapter.requests.single.uri.toString(),
        arcShelfPluginRepositoryUrl,
      );
      expect(prepared.fingerprint, arcShelfPluginRepositoryFingerprint);
      expect(store.repositories, isEmpty);
      descriptor['public_key'] = base64Encode(
        (await key.extractPublicKey()).bytes,
      );
      await expectLater(
        store.prepare(arcShelfPluginRepositoryInput),
        throwsFormatException,
      );
      expect(store.repositories, isEmpty);
    },
  );
  test(
    'GitHub shorthand and file URLs normalize without embedding secrets',
    () {
      expect(
        PluginRepositoryDescriptor.resolveInput('example/extensions'),
        'https://raw.githubusercontent.com/example/extensions/main/repository.json',
      );
      expect(
        PluginRepositoryDescriptor.resolveInput(
          'https://github.com/example/extensions/blob/repo/repository.json',
        ),
        'https://raw.githubusercontent.com/example/extensions/repo/repository.json',
      );
      expect(
        () => PluginRepositoryDescriptor.resolveInput(
          'http://example.com/repository.json',
        ),
        throwsFormatException,
      );
      expect(
        () => PluginRepositoryDescriptor.resolveInput(
          'https://user:password@example.com/repository.json',
        ),
        throwsFormatException,
      );
      expect(
        () => PluginRepositoryDescriptor.resolveInput(
          'https://127.0.0.1/repository.json',
        ),
        throwsFormatException,
      );
    },
  );
  test('signed repository supplies plugins only after explicit add', () async {
    final candidate = await store.prepare(
      'https://example.com/repository.json',
    );
    expect(store.available, isEmpty);
    await store.add(candidate);
    expect(store.available.single.package, 'com.example.source');
    expect(store.repositories.single.sequence, 1);
    expect(
      adapter.requests.every(
        (r) =>
            !r.headers.containsKey('X-API-Key') &&
            !r.headers.containsKey('Cookie') &&
            !r.headers.containsKey('Authorization'),
      ),
      true,
    );
    final loaded = PluginRepositoryStore();
    await loaded.start('com.arcshelf.preview');
    expect(loaded.available.single.package, 'com.example.source');
  });
  test('bad signature cannot create a repository', () async {
    index['signature'] = base64Encode(List.filled(64, 0));
    await expectLater(add(), throwsFormatException);
    expect(store.repositories, isEmpty);
  });
  test(
    'rollback and same-sequence mutation preserve the trusted cached index',
    () async {
      index = await signed(5);
      await add();
      index = await signed(4);
      await store.refresh();
      expect(store.repositories.single.sequence, 5);
      expect(store.repositories.single.error, isNotNull);
      index = await signed(5, plugins: [_entry(version: 2)]);
      await store.refresh();
      expect(store.available.single.versionCode, 1);
      expect(store.repositories.single.error, isNotNull);
    },
  );
  test('expired, wrong-channel and tampered index are rejected', () async {
    final d = PluginRepositoryDescriptor(
      'https://example.com/repository.json',
      descriptor,
    );
    final expired = await signed(
      1,
      expires: DateTime.now().millisecondsSinceEpoch ~/ 1000 - 1,
    );
    expect(
      await PluginRepositoryIndex(expired).verify(d, 'com.arcshelf.preview'),
      false,
    );
    expect(
      await PluginRepositoryIndex(index).verify(d, 'com.arcshelf.arcshelfapp'),
      false,
    );
    final tampered = {
      ...index,
      'plugins': [_entry(version: 2)],
    };
    expect(
      await PluginRepositoryIndex(tampered).verify(d, 'com.arcshelf.preview'),
      false,
    );
  });
  test('ETag 304 is used only with a verified fresh cache', () async {
    await add();
    adapter = _Adapter((r) {
      expect(r.headers['If-None-Match'], '"fixture"');
      return ResponseBody.fromString('', 304);
    });
    final loaded = PluginRepositoryStore(
      dio: Dio()..httpClientAdapter = adapter,
    );
    await loaded.start('com.arcshelf.preview');
    await loaded.refresh();
    expect(loaded.available.single.package, 'com.example.source');
    expect(loaded.repositories.single.error, isNull);
  });

  test(
    'automatic refresh is throttled while explicit refresh remains available',
    () async {
      await add();
      await store.refresh(force: false);
      final count = adapter.requests.length;
      await store.refresh(force: false);
      expect(adapter.requests.length, count);
      await store.refresh();
      expect(adapter.requests.length, count + 1);
    },
  );
  test(
    'disable and removal persist without erasing unrelated local data',
    () async {
      await add();
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('reading_progress_v2_fixture', 'saved');
      final id = store.repositories.single.id;
      await store.setEnabled(id, false);
      expect(store.available, isEmpty);
      await store.setEnabled(id, true);
      expect(store.available, hasLength(1));
      await store.remove(id);
      expect(store.available, isEmpty);
      final loaded = PluginRepositoryStore();
      await loaded.start('com.arcshelf.preview');
      expect(loaded.repositories, isEmpty);
      expect(prefs.getString('reading_progress_v2_fixture'), 'saved');
    },
  );
  test('a late refresh cannot resurrect a removed repository', () async {
    await add();
    final delayed = Completer<ResponseBody>();
    final lateAdapter = _Adapter((r) => delayed.future);
    final loaded = PluginRepositoryStore(
      dio: Dio()..httpClientAdapter = lateAdapter,
    );
    await loaded.start('com.arcshelf.preview');
    final refresh = loaded.refresh();
    await Future<void>.delayed(Duration.zero);
    await loaded.remove(loaded.repositories.single.id);
    delayed.complete(_json(await signed(2)));
    await refresh;
    expect(loaded.repositories, isEmpty);
    expect(loaded.available, isEmpty);
  });
  test('publisher key changes require new explicit trust', () async {
    await add();
    final other = await Ed25519().newKeyPair();
    descriptor['public_key'] = base64Encode(
      (await other.extractPublicKey()).bytes,
    );
    await expectLater(
      store.prepare('https://example.com/repository.json'),
      throwsFormatException,
    );
  });

  test(
    'corrupt cache retains the pinned repository and can recover by refresh',
    () async {
      await add();
      final id = store.repositories.single.id;
      await (await SharedPreferences.getInstance()).setString(
        'apk_repo_$id',
        'corrupt fixture',
      );
      final loaded = PluginRepositoryStore(
        dio: Dio()..httpClientAdapter = adapter,
      );
      await loaded.start('com.arcshelf.preview');
      expect(loaded.repositories.single.id, id);
      expect(loaded.available, isEmpty);
      expect(loaded.repositories.single.error, isNotNull);
      await loaded.refresh();
      expect(loaded.available, hasLength(1));
    },
  );
  test(
    'an unrelated repository certificate cannot revoke a locally trusted APK',
    () async {
      addTearDown(() {
        CrawlerEngine.instance.applyApkPlugins([]);
      });
      final host = ApkPluginStore.forTesting(
        hostPackage: 'com.arcshelf.preview',
        repositoryStore: store,
      );
      final native = {..._entry(), 'path': '/cache/source.apk'}
        ..remove('download_url')
        ..remove('status');
      const channel = MethodChannel('arcshelf/source_plugins');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            channel,
            (call) async => call.method == 'scan' ? [native] : null,
          );
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      addTearDown(host.dispose);

      await host.scan();
      await host.trustLocal(host.installed.single);
      index = await signed(
        1,
        plugins: [_entry(certificate: 'c' * 64, status: 'revoked')],
      );
      await add();
      await host.scan();
      expect(host.trusted(host.installed.single), true);
    },
  );

  test(
    'Mihon index is identified instead of offering incompatible APKs',
    () async {
      final incompatible = PluginRepositoryStore(
        dio: Dio()
          ..httpClientAdapter = _Adapter(
            (r) => _json({
              'index_v2': 'https://example.com/index.pb',
              'meta': {'name': 'Mihon'},
            }),
          ),
      )..hostPackage = 'com.arcshelf.preview';
      await expectLater(
        incompatible.prepare('https://example.com/repo.json'),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('Mihon'),
          ),
        ),
      );
    },
  );
}
