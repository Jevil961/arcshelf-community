import 'package:arcshelf/core/session.dart';
import 'package:arcshelf/core/theme.dart';
import 'package:arcshelf/screens/search_page.dart';
import 'package:arcshelf/stores/content_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

void main() {
  for (final keyboard in [false, true]) {
    testWidgets(
      'small search screen stays usable with enlarged text and keyboard=$keyboard',
      (tester) async {
        tester.view.physicalSize = const Size(320, 568);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final content = ContentStore();
        final session = AppSession();
        addTearDown(content.dispose);
        addTearDown(session.dispose);
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<ContentStore>.value(value: content),
              ChangeNotifierProvider<AppSession>.value(value: session),
            ],
            child: MaterialApp(
              theme: ArcShelfTheme.light,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: const TextScaler.linear(1.4),
                  viewInsets: EdgeInsets.only(bottom: keyboard ? 260 : 0),
                ),
                child: child!,
              ),
              home: const SearchPage(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(TextField).hitTestable(), findsOneWidget);
        expect(find.text('搜索').hitTestable(), findsWidgets);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
}
