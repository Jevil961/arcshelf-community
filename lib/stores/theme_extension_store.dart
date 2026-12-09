import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import '../models/theme_extension.dart';
import '../models/ui_package.dart';

class InstalledTheme {
  InstalledTheme(this.theme, this.hash, {this.publisher = '', this.package});
  final AppearanceTheme theme;
  final String hash;
  final UiPackage? package;

  /// Empty for explicit local imports, otherwise owner/repository#plugin-id.
  final String publisher;
  Map<String, dynamic> toJson() => {
    'theme': theme.json,
    'hash': hash,
    'publisher': publisher,
    if (package != null) 'package': package!.json,
  };
}

/// Themes have their own registry; operations never touch reading data.
class ThemeExtensionStore extends ChangeNotifier {
  ThemeExtensionStore({
    Future<Directory> Function()? directory,
    Future<int> Function()? hostBuild,
  }) : _directory = directory ?? getApplicationDocumentsDirectory,
       _hostBuild =
           hostBuild ??
           (() async =>
               int.tryParse((await PackageInfo.fromPlatform()).buildNumber) ??
               0);
  static final instance = ThemeExtensionStore();
  final Future<Directory> Function() _directory;
  final Future<int> Function() _hostBuild;
  Future<void>? _starting;
  Future<void> _tail = Future.value();
  List<InstalledTheme> _records = const [];
  String? _activeId;
  List<InstalledTheme>? _previous;
  String? _previousActive;
  bool get canUndo => _previous != null;
  int clientBuild = 0;
  String? error;
  List<InstalledTheme> get records => _records;
  InstalledTheme? get active {
    for (final record in _records) {
      if (record.theme.id == _activeId) return record;
    }
    return null;
  }

  InstalledTheme? find(String id) {
    for (final record in records) {
      if (record.theme.id == id) return record;
    }
    return null;
  }

