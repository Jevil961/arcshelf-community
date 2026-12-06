import 'package:arcshelf/core/session.dart';
import 'package:arcshelf/models/models.dart';
import 'package:arcshelf/screens/reader_screen.dart';
import 'package:arcshelf/stores/reader_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TimeSession extends AppSession {
  final recordedSeconds = <int>[];
  bool rejectWrites = false;
  @override
  Future<void> addReadingSeconds(int seconds) async {
    recordedSeconds.add(seconds);
    if (rejectWrites) throw StateError('simulated reading-time write failure');
  }
}

class _TimeReader extends ReaderStore {
  int progressFlushes = 0;
  @override
  Future<void> init({
    required String source,
    required String workId,
    required String chapterId,
    Work? work,
    SourceInfo? sourceInfo,
  }) async {}
  @override
  Future<void> preloadNextChapter() async {}

  @override
  Future<void> flushProgress() async {
    progressFlushes++;
  }
}

Future<GlobalKey<NavigatorState>> _openReader(
  WidgetTester tester,
  _TimeSession session,
  _TimeReader store,
) async {
  final navigator = GlobalKey<NavigatorState>();
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<AppSession>.value(value: session),
        ChangeNotifierProvider<ReaderStore>.value(value: store),
      ],
      child: MaterialApp(
        navigatorKey: navigator,
        home: TextButton(
          onPressed: () => navigator.currentState!.push(
            MaterialPageRoute<void>(
              builder: (_) => const ReaderScreen(
                source: 'test',
                workId: 'book',
                chapterId: 'chapter-20',
              ),
            ),
          ),
          child: const Text('打开阅读器'),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开阅读器'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  // ReaderScreen uses wall time rather than the widget scheduler's fake
  // clock. Cross one real second so disposal must exercise the final flush.
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 1200)),
  );
  return navigator;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
    'popping after reading flushes time and progress without context lookup',
    (tester) async {
      final session = _TimeSession();
      final store = _TimeReader();
      final navigator = await _openReader(tester, session, store);
      navigator.currentState!.pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull);
      expect(session.recordedSeconds, isNotEmpty);
      expect(session.recordedSeconds.first, greaterThanOrEqualTo(1));
      expect(store.progressFlushes, greaterThanOrEqualTo(1));
      final count = session.recordedSeconds.length;
      await tester.pump(const Duration(seconds: 65));
      expect(tester.takeException(), isNull);
      expect(session.recordedSeconds.length, count);
      await tester.pumpWidget(const SizedBox.shrink());
      store.dispose();
      session.dispose();
    },
  );

  testWidgets('timer flush while mounted stops after the route is removed', (
    tester,
  ) async {
    final session = _TimeSession();
    final store = _TimeReader();
    final navigator = await _openReader(tester, session, store);
    await tester.pump(const Duration(seconds: 30));
    expect(tester.takeException(), isNull);
    expect(session.recordedSeconds, isNotEmpty);
    navigator.currentState!.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final count = session.recordedSeconds.length;
    await tester.pump(const Duration(seconds: 65));
    expect(tester.takeException(), isNull);
    expect(session.recordedSeconds.length, count);
    expect(store.progressFlushes, greaterThanOrEqualTo(1));
    await tester.pumpWidget(const SizedBox.shrink());
    store.dispose();
    session.dispose();
  });

  testWidgets(
    'reading-time write failure cannot prevent progress flush or timer cleanup',
    (tester) async {
      final session = _TimeSession()..rejectWrites = true;
      final store = _TimeReader();
      final navigator = await _openReader(tester, session, store);
      navigator.currentState!.pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(seconds: 65));
      expect(tester.takeException(), isNull);
      expect(store.progressFlushes, greaterThanOrEqualTo(1));
      await tester.pumpWidget(const SizedBox.shrink());
      store.dispose();
      session.dispose();
    },
  );
}
