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
}
