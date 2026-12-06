import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'app.dart';
import 'core/session.dart';
import 'core/storage/offline_store.dart';
import 'core/system_ui_controller.dart';
import 'stores/app_update_store.dart';
import 'services/update_service.dart';
import 'stores/bookshelf_store.dart';
import 'stores/content_store.dart';
import 'stores/download_store.dart';
import 'stores/library_store.dart';
import 'stores/reader_store.dart';
import 'stores/apk_plugin_store.dart';
import 'stores/json_plugin_store.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    for (final entry in const {
      'ArcShelf Community — PolyForm Noncommercial 1.0.0':
          'ArcShelf-Noncommercial-1.0.0.txt',
      'ArcShelf — historical MIT grant through 3.0.4':
          'ArcShelf-MIT-through-3.0.4.txt',
      'Mozilla Rhino': 'Rhino-MPL-2.0.txt',
      'jsoup': 'jsoup-MIT.txt',
    }.entries) {
      yield LicenseEntryWithLineBreaks([
        entry.key,
      ], await rootBundle.loadString('assets/licenses/${entry.value}'));
    }
  });
  await SystemChrome.setPreferredOrientations(
    AppSystemUiController.mainOrientations,
  );
  final session = AppSession();
  await session.init();
  await JsonPluginStore.instance.start();
  await ApkPluginStore.instance.start();
  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: session),
        ChangeNotifierProvider(
          create: (_) => AppUpdateStore(
            checker: () => UpdateService.checkDetailed(session),
          ),
        ),
        ChangeNotifierProvider(
          create: (context) {
            final store = ContentStore(session: session);
            JsonPluginStore.instance.onApplied = store.applyPluginChanges;
            ApkPluginStore.instance.onApplied = store.applyPluginChanges;
            return store;
          },
        ),
        ChangeNotifierProvider.value(value: LibraryStore.instance),
        ChangeNotifierProvider(
          create: (context) {
            final downloads = DownloadStore(
              session,
              onLibraryRefresh: () => context.read<LibraryStore>().refresh(),
            );
            WidgetsBinding.instance.addPostFrameCallback((_) async {
              await OfflineStore.instance.init(
                preferredRoot: session.downloadPath.isEmpty
                    ? null
                    : session.downloadPath,
              );
              await downloads.restore();
            });
            return downloads;
          },
        ),
        ChangeNotifierProvider(create: (_) => ReaderStore()),
        ChangeNotifierProvider(create: (_) => BookshelfStore()),
      ],
      child: const ArcShelfApp(),
    ),
  );
}
