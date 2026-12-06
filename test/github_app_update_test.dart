import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:arcshelf/screens/app_update_page.dart';
import 'package:arcshelf/services/update_service.dart';
import 'package:arcshelf/stores/app_update_store.dart';
import 'package:arcshelf/widgets/update_banner.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const release = AppUpdateInfo(
  enabled: true,
  versionName: '3.1.0',
  versionCode: 90,
  forceUpdate: true,
  downloadUrl:
      'https://github.com/example/reader/releases/download/v3.1.0/app.apk',
  changelog: '阅读体验改进',
  apkSize: 20000000,
);
const found = UpdateCheckResult(metadataVerified: true, info: release);

class UpdateHttp implements HttpClientAdapter {
  final calls = <RequestOptions>[];
  bool rawFails = true;
  String payload = '{"enabled":true,"version_code":90}';
  String? redirect;
  int? declaredSize;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body,
    Future<void>? cancel,
  ) async {
    calls.add(options);
    if (rawFails && options.uri.host == 'raw.githubusercontent.com') {
      throw DioException.connectionError(
        requestOptions: options,
        reason: 'CDN unavailable',
      );
    }
    return ResponseBody.fromString(
      payload,
      redirect == null ? 200 : 302,
      headers: {
        if (redirect != null) 'location': [redirect!],
        if (declaredSize != null) 'content-length': ['$declaredSize'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class Actions extends AppUpdateActions {
  final started = Completer<void>();
  Completer<File>? pending;
  CancelToken? token;
  bool allowed = false;
  int downloads = 0, installs = 0, permissions = 0;
  bool wait = false;

  @override
  Future<File> download(
    AppUpdateInfo info,
    CancelToken cancel,
    void Function(int, int) progress,
  ) async {
    downloads++;
    token = cancel;
    progress(5000000, info.apkSize);
    if (!started.isCompleted) started.complete();
    if (wait) {
      pending = Completer<File>();
      unawaited(
        cancel.whenCancel.then((error) {
          if (!pending!.isCompleted) pending!.completeError(error);
        }),
      );
      return pending!.future;
    }
    return File('verified-test-update.apk');
  }

  @override
  Future<bool> canInstall() async => allowed;
  @override
  Future<void> openPermission() async {
    permissions++;
    allowed = true;
  }

  @override
  Future<void> install(File file, AppUpdateInfo info) async {
    installs++;
  }
}

Future<AppUpdateStore> storeFor(
  Future<UpdateCheckResult> Function() checker, {
  DateTime Function()? clock,
}) async {
  final store = AppUpdateStore(checker: checker, clock: clock);
  await store.ready;
  return store;
}

Future<void> page(
  WidgetTester tester,
  AppUpdateStore store,
  Actions actions,
) async {
  await tester.pumpWidget(
    ChangeNotifierProvider.value(
      value: store,
      child: MaterialApp(home: AppUpdatePage(actions: actions)),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: 'ArcShelf',
      packageName: 'com.arcshelf.community',
      version: '3.0.9',
      buildNumber: '83',
      buildSignature: '',
    );
  });

  test('automatic checks coalesce, back off silently and refresh after the interval', () async {
    var now = DateTime(2026, 12, 6), calls = 0;
    final gate = Completer<UpdateCheckResult>();
    final store = await storeFor(() {
      calls++;
      return gate.future;
    }, clock: () => now);
    addTearDown(store.dispose);
    final a = store.check(automatic: true);
    final b = store.check();
    await Future<void>.delayed(Duration.zero);
    expect(calls, 1);
    gate.complete(found);
    expect(await a, found);
    expect(await b, found);
    expect(store.notice, release);
    await store.check(automatic: true);
    expect(calls, 1);
    now = now.add(const Duration(hours: 6));
    await store.check(automatic: true);
    expect(calls, 2);
    await store.check();
    expect(calls, 3, reason: 'manual checks always bypass time throttling');
  });

  test('network failures and simultaneous thrown checks are safe and retry only after 15 minutes', () async {
    var now = DateTime(2026, 12, 6), calls = 0;
    final store = await storeFor(() async {
      calls++;
      throw const SocketException('offline');
    }, clock: () => now);
    addTearDown(store.dispose);
    await Future.wait([store.check(automatic: true), store.check()]);
    expect(calls, 1);
    expect(store.notice, isNull);
    await store.check(automatic: true);
    expect(calls, 1);
    now = now.add(const Duration(minutes: 15));
    await store.check(automatic: true);
    expect(calls, 2);
  });

  test('never remind is persisted across restarts, but manual update remains available', () async {
    var calls = 0;
    final first = await storeFor(() async => found);
    await first.setRemindersEnabled(false);
    first.dispose();
    final store = await storeFor(() async {
      calls++;
      return found;
    });
    addTearDown(store.dispose);
    expect(store.remindersEnabled, false);
    expect(await store.check(automatic: true), isNull);
    expect(calls, 0);
    await store.check();
    expect(calls, 1);
    expect(store.available, release);
    expect(store.notice, isNull);
    await store.setRemindersEnabled(true);
    expect(store.notice, release);
  });

  test(
    'unverified and disabled release metadata cannot create a notice',
    () async {
      var result = const UpdateCheckResult(
        info: release,
        fail: UpdateCheckFailReason.badSignature,
      );
      final store = await storeFor(() async => result);
      addTearDown(store.dispose);
      await store.check();
      expect(store.notice, isNull);
      result = const UpdateCheckResult(
        metadataVerified: true,
        info: AppUpdateInfo(
          enabled: false,
          versionName: 'future',
          versionCode: 999,
          forceUpdate: true,
          downloadUrl: 'https://example.com/future.apk',
        ),
      );
      await store.check();
      expect(store.notice, isNull);
    },
  );

  test(
    'GitHub raw failure uses the exact same public file via contents API',
    () async {
      final http = UpdateHttp();
      final dio = Dio()..httpClientAdapter = http;
      addTearDown(() => dio.close(force: true));
      final document = await UpdateService.fetchUpdateDocument(
        dio,
        'https://raw.githubusercontent.com/owner/reader/main/app-update.json',
      );
      expect(document['version_code'], 90);
      expect(http.calls.length, 2);
      expect(
        http.calls.last.uri.toString(),
        'https://api.github.com/repos/owner/reader/contents/app-update.json?ref=main',
      );
      expect(
        http.calls.last.headers['Accept'],
        'application/vnd.github.raw+json',
      );
      expect(
        http.calls.last.headers.keys.any(
          (k) => k.toLowerCase() == 'authorization',
        ),
        false,
      );
      expect(
        await AppUpdateInfo.fromJson(document).verifyV2Signature(),
        false,
        reason: 'fallback is transport only and does not authenticate metadata',
      );
    },
  );

  test('metadata limits actual body size, redirects and TLS downgrade without loading unbounded data', () async {
    final http = UpdateHttp()..rawFails = false;
    final dio = Dio()..httpClientAdapter = http;
    addTearDown(() => dio.close(force: true));
    const url = 'https://updates.example.com/app-update.json';
    http.payload = 'x' * (128 * 1024 + 1);
    await expectLater(
      UpdateService.fetchUpdateDocument(dio, url),
      throwsFormatException,
    );
    http.payload = '{}';
    http.declaredSize = 128 * 1024 + 1;
    await expectLater(
      UpdateService.fetchUpdateDocument(dio, url),
      throwsFormatException,
    );
    http.declaredSize = null;
    http.redirect = 'http://updates.example.com/app-update.json';
    await expectLater(
      UpdateService.fetchUpdateDocument(dio, url),
      throwsFormatException,
    );
    expect(http.calls.every((r) => r.uri.scheme == 'https'), true);
    http.calls.clear();
    http.redirect = url;
    await expectLater(
      UpdateService.fetchUpdateDocument(dio, url),
      throwsFormatException,
    );
    expect(http.calls.length, 4);
    http.redirect = null;
    http.payload = '[]';
    await expectLater(
      UpdateService.fetchUpdateDocument(dio, url),
      throwsFormatException,
    );
  });

  testWidgets(
    'offline automatic check shows no error or overlay and leaves local reading usable',
    (tester) async {
      final store = await storeFor(
        () async =>
            const UpdateCheckResult(fail: UpdateCheckFailReason.network),
      );
      addTearDown(store.dispose);
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: store,
          child: MaterialApp(
            home: UpdateBanner(onOpen: () {}, child: const Text('本地图书')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('本地图书'), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
      expect(find.textContaining('GitHub'), findsNothing);
    },
  );

  testWidgets(
    'notice offers permanent opt-out, no download starts without user action',
    (tester) async {
      final store = await storeFor(() async => found);
      addTearDown(store.dispose);
      var opened = 0;
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: store,
          child: MaterialApp(
            home: UpdateBanner(
              onOpen: () => opened++,
              child: const Text('本地图书'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('发现新版本 3.1.0'));
      expect(opened, 1);
      await tester.tap(find.byTooltip('更新提醒选项'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('不再提醒'));
      await tester.pumpAndSettle();
      expect(store.remindersEnabled, false);
      expect(find.textContaining('发现新版本'), findsNothing);
      expect(find.text('本地图书'), findsOneWidget);
      expect(
        (await SharedPreferences.getInstance()).getBool(
          AppUpdateStore.reminderPreference,
        ),
        false,
      );
    },
  );

  testWidgets(
    'manual page works when reminders disabled, cancel cleans up and permits retry',
    (tester) async {
      final store = await storeFor(() async => found);
      addTearDown(store.dispose);
      await store.setRemindersEnabled(false);
      final actions = Actions()..wait = true;
      await page(tester, store, actions);
      expect(find.text('发现新版本 3.1.0'), findsOneWidget);
      await tester.ensureVisible(find.text('下载并安装'));
      await tester.tap(find.text('下载并安装'));
      await tester.pump();
      expect(actions.downloads, 1);
      await tester.ensureVisible(find.text('取消下载'));
      await tester.tap(find.text('取消下载'));
      await tester.pumpAndSettle();
      expect(actions.token!.isCancelled, true);
      expect(find.text('已取消下载'), findsOneWidget);
      expect(find.text('下载并安装'), findsOneWidget);
      expect(actions.installs, 0);
    },
  );

  testWidgets(
    'installation permission retry reuses verified download and leaves system confirmation to user',
    (tester) async {
      final store = await storeFor(() async => found);
      addTearDown(store.dispose);
      final actions = Actions();
      await page(tester, store, actions);
      await tester.ensureVisible(find.text('下载并安装'));
      await tester.tap(find.text('下载并安装'));
      await tester.pumpAndSettle();
      expect(actions.downloads, 1);
      expect(actions.installs, 0);
      await tester.ensureVisible(find.text('允许安装应用'));
      await tester.tap(find.text('允许安装应用'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('安装更新'));
      await tester.tap(find.text('安装更新'));
      await tester.pumpAndSettle();
      expect(actions.downloads, 1);
      expect(actions.permissions, 1);
      expect(actions.installs, 1);
      expect(find.textContaining('已打开系统安装器'), findsOneWidget);
    },
  );

  testWidgets(
    'leaving update page cancels active download, late completion never opens installer',
    (tester) async {
      final store = await storeFor(() async => found);
      addTearDown(store.dispose);
      final actions = Actions()..wait = true;
      await page(tester, store, actions);
      await tester.ensureVisible(find.text('下载并安装'));
      await tester.tap(find.text('下载并安装'));
      await tester.pump();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(actions.token!.isCancelled, true);
      expect(actions.installs, 0);
      expect(tester.takeException(), isNull);
    },
  );
}
