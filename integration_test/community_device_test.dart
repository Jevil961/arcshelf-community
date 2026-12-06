import 'dart:typed_data';

import 'package:provider/provider.dart';
import 'package:arcshelf/stores/app_update_store.dart';
import 'package:arcshelf/screens/app_update_page.dart';
import 'package:arcshelf/screens/community_space_page.dart';

import 'package:arcshelf/models/models.dart';
import 'package:arcshelf/services/content_cache_manager.dart';
import 'package:arcshelf/services/local_bookshelf.dart';
import 'package:arcshelf/services/reading_progress_cache.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:arcshelf/core/rules/rule_evaluator.dart';
import 'package:arcshelf/core/rules/rule_script.dart';
import 'package:arcshelf/main.dart' as app;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'local startup, isolated scripts, CSS helpers and timeout recovery',
    (tester) async {
      final previousErrorBuilder = ErrorWidget.builder;
      addTearDown(() => ErrorWidget.builder = previousErrorBuilder);
      await app.main();
      await tester.pumpAndSettle();
      expect(find.text('我的书库'), findsOneWidget);
      expect(find.byTooltip('导入图书'), findsOneWidget);
      await tester.tap(find.text('插件').last);
      await tester.pumpAndSettle();
      expect(find.text('JSON 来源'), findsOneWidget);
      expect(
        await RuleScript.evaluate(
          "key+':'+page+':'+result.toUpperCase()",
          'ok',
          key: '测试',
          page: 3,
        ),
        '测试:3:OK',
      );
      expect(
        await RuleScript.evaluate(
          "java.base64Decode(java.base64Encode(result))",
          '完整正文',
        ),
        '完整正文',
      );
      expect(
        await RuleScript.evaluate(
          "java.getStringList('a@href').get(1)",
          '<a href="/1">一</a><a href="/2">二</a>',
        ),
        '/2',
      );
      expect(
        await RuleScript.evaluate(
          'result.length',
          List.filled(2 * 1024 * 1024, 'x').join(),
        ),
        2 * 1024 * 1024,
      );
      for (var i = 0; i < 10; i++) {
        expect(await RuleScript.evaluate('page', '', page: i), i);
      }
      const evaluator = RuleEvaluator();
      expect(
        await evaluator.text(
          '<div class="book"><a>完整</a></div><div>其他</div>',
          '.book:has(a)@text',
        ),
        '完整',
      );
      expect(
        await RuleScript.evaluate(
          "typeof Packages+':'+typeof java.lang+':'+typeof fetch",
          '',
        ),
        'undefined:undefined:undefined',
      );
      await expectLater(
        RuleScript.evaluate('while(true){}', ''),
        throwsA(anything),
      );
      expect(await RuleScript.evaluate("'仍可阅读'", ''), '仍可阅读');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'history deletion and cache cleanup use real Android storage and preserve reading position',
    (tester) async {
      const source = 'local', id = 'cleanup-integration-fixture-86';
      final row = {'source': source, 'work_id': id, 'title': '足迹清理测试'};
      await LocalBookshelf.save(row);
      await LocalBookshelf.save(row, recent: true);
      await ReadingProgressCache.write(
        ReadingProgress(
          source: source,
          workId: id,
          chapterId: '20',
          pageIndex: 2,
          updatedAt: DateTime.now(),
        ),
      );
      addTearDown(() async {
        await LocalBookshelf.remove(source, id);
        await LocalBookshelf.removeRecent(source, id);
        await (await SharedPreferences.getInstance()).remove(
          ReadingProgressCache.storageKey(source, id),
        );
      });
      await app.main();
      await tester.pumpAndSettle();
      await tester.tap(find.text('书架').last);
      await tester.pumpAndSettle();
      expect(find.text('足迹清理测试'), findsOneWidget);
      await tester.tap(find.byTooltip('删除阅读足迹').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(find.text('足迹清理测试'), findsOneWidget);
      await tester.tap(find.byTooltip('删除阅读足迹').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      expect(
        (await LocalBookshelf.list(recent: true)).any((b) => b.workId == id),
        isFalse,
      );
      expect((await LocalBookshelf.list()).any((b) => b.workId == id), isTrue);
      expect((await ReadingProgressCache.read(source, id))!.pageIndex, 2);
      const imageUrl = 'https://cache-cleanup.example.com/fixture.png';
      await ContentCacheManager.instance.putFile(
        imageUrl,
        Uint8List.fromList([1, 2, 3]),
      );
      await tester.tap(find.text('我的').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('缓存管理'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('缓存管理'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('清理所选缓存'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('清理所选缓存'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('清理'));
      await tester.pumpAndSettle();
      expect(
        await ContentCacheManager.instance.getFileFromCache(imageUrl),
        isNull,
      );
      expect((await ReadingProgressCache.read(source, id))!.chapterId, '20');
      expect(find.textContaining('清理未完成'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'update reminder opt-out persists, local startup is silent and manual check stays available',
    (tester) async {
      final previousErrorBuilder = ErrorWidget.builder;
      addTearDown(() => ErrorWidget.builder = previousErrorBuilder);
      final prefs = await SharedPreferences.getInstance();
      final previous = prefs.getBool(AppUpdateStore.reminderPreference);
      addTearDown(() async {
        if (previous == null) {
          await prefs.remove(AppUpdateStore.reminderPreference);
        } else {
          await prefs.setBool(AppUpdateStore.reminderPreference, previous);
        }
      });
      await prefs.setBool(AppUpdateStore.reminderPreference, true);
      await app.main();
      await tester.pumpAndSettle();
      await tester.tap(find.text('我的').last);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('应用更新'),
        350,
        scrollable: find
            .descendant(
              of: find.byType(CommunitySpacePage),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.tap(find.text('应用更新'));
      await tester.pumpAndSettle();
      expect(find.byType(AppUpdatePage), findsOneWidget);
      await tester.scrollUntilVisible(
        find.byType(SwitchListTile),
        300,
        scrollable: find
            .descendant(
              of: find.byType(AppUpdatePage),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.tap(find.byType(SwitchListTile));
      await tester.pumpAndSettle();
      expect(prefs.getBool(AppUpdateStore.reminderPreference), false);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await app.main();
      await tester.pumpAndSettle();
      expect(find.text('我的书库'), findsOneWidget);
      final store = tester.element(find.text('我的书库')).read<AppUpdateStore>();
      await store.ready;
      expect(store.remindersEnabled, false);
      expect(
        store.result,
        isNull,
        reason: 'disabled startup performs no update check',
      );
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.textContaining('发现新版本'), findsNothing);
      await tester.tap(find.text('我的').last);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('应用更新'),
        350,
        scrollable: find
            .descendant(
              of: find.byType(CommunitySpacePage),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.tap(find.text('应用更新'));
      await tester.pumpAndSettle();
      expect(find.byType(AppUpdatePage), findsOneWidget);
      expect(
        store.result,
        isNotNull,
        reason: 'manual entry checks even when reminders are disabled',
      );
      expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        false,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
