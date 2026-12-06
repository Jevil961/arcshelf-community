import 'dart:convert';

import 'package:arcshelf/stores/app_update_store.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:arcshelf/services/update_service.dart';
import 'package:arcshelf/widgets/update_banner.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('the independent Ed25519 update envelope covers every release field', () async {
    final key = await Ed25519().newKeyPair();
    final keys = {
      'community-test': base64Encode((await key.extractPublicKey()).bytes),
    };
    final json = <String, dynamic>{
      'enabled': true,
      'version_name': '3.0.1',
      'version_code': 75,
      'force_update': false,
      'download_url':
          'https://github.com/example/project/releases/download/v3.0.1/app.apk',
      'apk_sha256': 'a' * 64,
      'apk_size': 102400,
      'changelog': '完整更新说明',
      'payload_version': 2,
      'signature_alg': 'ed25519',
      'key_id': 'community-test',
    };
    final signature = await Ed25519().sign(
      AppUpdateInfo.fromJson(json).canonicalPayload(),
      keyPair: key,
    );
    json['signature'] = base64Encode(signature.bytes);
    expect(
      await AppUpdateInfo.fromJson(json).verifyV2Signature(trustedKeys: keys),
      true,
    );
    for (final entry in {
      'enabled': false,
      'version_name': '3.0.2',
      'version_code': 76,
      'force_update': true,
      'download_url': 'https://elsewhere.example.com/app.apk',
      'apk_sha256': 'b' * 64,
      'apk_size': 102401,
      'changelog': '替换内容',
    }.entries) {
      expect(
        await AppUpdateInfo.fromJson({...json, entry.key: entry.value})
            .verifyV2Signature(trustedKeys: keys),
        false,
        reason: entry.key,
      );
    }
    expect(
      await AppUpdateInfo.fromJson(json).verifyV2Signature(trustedKeys: {}),
      false,
    );
    expect(
      await AppUpdateInfo.fromJson({...json, 'signature': 'invalid'})
          .verifyV2Signature(trustedKeys: keys),
      false,
    );
    expect(
      await AppUpdateInfo.fromJson({
        ...json,
        'payload_version': 0,
        'signature': '',
        'sig': 'a' * 64,
      }).verifyV2Signature(trustedKeys: keys),
      false,
    );
  });
  testWidgets('even a higher signed release never blocks local reading', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final store = AppUpdateStore(
      checker: () async => const UpdateCheckResult(
        metadataVerified: true,
        info: AppUpdateInfo(
          enabled: true,
          versionName: '3.0.1',
          versionCode: 75,
          forceUpdate: true,
          downloadUrl: 'https://example.com/app.apk',
        ),
      ),
    );
    addTearDown(store.dispose);
    await store.ready;
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: store,
        child: MaterialApp(
          home: Scaffold(
            body: UpdateBanner(onOpen: () {}, child: const Text('本地图书')),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('本地图书'), findsOneWidget);
    await tester.tap(find.byTooltip('稍后更新'));
    await tester.pumpAndSettle();
    expect(find.text('本地图书'), findsOneWidget);
    expect(find.textContaining('发现新版本'), findsNothing);
  });
}
