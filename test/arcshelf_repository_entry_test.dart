import 'package:arcshelf/core/theme.dart';
import 'package:arcshelf/screens/plugin_repositories_page.dart';
import 'package:arcshelf/services/arcshelf_plugin_repository.dart';
import 'package:arcshelf/services/plugin_repository.dart';
import 'package:arcshelf/stores/plugin_repository_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// The real store's signature and host checks are exercised separately. This
// fixture isolates the user's consent and navigation from disk and networking.
class _RepositoryUiStore extends PluginRepositoryStore {
  int prepared = 0;
  int added = 0;
  final entries = <UserPluginRepository>[];

  @override
  List<UserPluginRepository> get repositories => List.unmodifiable(entries);

  @override
  Future<PluginRepositoryDescriptor> prepare(String input) async {
    expect(input, arcShelfPluginRepositoryInput);
    prepared++;
    return PluginRepositoryDescriptor(arcShelfPluginRepositoryUrl, {
      'repository_version': 1,
      'name': 'ArcShelf Extensions',
      'homepage': arcShelfPluginRepositoryHomepage,
      'key_id': 'arcshelf-community-2026',
      'public_key': 'T94yLopZOSYdwcUjrrhdUhKRkxoISV60lFf7/Hl9Kn0=',
      'indexes': {
        'com.arcshelf.community': 'https://example.com/index.community.json',
      },
    });
  }

  @override
  Future<void> add(PluginRepositoryDescriptor descriptor) async {
    added++;
    entries.add(UserPluginRepository(descriptor: descriptor));
    notifyListeners();
  }
}

void main() {
  testWidgets(
    'repository shortcut waits for consent and preserves navigation',
    (tester) async {
      final store = _RepositoryUiStore();
      addTearDown(store.dispose);
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: ArcShelfTheme.light,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.5)),
            child: child!,
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => PluginRepositoriesPage(store: store),
                  ),
                ),
                child: const Text('打开仓库'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开仓库'));
      await tester.pumpAndSettle();
      expect(store.prepared, 0);
      expect(store.added, 0);
      await tester.ensureVisible(find.text('添加 ArcShelf 仓库'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('添加 ArcShelf 仓库'));
      await tester.pumpAndSettle();
      expect(store.prepared, 1);
      expect(store.added, 0);
      expect(find.text(arcShelfPluginRepositoryFingerprint), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, '取消'));
      await tester.pumpAndSettle();
      expect(store.added, 0);
      expect(find.byType(PluginRepositoriesPage), findsOneWidget);
      await tester.ensureVisible(find.text('添加 ArcShelf 仓库'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('添加 ArcShelf 仓库'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('信任并添加'));
      await tester.tap(find.widgetWithText(FilledButton, '信任并添加'));
      await tester.pumpAndSettle();
      expect(store.added, 1);
      expect(find.text('添加 ArcShelf 仓库'), findsNothing);
      expect(find.byType(PluginRepositoriesPage), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
