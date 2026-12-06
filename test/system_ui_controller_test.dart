import 'package:arcshelf/core/system_ui_controller.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    AppSystemUiController.debugReset();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          calls.add(call);
          return null;
        });
  });

  tearDown(() async {
    await AppSystemUiController.debugDrain();
    AppSystemUiController.debugReset();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  test('main restore invalidates a queued stale immersive request', () async {
    AppSystemUiController.showReaderUi(toolbarVisible: false);
    AppSystemUiController.restoreMainUi(retryAfterKeyboardCooldown: false);
    await AppSystemUiController.debugDrain();

    final uiCalls = calls
        .where((call) => call.method == 'SystemChrome.setEnabledSystemUIMode')
        .toList();
    expect(uiCalls, hasLength(1));
    expect(uiCalls.single.arguments, 'SystemUiMode.edgeToEdge');
  });

  test('reader immersive is always followed by the main restore', () async {
    AppSystemUiController.showReaderUi(toolbarVisible: false);
    await AppSystemUiController.debugDrain();
    AppSystemUiController.restoreMainUi(retryAfterKeyboardCooldown: false);
    await AppSystemUiController.debugDrain();

    final modes = calls
        .where((call) => call.method == 'SystemChrome.setEnabledSystemUIMode')
        .map((call) => call.arguments)
        .toList();
    expect(modes, ['SystemUiMode.immersiveSticky', 'SystemUiMode.edgeToEdge']);
  });

  test('main-shell resume cannot override an active reader', () async {
    AppSystemUiController.showReaderUi(toolbarVisible: false);
    await AppSystemUiController.debugDrain();
    calls.clear();

    AppSystemUiController.reassertMainIfNoReader(
      retryAfterKeyboardCooldown: false,
    );
    await AppSystemUiController.debugDrain();

    expect(calls, isEmpty);
  });

  test('main restore replaces a queued landscape orientation', () async {
    AppSystemUiController.setReaderOrientations(const [
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    AppSystemUiController.restoreMainOrientations();
    await AppSystemUiController.debugDrain();

    final orientationCalls = calls
        .where((call) => call.method == 'SystemChrome.setPreferredOrientations')
        .toList();
    expect(orientationCalls, hasLength(1));
    expect(orientationCalls.single.arguments, [
      'DeviceOrientation.portraitUp',
      'DeviceOrientation.portraitDown',
    ]);
  });

  test('system bar icon brightness follows app theme', () {
    final light = AppSystemUiController.overlayStyleFor(Brightness.light);
    final dark = AppSystemUiController.overlayStyleFor(Brightness.dark);

    expect(light.statusBarIconBrightness, Brightness.dark);
    expect(light.systemNavigationBarIconBrightness, Brightness.dark);
    expect(dark.statusBarIconBrightness, Brightness.light);
    expect(dark.systemNavigationBarIconBrightness, Brightness.light);
  });
}
