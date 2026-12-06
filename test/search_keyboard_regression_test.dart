import 'dart:async';

import 'package:arcshelf/core/session.dart';
import 'package:arcshelf/core/theme.dart';
import 'package:arcshelf/screens/search_page.dart';
import 'package:arcshelf/stores/content_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

class _SearchSession extends AppSession {
  _SearchSession({this.historyWrite});

  final Future<void>? historyWrite;
  final recordedHistory = <String>[];

  @override
  List<String> get searchHistory => List.unmodifiable(recordedHistory);

  @override
  Future<void> addSearchHistory(String query) async {
    recordedHistory.add(query);
    await historyWrite;
  }
}

class _SearchStore extends ContentStore {
  final requests = <String>[];
  String currentQuery = '';

  @override
  String get query => currentQuery;

  @override
  Future<void> search(String query) async {
    requests.add(query);
    currentQuery = query;
    notifyListeners();
  }
}

Future<void> _mount(
  WidgetTester tester,
  _SearchStore store,
  _SearchSession session,
) async {
  tester.view.physicalSize = const Size(720, 1280);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetViewInsets);
  addTearDown(store.dispose);
  addTearDown(session.dispose);
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<ContentStore>.value(value: store),
        ChangeNotifierProvider<AppSession>.value(value: session),
      ],
      child: MaterialApp(theme: ArcShelfTheme.light, home: const SearchPage()),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'a detail-page query starts search without forcing the keyboard',
    (tester) async {
      final store = _SearchStore();
      final session = _SearchSession();
      await _mount(tester, store, session);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<ContentStore>.value(value: store),
            ChangeNotifierProvider<AppSession>.value(value: session),
          ],
          child: const MaterialApp(home: SearchPage(initialQuery: '斗罗大陆')),
        ),
      );
      await tester.pumpAndSettle();
      expect(store.requests, ['斗罗大陆']);
      expect(session.recordedHistory, ['斗罗大陆']);
      expect(tester.testTextInput.isVisible, isFalse);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'opening search keeps the same input connection as keyboard opens',
    (tester) async {
      final store = _SearchStore();
      final session = _SearchSession();
      await _mount(tester, store, session);

      final editable = tester.state<EditableTextState>(
        find.byType(EditableText),
      );
      expect(editable.widget.focusNode.hasFocus, isTrue);
      expect(tester.testTextInput.hasAnyClients, isTrue);
      expect(tester.testTextInput.isVisible, isTrue);

      for (final inset in [120.0, 400.0, 0.0, 400.0]) {
        tester.view.viewInsets = FakeViewPadding(bottom: inset);
        await tester.pumpAndSettle();
        expect(
          tester.state<EditableTextState>(find.byType(EditableText)),
          same(editable),
        );
        expect(editable.widget.focusNode.hasFocus, isTrue);
        expect(tester.testTextInput.hasAnyClients, isTrue);
        expect(tester.testTextInput.isVisible, isTrue);
      }

      tester.testTextInput.enterText('妖神记');
      await tester.pump();
      expect(editable.widget.controller.text, '妖神记');
      tester.testTextInput.hide();
      expect(tester.testTextInput.isVisible, isFalse);
      await tester.tap(find.byType(TextField));
      await tester.pump();
      expect(tester.testTextInput.isVisible, isTrue);
      expect(
        tester.state<EditableTextState>(find.byType(EditableText)),
        same(editable),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'keyboard search submits text and tapping the field reopens input',
    (tester) async {
      final store = _SearchStore();
      final session = _SearchSession();
      await _mount(tester, store, session);
      tester.view.viewInsets = const FakeViewPadding(bottom: 400);
      await tester.pumpAndSettle();

      tester.testTextInput.enterText('  妖神记  ');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(store.requests, ['妖神记']);
      expect(session.recordedHistory, ['妖神记']);
      expect(tester.testTextInput.hasAnyClients, isFalse);

      tester.view.viewInsets = FakeViewPadding.zero;
      await tester.pumpAndSettle();
      await tester.tap(find.byType(TextField));
      await tester.pumpAndSettle();
      expect(tester.testTextInput.hasAnyClients, isTrue);
      expect(tester.testTextInput.isVisible, isTrue);
      tester.testTextInput.enterText('斗罗大陆');
      await tester.pump();
      await tester.tap(find.widgetWithText(TextButton, '搜索'));
      await tester.pumpAndSettle();
      expect(store.requests, ['妖神记', '斗罗大陆']);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('closing search during history save releases input safely', (
    tester,
  ) async {
    final historyWrite = Completer<void>();
    final store = _SearchStore();
    final session = _SearchSession(historyWrite: historyWrite.future);
    await _mount(tester, store, session);
    tester.testTextInput.enterText('妖神记');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    expect(session.recordedHistory, ['妖神记']);
    expect(store.requests, isEmpty);
    expect(tester.testTextInput.hasAnyClients, isFalse);

    await tester.pumpWidget(const SizedBox());
    historyWrite.complete();
    await tester.pumpAndSettle();
    expect(store.requests, isEmpty);
    expect(tester.testTextInput.hasAnyClients, isFalse);
    expect(tester.takeException(), isNull);
  });
}
