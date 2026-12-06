import 'dart:convert';

import 'package:arcshelf/core/rules/rule_source.dart';
import 'package:arcshelf/core/theme.dart';
import 'package:arcshelf/screens/plugin_hub_page.dart';
import 'package:arcshelf/stores/apk_plugin_store.dart';
import 'package:arcshelf/stores/json_plugin_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// File transactions and authorization are tested in json_plugins_test.dart.
// This fixture isolates the route/sheet/large-text interaction from disk timing.
class _UiStore extends JsonPluginStore {
  final items = <JsonPluginRecord>[];
  @override
  List<JsonPluginRecord> get records => items;
  @override
  Future<void> install(List<RuleSource> sources, {String origin = ''}) async {
    items.addAll(
      sources.map((s) => JsonPluginRecord(s, enabled: true, origin: origin)),
    );
    notifyListeners();
  }

  @override
  Future<void> setEnabled(String id, bool enabled) async {
    final i = items.indexWhere((r) => r.rule.id == id);
    items[i] = JsonPluginRecord(items[i].rule, enabled: enabled);
    notifyListeners();
  }

  @override
  Future<void> remove(String id) async {
    items.removeWhere((r) => r.rule.id == id);
    notifyListeners();
  }
}

void main() {
  testWidgets(
    'large text: paste, review, install, disable and remove a JSON plugin',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final store = _UiStore();
      final apk = ApkPluginStore.forTesting(
        hostPackage: 'com.arcshelf.community',
      );
      addTearDown(() async {
        store.dispose();
        apk.dispose();
      });
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetViewInsets);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: ArcShelfTheme.light,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.5)),
            child: child!,
          ),
          home: PluginHubPage(jsonStore: store, apkStore: apk),
        ),
      );
      await tester.tap(find.byTooltip('添加来源'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('粘贴规则'));
      await tester.tap(find.text('粘贴规则'));
      await tester.pumpAndSettle();
      final raw = {
        'arcshelf_source': 1,
        'name': '我的测试来源',
        'base_url': 'https://reader.example.com',
        'content_type': 'novel',
        'toc': {
          'chapterList': 'a',
          'chapterName': 'text',
          'chapterUrl': 'href',
        },
        'content': {'content': '#content@text'},
      };
      await tester.enterText(
        find.byType(TextField).last,
        jsonEncode([
          raw,
          {
            ...raw,
            'base_url': 'https://unsupported.example.com',
            'name': '待适配来源',
            'content': {'content': '@js:java.ajax(baseUrl)'},
          },
        ]),
      );
      await tester.tap(find.text('解析来源'));
      await tester.pumpAndSettle();
      expect(find.text('1 个可导入 · 1 个待适配'), findsOneWidget);
      tester.view.viewInsets = const FakeViewPadding(bottom: 240);
      await tester.pumpAndSettle();
      expect(tester.getBottomRight(find.text('添加 1 个来源')).dy, lessThan(400));
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      await tester.tap(find.text('添加 1 个来源'));
      await tester.pumpAndSettle();
      expect(store.records, hasLength(1));
      await tester.scrollUntilVisible(
        find.text('我的测试来源'),
        350,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(Switch).last);
      await tester.pumpAndSettle();
      expect(store.records.single.enabled, false);
      await tester.tap(find.text('我的测试来源'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('移除'));
      await tester.tap(find.text('移除'));
      await tester.pumpAndSettle();
      expect(find.text('已下载图书、收藏和阅读进度会保留。'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, '移除'));
      await tester.pumpAndSettle();
      expect(store.records, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