  Future<File> _file() async =>
      File('${(await _directory()).path}/theme-extensions/registry.json');
  Future<void> start() => _starting ??= () async {
    try {
      clientBuild = await _hostBuild();
      final file = await _file(), backup = File('${(await _file()).path}.bak');
      if (!await file.exists() && await backup.exists()) {
        await backup.rename(file.path);
      }
      if (await file.exists()) {
        final data =
            jsonDecode(await file.readAsString()) as Map<String, dynamic>;
        if (data['format'] != 1 || data['themes'] is! List) {
          throw const FormatException('主题设置格式无效');
        }
        final loaded = <InstalledTheme>[];
        for (final raw in data['themes'] as List) {
          try {
            final theme = AppearanceTheme.parse(jsonEncode(raw['theme']));
            final hash = raw['hash'] as String;
            final publisher = raw['publisher'] as String;
            _publisher(publisher);
            if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(hash) ||
                loaded.any((r) => r.theme.id == theme.id) ||
                theme.minHostBuild > clientBuild) {
              throw const FormatException('主题记录不兼容');
            }
            loaded.add(
              InstalledTheme(
                theme,
                hash,
                publisher: publisher,
                package: raw['package'] == null
                    ? null
                    : UiPackage.parse(jsonEncode(raw['package'])),
              ),
            );
          } catch (_) {
            error = '部分主题无法读取，已恢复默认外观';
          }
        }
        _records = _resolve(loaded);
        _activeId = data['active'] as String?;
        try {
          final old = data['previous'] as Map<String, dynamic>?;
          if (old != null) {
            _previous = _resolve([
              for (final raw in old['themes'] as List)
                InstalledTheme(
                  AppearanceTheme.parse(jsonEncode(raw['theme'])),
                  raw['hash'] as String,
                  publisher: raw['publisher'] as String,
                  package: raw['package'] == null
                      ? null
                      : UiPackage.parse(jsonEncode(raw['package'])),
                ),
            ]);
            _previousActive = old['active'] as String?;
          }
        } catch (_) {
          _previous = null;
        }
      }
    } catch (_) {
      error = '主题设置未能读取，当前使用默认外观';
    }
    notifyListeners();
  }();

  List<InstalledTheme> _resolve(List<InstalledTheme> records) {
    final resolved = <String, InstalledTheme>{};
    final visiting = <String>{};
    InstalledTheme visit(String id, int depth) {
      if (resolved.containsKey(id)) return resolved[id]!;
      if (depth >= 8 || !visiting.add(id))
        throw const FormatException('模板继承循环或层级超过 8 层');
      final record = records.where((r) => r.theme.id == id).firstOrNull;
      if (record == null) throw FormatException('请先安装父模板：$id');
      final pack = record.package;
      AppearanceTheme theme = record.theme;
      if (pack != null) {
        final parent = pack.parent == null
            ? null
            : visit(pack.parent!, depth + 1);
        if (parent != null && parent.package == null)
          throw const FormatException('父模板必须是界面包');
        theme = pack.resolve(parent?.theme);
      }
      if (theme.minHostBuild > clientBuild)
        throw const FormatException('请先更新 ArcShelf，再安装这个界面包');
      visiting.remove(id);
      return resolved[id] = InstalledTheme(
        theme,
        record.hash,
        publisher: record.publisher,
        package: pack,
      );
    }

    return List.unmodifiable([
      for (final record in records) visit(record.theme.id, 0),
    ]);
  }

  InstalledTheme _draft(String text, String hash, String publisher) {
    final data = jsonDecode(text);
    if (data is Map && data.containsKey('arcshelf_ui')) {
      final pack = UiPackage.parse(text);
      return InstalledTheme(
        pack.resolve(pack.parent == null ? null : find(pack.parent!)?.theme),
        hash,
        publisher: publisher,
        package: pack,
      );
    }
    return InstalledTheme(
      AppearanceTheme.parse(text),
      hash,
      publisher: publisher,
    );
  }

  Future<AppearanceTheme> previewDocument(String text) async {
    await start();
    final draft = _draft(text, '', '');
    return _resolve([
      for (final r in records)
        if (r.theme.id != draft.theme.id) r,
      draft,
    ]).last.theme;
  }

  Future<String> decodePackage(List<int> bytes) =>
      Isolate.run(() => UiPackage.decode(bytes));
  Future<AppearanceTheme> previewPackage(List<int> bytes) async =>
      previewDocument(await decodePackage(bytes));

  Future<void> installPackage(
    List<int> bytes, {
    String publisher = '',
    String? expectedHash,
    String? expectedId,
    int? expectedVersion,
    int? expectedMinBuild,
  }) async {
    final hash = sha256.convert(bytes).toString();
    final text = await decodePackage(bytes);
    await _install(
      text,
      hash: hash,
      publisher: publisher,
      expectedHash: expectedHash,
      expectedId: expectedId,
      expectedVersion: expectedVersion,
      expectedMinBuild: expectedMinBuild,
    );
  }

  static void _publisher(String publisher) {
    if (publisher.isNotEmpty &&
        !RegExp(
          r'^[a-z0-9][a-z0-9-]{0,38}/[a-z0-9_.-]{1,100}#[a-z][a-z0-9_-]{0,63}$',
        ).hasMatch(publisher)) {
      throw const FormatException('主题发布者标识无效');
    }
  }

  Future<T> _serial<T>(Future<T> Function() action) {
    final previous = _tail, done = Completer<void>();
    _tail = done.future;
    return () async {
      await previous;
      await start();
      try {
        return await action();
      } finally {
        done.complete();
      }
    }();
  }

  Future<void> _save(List<InstalledTheme> next, String? active) async {
    next = _resolve(next);
    final file = await _file();
    await file.parent.create(recursive: true);
    final pending = File('${file.path}.pending'),
        backup = File('${file.path}.bak');
    await pending.writeAsString(
      jsonEncode({
        'format': 1,
        'active': active,
        'themes': next.map((r) => r.toJson()).toList(),
        'previous': {
          'active': _activeId,
          'themes': _records.map((r) => r.toJson()).toList(),
        },
      }),
      flush: true,
    );
    if (await backup.exists()) await backup.delete();
    if (await file.exists()) await file.rename(backup.path);
    try {
      await pending.rename(file.path);
    } catch (_) {
      if (await backup.exists()) await backup.rename(file.path);
      rethrow;
    }
    _previous = _records;
    _previousActive = _activeId;
    _records = List.unmodifiable(next);
    _activeId = active;
    error = null;
    notifyListeners();
    // A cleanup failure must not report a successful commit as a failed install.
    try {
      if (await backup.exists()) await backup.delete();
    } catch (_) {}
  }

  Future<void> install(
    String text, {
    String publisher = '',
    String? expectedHash,
    String? expectedId,
    int? expectedVersion,
    int? expectedMinBuild,
  }) => _install(
    text,
    publisher: publisher,
    expectedHash: expectedHash,
    expectedId: expectedId,
    expectedVersion: expectedVersion,
    expectedMinBuild: expectedMinBuild,
  );

  Future<void> _install(
    String text, {
    String publisher = '',
    String? hash,
    String? expectedHash,
    String? expectedId,
    int? expectedVersion,
    int? expectedMinBuild,
  }) => _serial(() async {
    _publisher(publisher);
    hash ??= sha256.convert(utf8.encode(text)).toString();
    final draft = _draft(text, hash!, publisher), theme = draft.theme;
    if ((expectedHash != null && expectedHash != hash) ||
        (expectedId != null && expectedId != theme.id) ||
        (expectedVersion != null && expectedVersion != theme.versionCode) ||
        (expectedMinBuild != null && expectedMinBuild != theme.minHostBuild)) {
      throw const FormatException('主题文件与市场资料不一致，请刷新后重试');
    }
    if (theme.minHostBuild > clientBuild) {
      throw const FormatException('请先更新 ArcShelf，再安装这个主题');
    }
    final old = find(theme.id);
    if (old != null) {
      if (old.publisher != publisher) {
        throw const FormatException('主题 ID 已由其他来源使用，请先手动移除旧主题');
      }
      if (theme.versionCode < old.theme.versionCode ||
          (theme.versionCode == old.theme.versionCode &&
              hash != old.hash &&
              !(draft.package != null &&
                  old.package != null &&
                  draft.package!.sameDocument(old.package!)))) {
        throw const FormatException('主题版本倒退或同一版本文件已变化');
      }
    }
    await _save([
      for (final record in records)
        if (record.theme.id != theme.id) record,
      draft,
    ], _activeId);
  });

  Future<void> activate(String? id) => _serial(() async {
    if (id == _activeId) return;
    if (id != null && find(id) == null) throw StateError('主题尚未安装');
    await _save(records, id);
  });

  Future<void> remove(String id) => _serial(() async {
    if (records.any((r) => r.package?.parent == id))
      throw const FormatException('请先移除或改为独立包后再移除父模板');
    await _save(
      records.where((r) => r.theme.id != id).toList(),
      _activeId == id ? null : _activeId,
    );
  });

  Future<void> undo() => _serial(() async {
    final previous = _previous;
    if (previous == null) return;
    await _save(previous, _previousActive);
  });
}
