import 'dart:io';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:flutter/foundation.dart' show compute;

import '../../models/models.dart';
import 'offline_db.dart';
import 'storage_backend.dart';
import '../../services/user_data_events.dart';

/// 离线内容仓库
///
/// - 元数据存 SQLite（应用私有 databases 目录，与下载根分离）
/// - 文件路径在库中优先存**相对 [root] 的路径**，读取时再拼绝对路径
/// - 换目录后会尝试把旧绝对路径重解析到新 root 下
class OfflineStore {
  OfflineStore._();
  static final OfflineStore instance = OfflineStore._();

  Directory? _root;
  bool _initialized = false;

  /// 非空时覆盖默认应用内路径
  String? _customRootOverride;
  Future<void>? _initFuture;

  /// 默认应用内离线根目录（绝对路径）
  static Future<String> defaultRootPath() async {
    final appDir = await getApplicationDocumentsDirectory();
    return p.join(appDir.path, 'arcshelf_offline');
  }

  /// 外部应用专属目录下的 ArcShelf 文件夹（无需额外存储权限）
  static Future<String?> externalAppRootPath() async {
    try {
      final ext = await getExternalStorageDirectory();
      if (ext == null) return null;
      return p.join(ext.path, 'arcshelf_offline');
    } catch (_) {
      return null;
    }
  }

  /// 应用自定义根目录并重新初始化。
  /// [absolutePath] 为空则恢复默认应用内路径。
  Future<void> applyRootPath(String? absolutePath) async {
    final next = (absolutePath ?? '').trim();
    _customRootOverride = next.isEmpty ? null : next;
    _initialized = false;
    _initFuture = null;
    await init();
  }

  Future<void> init({String? preferredRoot}) async {
    // 合并并发 init，避免竞态下多次建连
    final inflight = _initFuture;
    if (inflight != null) {
      await inflight;
      // 若调用方带来了新路径，再应用一次
      if (preferredRoot != null) {
        final t = preferredRoot.trim();
        final want = t.isEmpty ? null : t;
        if (want != _customRootOverride ||
            (want != null && _root?.path != want)) {
          _customRootOverride = want;
          _initialized = false;
          _initFuture = null;
          return init();
        }
      }
      return;
    }
    _initFuture = _doInit(preferredRoot: preferredRoot);
    try {
      await _initFuture;
    } finally {
      _initFuture = null;
    }
  }

  Future<void> _doInit({String? preferredRoot}) async {
    if (preferredRoot != null) {
      final t = preferredRoot.trim();
      _customRootOverride = t.isEmpty ? null : t;
    }
    final override = _customRootOverride;
    final nextPath = (override != null && override.isNotEmpty)
        ? override
        : await defaultRootPath();

    if (_initialized && _root != null && _root!.path == nextPath) {
      return;
    }

    final prevPath = _root?.path;
    _root = Directory(nextPath);
    try {
      if (!await _root!.exists()) await _root!.create(recursive: true);
    } on FileSystemException {
      // A removed SD card must not make books on other registered roots
      // unreadable. Downloads validate their selected destination separately.
      _root = Directory(await defaultRootPath());
      await _root!.create(recursive: true);
    }
    // 标记文件，便于诊断
    try {
      await File(p.join(_root!.path, '.arcshelf_root')).writeAsString(
        'root=${_root!.path}\nupdated=${DateTime.now().toIso8601String()}\n',
      );
    } catch (_) {}

    await OfflineDb.instance();
    // 换路径后：把仍指向旧 root 的绝对路径改写为相对路径（若新位置存在）
    if (prevPath != null &&
        prevPath != nextPath &&
        StorageLocations.instance.locations.isEmpty) {
      await _rebaseStoredPaths(fromRoot: prevPath, toRoot: nextPath);
    }
    await _normalizeAbsolutePathsToRelative();
    await _sanitizeInvalidPathMetadata();
    _initialized = true;
  }

  Directory get root {
    if (_root == null) {
      throw StateError(
        'OfflineStore 未初始化，请先 await OfflineStore.instance.init()',
      );
    }
    return _root!;
  }

  String get rootPath => root.path;
  bool get isReady => _initialized && _root != null;

  Future<void> _ensureReady() async {
    if (!isReady) await init();
  }

  /// 存库：优先相对 root 的路径
  String _toStoredPath(String absolute) {
    final rootP = root.path;
    final normAbs = p.normalize(absolute);
    final normRoot = p.normalize(rootP);
    if (normAbs == normRoot || p.isWithin(normRoot, normAbs)) {
      return p.relative(normAbs, from: normRoot);
    }
    return absolute;
  }

  /// 读库：相对路径拼 root；绝对路径不存在时尝试重映射
  String _resolveStoredPath(String stored) {
    if (stored.startsWith('arcshelf-storage:')) return stored;
    if (stored.isEmpty) return stored;
    if (!p.isAbsolute(stored)) {
      final candidate = p.normalize(p.join(root.path, stored));
      return _isInsideRoot(candidate) ? candidate : '';
    }
    if (!_isInsideRoot(stored)) return '';
    return stored;
  }

  bool _isInsideRoot(String target) {
    return isPathInsideRoot(root.path, target) ||
        StorageLocations.instance.locations
            .where((l) => !l.documentTree)
            .any((l) => isPathInsideRoot(l.root, target));
  }

  static bool isPathInsideRoot(String rootPath, String target) {
    final normalizedRoot = p.normalize(p.absolute(rootPath));
    final normalizedTarget = p.normalize(p.absolute(target));
    return normalizedTarget == normalizedRoot ||
        p.isWithin(normalizedRoot, normalizedTarget);
  }

  Future<void> _rebaseStoredPaths({
    required String fromRoot,
    required String toRoot,
  }) async {
    final db = await OfflineDb.instance();
    final rows = await db.query('offline_chapters');
    for (final row in rows) {
      final updates = <String, Object?>{};
      for (final key in ['text_path', 'image_dir']) {
        final v = (row[key] as String?) ?? '';
        if (v.isEmpty) continue;
        if (p.isAbsolute(v) &&
            (p.normalize(v) == p.normalize(fromRoot) ||
                p.isWithin(p.normalize(fromRoot), p.normalize(v)))) {
          final rel = p.relative(v, from: fromRoot);
          final neu = p.join(toRoot, rel);
          if (File(neu).existsSync() || Directory(neu).existsSync()) {
            updates[key] = p.relative(neu, from: toRoot);
          }
        }
      }
      if (updates.isNotEmpty) {
        await db.update(
          'offline_chapters',
          updates,
          where: 'source = ? AND work_id = ? AND chapter_id = ?',
          whereArgs: [row['source'], row['work_id'], row['chapter_id']],
        );
      }
    }
  }

  Future<void> _normalizeAbsolutePathsToRelative() async {
    final db = await OfflineDb.instance();
    final rootP = root.path;
    final rows = await db.query('offline_chapters');
    for (final row in rows) {
      final updates = <String, Object?>{};
      for (final key in ['text_path', 'image_dir']) {
        final v = (row[key] as String?) ?? '';
        if (v.isEmpty || !p.isAbsolute(v)) continue;
        final resolved = _resolveStoredPath(v);
        if (resolved.isNotEmpty &&
            (p.normalize(resolved) == p.normalize(rootP) ||
                p.isWithin(p.normalize(rootP), p.normalize(resolved)))) {
          updates[key] = p.relative(resolved, from: rootP);
        }
      }
      if (updates.isNotEmpty) {
        await db.update(
          'offline_chapters',
          updates,
          where: 'source = ? AND work_id = ? AND chapter_id = ?',
          whereArgs: [row['source'], row['work_id'], row['chapter_id']],
        );
      }
    }
  }

  /// 越界/非法旧路径不得触碰文件系统，并立即清除其“已下载”元数据。
  Future<void> _sanitizeInvalidPathMetadata() async {
    final db = await OfflineDb.instance();
    final rows = await db.query('offline_chapters');
    final affectedWorks = <(String, String)>{};
    for (final row in rows) {
      var invalid = false;
      for (final key in ['text_path', 'image_dir']) {
        final stored = (row[key] as String?) ?? '';
        if (stored.isNotEmpty && _resolveStoredPath(stored).isEmpty) {
          invalid = true;
          break;
        }
      }
      if (!invalid) continue;
      final source = row['source'] as String;
      final workId = row['work_id'] as String;
      await db.update(
        'offline_chapters',
        {'text_path': '', 'image_dir': '', 'image_count': 0, 'downloaded': 0},
        where: 'source = ? AND work_id = ? AND chapter_id = ?',
        whereArgs: [source, workId, row['chapter_id']],
      );
      affectedWorks.add((source, workId));
    }
    for (final work in affectedWorks) {
      await _bumpWorkDownloadedCount(work.$1, work.$2);
    }
  }

  // ─── 作品 ────────────────────────────────────────────

  Future<void> saveWork(Work work) async {
    await _ensureReady();
    final db = await OfflineDb.instance();
    final now = DateTime.now().millisecondsSinceEpoch;
    final actualDownloaded =
        Sqflite.firstIntValue(
          await db.rawQuery(
            'SELECT COUNT(*) FROM offline_chapters '
            'WHERE source = ? AND work_id = ? AND downloaded = 1',
            [work.source, work.workId],
          ),
        ) ??
        0;
    await db.insert('offline_works', {
      'source': work.source,
      'work_id': work.workId,
      'title': work.title,
      'author': work.author,
      'cover': work.cover,
      'status': work.status,
      'description': work.description,
      'tags': work.tags.join(','),
      'content_type': work.contentType == ContentType.comic ? 'comic' : 'novel',
      'chapter_count': work.chapterCount,
      'downloaded_chapters': actualDownloaded,
      'created_at': now,
      'updated_at': now,
    }, conflictAlgorithm: ConflictAlgorithm.replace);

    // The provider's work chapter list is the authoritative global order.
    // Repair rows written by older clients which used the position inside one
    // download batch (range/descending downloads therefore collided or ran in
    // reverse). A batch keeps large catalogues inexpensive.
    if (work.chapters.isNotEmpty) {
      final batch = db.batch();
      for (var i = 0; i < work.chapters.length; i++) {
        final chapter = work.chapters[i];
        batch.update(
          'offline_chapters',
          {'chapter_index': i, 'title': chapter.title},
          where: 'source = ? AND work_id = ? AND chapter_id = ?',
          whereArgs: [work.source, work.workId, chapter.id],
        );
      }
      await batch.commit(noResult: true);
    }
  }

  Future<Work?> getWork(String source, String workId) async {
    await _ensureReady();
    final db = await OfflineDb.instance();
    final list = await db.query(
      'offline_works',
      where: 'source = ? AND work_id = ?',
      whereArgs: [source, workId],
      limit: 1,
    );
    if (list.isEmpty) return null;
    return _rowToWork(list.first);
  }

  Future<List<Work>> listWorks() async {
    await _ensureReady();
    final db = await OfflineDb.instance();
    final list = await db.query('offline_works', orderBy: 'updated_at DESC');
    return list.map(_rowToWork).toList();
  }

  /// Registers a completely parsed local book in one SQLite transaction. No
  /// partially imported work becomes visible, and a duplicate preserves its
  /// original chapter IDs, files and reading position.
  Future<Work> commitLocalImport(
    Map<String, dynamic> data,
    Directory stage,
  ) async {
    await _ensureReady();
    final work = Work.fromJson(data);
    if (work.source != 'local' ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(work.workId) ||
        work.chapters.isEmpty) {
      throw const FormatException('本地图书元数据无效');
    }
    final stagingRoot = p.join(root.path, '.imports');
    if (!p.isWithin(stagingRoot, p.normalize(p.absolute(stage.path))) ||
        await FileSystemEntity.isLink(stage.path)) {
      throw const FormatException('本地图书暂存路径无效');
    }
    final old = await getWork(work.source, work.workId);
    if (old != null) return old;
    final target = (await chapterDirectory(
      work.source,
      work.workId,
      work.chapters.first.id,
    )).parent;
    final previous = Directory('${target.path}.import-previous');
    await target.parent.create(recursive: true);
    if (await previous.exists()) await previous.delete(recursive: true);
    if (await target.exists()) await target.rename(previous.path);
    await stage.rename(target.path);
    try {
      final db = await OfflineDb.instance();
      final now = DateTime.now().millisecondsSinceEpoch;
      await db.transaction((txn) async {
        await txn.insert('offline_works', {
          'source': work.source,
          'work_id': work.workId,
          'title': work.title,
          'author': work.author,
          'cover': work.cover,
          'status': work.status,
          'description': work.description,
          'tags': '',
          'content_type': work.contentType == ContentType.comic
              ? 'comic'
              : 'novel',
          'chapter_count': work.chapters.length,
          'downloaded_chapters': work.chapters.length,
          'created_at': now,
          'updated_at': now,
        });
        final batch = txn.batch();
        final rawChapters = data['chapters'] as List;
        for (var i = 0; i < work.chapters.length; i++) {
          final chapter = work.chapters[i];
          final directory = Directory(
            p.join(target.path, storageSegmentForId(chapter.id)),
          );
          if (!await directory.exists()) {
            throw const FormatException('本地章节文件缺失');
          }
          batch.insert('offline_chapters', {
            'source': work.source,
            'work_id': work.workId,
            'chapter_id': chapter.id,
            'title': chapter.title,
            'chapter_index': i,
            'content_type': work.contentType == ContentType.comic
                ? 'comic'
                : 'novel',
            'text_path': work.contentType == ContentType.novel
                ? _toStoredPath(p.join(directory.path, 'content.txt'))
                : '',
            'image_dir': work.contentType == ContentType.comic
                ? _toStoredPath(directory.path)
                : '',
            'image_count': (rawChapters[i] as Map)['images'] ?? 0,
            'downloaded': 1,
            'created_at': now,
          });
        }
        await batch.commit(noResult: true);
      });
    } catch (_) {
      if (await target.exists()) await target.rename(stage.path);
      if (await previous.exists()) await previous.rename(target.path);
      rethrow;
    }
    if (await previous.exists()) await previous.delete(recursive: true);
    if (StorageLocations.instance.locations.isNotEmpty &&
        StorageLocations.instance.current.documentTree) {
      await relocateWork(
        work.source,
        work.workId,
        StorageLocations.instance.current,
      );
    }
    UserDataEvents.changed();
    return work;
  }

  String? localCoverPath(String value) {
    final uri = Uri.tryParse(value);
    if (_root == null ||
        uri?.scheme != 'local' ||
        uri?.path != '/cover' ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(uri?.host ?? '')) {
      return null;
    }
    final parts = [
      'v2',
      storageSegmentForId('local'),
      storageSegmentForId(uri!.host),
      'cover',
    ];
    final roots = [
      root.path,
      ...StorageLocations.instance.locations
          .where((l) => !l.documentTree)
          .map((l) => l.root),
    ];
    final path = roots
        .map((r) => p.joinAll([r, ...parts]))
        .firstWhere(
          (v) => File(v).existsSync(),
          orElse: () => p.joinAll([root.path, ...parts]),
        );
    return _isInsideRoot(path) ? path : null;
  }

  Future<void> deleteWork(String source, String workId) async {
    await _ensureReady();
    final db = await OfflineDb.instance();
    final chapters = await db.query(
      'offline_chapters',
      where: 'source = ? AND work_id = ?',
      whereArgs: [source, workId],
    );
    for (final row in chapters) {
      if (StorageRef.parse(
                row['text_path'] as String? ??
                    row['image_dir'] as String? ??
                    '',
              ) !=
              null ||
          (row['image_dir'] as String? ?? '').startsWith('arcshelf-storage:')) {
        await _removeStoredChapter(row);
        continue;
      }
      final textPath = _resolveStoredPath(row['text_path'] as String? ?? '');
      if (textPath.isNotEmpty) {
        final f = File(textPath);
        if (await f.exists()) await f.delete();
      }
      final imageDir = _resolveStoredPath(row['image_dir'] as String? ?? '');
      if (imageDir.isNotEmpty) {
        final d = Directory(imageDir);
        if (await d.exists()) await d.delete(recursive: true);
      }
    }
    await db.delete(
      'offline_chapters',
      where: 'source = ? AND work_id = ?',
      whereArgs: [source, workId],
    );
    await db.delete(
      'offline_works',
      where: 'source = ? AND work_id = ?',
      whereArgs: [source, workId],
    );
    if (source == 'local') {
      final directory = Directory(
        p.join(
          root.path,
          'v2',
          storageSegmentForId(source),
          storageSegmentForId(workId),
        ),
      );
      if (_isInsideRoot(directory.path) && await directory.exists()) {
        await directory.delete(recursive: true);
      }
    }
  }

  Work _rowToWork(Map<String, dynamic> row) {
    return Work(
      source: row['source'] as String,
      workId: row['work_id'] as String,
      title: row['title'] as String,
      author: row['author'] as String? ?? '',
      cover: row['cover'] as String? ?? '',
      status: row['status'] as String? ?? '',
      description: row['description'] as String? ?? '',
      tags: (row['tags'] as String? ?? '')
          .split(',')
          .where((s) => s.isNotEmpty)
          .toList(),
      contentType: row['content_type'] == 'novel'
          ? ContentType.novel
          : ContentType.comic,
      chapterCount: row['chapter_count'] as int? ?? 0,
    );
  }

  // ─── 章节 ────────────────────────────────────────────

  static String storageSegmentForId(String id) =>
      sha256.convert(utf8.encode(id)).toString();

  /// Pin legacy relative pointers before selecting another root. This never
  /// relocates files or infers a new path from a matching filename.
  Future<void> pinLegacyPaths() async {
    await _ensureReady();
    final db = await OfflineDb.instance();
    await db.transaction((txn) async {
      for (final row in await txn.query('offline_chapters')) {
        final values = <String, Object?>{};
        for (final field in ['text_path', 'image_dir']) {
          final value = row[field] as String? ?? '';
          if (value.isNotEmpty &&
              !value.startsWith('arcshelf-storage:') &&
              p.isRelative(value))
            values[field] = _resolveStoredPath(value);
        }
        if (values.isNotEmpty)
          await txn.update(
            'offline_chapters',
            values,
            where: 'source = ? AND work_id = ? AND chapter_id = ?',
            whereArgs: [row['source'], row['work_id'], row['chapter_id']],
          );
      }
    });
  }

  Future<List<(String, File)>> chapterFiles(Map<String, Object?> row) async {
    final text = row['text_path'] as String? ?? '';
    if (text.isNotEmpty)
      return [
        (
          'content.txt',
          await StorageLocations.instance.file(_resolveStoredPath(text)),
        ),
      ];
    final value = row['image_dir'] as String? ?? '';
    final ref = StorageRef.parse(value);
    if (ref != null) {
      final backend = StorageLocations.instance.backend(ref.location);
      final entries = await backend.list(ref.path);
      final names =
          entries
              .where((e) => e['directory'] != true)
              .map((e) => e['name'] as String)
              .toList()
            ..sort();
      return [
        for (final n in names) (n, await backend.materialize('${ref.path}/$n')),
      ];
    }
    final dir = Directory(_resolveStoredPath(value));
    if (!await dir.exists()) throw StateError('图书所在目录不可用');
    final files = await dir
        .list(followLinks: false)
        .where((e) => e is File)
        .cast<File>()
        .toList();
    files.sort((a, b) => a.path.compareTo(b.path));
    return files.map((f) => (p.basename(f.path), f)).toList();
  }

  Future<void> _removeStoredChapter(Map<String, Object?> row) async {
    final raw = (row['text_path'] as String? ?? '').isNotEmpty
        ? row['text_path'] as String
        : row['image_dir'] as String? ?? '';
    final ref = StorageRef.parse(raw);
    if (ref != null) {
      final directory = row['content_type'] == 'novel'
          ? p.posix.dirname(ref.path)
          : ref.path;
      if (!directory.startsWith('ArcShelf/v3/')) throw StateError('离线目录边界校验失败');
      final backend = StorageLocations.instance.backend(ref.location);
      if (await backend.exists(directory)) await backend.delete(directory);
    } else if (raw.isNotEmpty) {
      final path = _resolveStoredPath(raw);
      final dir = row['content_type'] == 'novel'
          ? File(path).parent
          : Directory(path);
      if (!_isInsideRoot(dir.path) || dir.path == root.path)
        throw StateError('离线目录边界校验失败');
      if (await dir.exists()) await dir.delete(recursive: true);
    }
  }

  /// A unique destination plus one DB transaction makes interrupted copies
  /// invisible. The old pointers/files remain usable until the commit.
  Future<void> relocateWork(
    String source,
    String workId,
    StorageLocation location, {
    bool Function()? cancelled,
    void Function(String)? progress,
    String? onlyChapter,
  }) async {
    await _ensureReady();
    final db = await OfflineDb.instance();
    final rows = await db.query(
      'offline_chapters',
      where:
          'source = ? AND work_id = ? AND downloaded = 1${onlyChapter == null ? '' : ' AND chapter_id = ?'}',
      whereArgs: [source, workId, if (onlyChapter != null) onlyChapter],
    );
    final backend = StorageLocations.instance.backend(location.id);
    final prefix =
        'ArcShelf/v3/${storageSegmentForId(source)}/${storageSegmentForId(workId)}/${storageId()}';
    final changes = <(Map<String, Object?>, Map<String, Object?>)>[];
    var committed = false;
    try {
      for (final row in rows) {
        final raw = (row['text_path'] as String? ?? '').isNotEmpty
            ? row['text_path'] as String
            : row['image_dir'] as String? ?? '';
        if (StorageRef.parse(raw)?.location == location.id) continue;
        final directory =
            '$prefix/${storageSegmentForId(row['chapter_id'] as String)}';
        for (final (name, file) in await chapterFiles(row)) {
          if (cancelled?.call() == true) throw StateError('已取消迁移，原图书已保留');
          progress?.call('${row['title']} · $name');
          final target = '$directory/${checkedRelative(name)}';
          await backend.writeFromFile(target, file);
          final copied = await backend.materialize(target);
          final originalHash = await compute(storageFileHash, file.path);
          if (await copied.length() != await file.length() ||
              await compute(storageFileHash, copied.path) != originalHash)
            throw StateError('文件校验失败，原图书未更改');
        }
        String pointer(String path) => location.documentTree
            ? StorageRef(location.id, path).encoded
            : p.join(location.root, path);
        changes.add((
          row,
          {
            'text_path': row['content_type'] == 'novel'
                ? pointer('$directory/content.txt')
                : '',
            'image_dir': row['content_type'] == 'comic'
                ? pointer(directory)
                : '',
          },
        ));
      }
      if (cancelled?.call() == true) throw StateError('已取消迁移，原图书已保留');
      await db.transaction((txn) async {
        for (final (row, values) in changes) {
          await txn.update(
            'offline_chapters',
            values,
            where: 'source = ? AND work_id = ? AND chapter_id = ?',
            whereArgs: [source, workId, row['chapter_id']],
          );
        }
      });
      committed = true;
      for (final (row, _) in changes) {
        try {
          await _removeStoredChapter(row);
        } catch (_) {
          /* Recoverable old copy; never undo a committed destination. */
        }
      }
    } finally {
      if (!committed) {
        try {
          if (await backend.exists(prefix)) await backend.delete(prefix);
        } catch (_) {
          /* Unreferenced copy is safe to clean later. */
        }
      }
    }
  }

  /// 新版离线目录全部由不透明哈希段构成，原始远端 ID 不参与文件系统路径。
  Future<Directory> chapterDirectory(
    String source,
    String workId,
    String chapterId,
  ) async {
    await _ensureReady();
    final path = p.join(
      root.path,
      'v2',
      storageSegmentForId(source),
      storageSegmentForId(workId),
      storageSegmentForId(chapterId),
    );
    if (!_isInsideRoot(path)) throw StateError('离线章节路径越界');
    return Directory(path);
  }

  Future<Map<String, Object?>> _publishChapter(
    Directory directory,
    String source,
    String workId,
    ChapterRef chapter,
    bool novel,
    bool Function()? cancelled,
  ) async {
    final manager = StorageLocations.instance;
    if (cancelled?.call() == true) throw const StorageWriteCancelled();
    if (manager.locations.isEmpty || !manager.current.documentTree) {
      return {
        'text_path': novel
            ? _toStoredPath(p.join(directory.path, 'content.txt'))
            : '',
        'image_dir': novel ? '' : _toStoredPath(directory.path),
      };
    }
    final location = manager.current;
    final backend = manager.backend(location.id);
    final prefix =
        'ArcShelf/v3/${storageSegmentForId(source)}/${storageSegmentForId(workId)}/${storageSegmentForId(chapter.id)}/${storageId()}';
    var complete = false;
    try {
      await for (final file in directory.list(followLinks: false)) {
        if (file is! File) continue;
        if (cancelled?.call() == true) throw const StorageWriteCancelled();
        final path = '$prefix/${p.basename(file.path)}';
        await backend.writeFromFile(path, file);
        final copied = await backend.materialize(path);
        if (await copied.length() != await file.length() ||
            await compute(storageFileHash, copied.path) !=
                await compute(storageFileHash, file.path)) {
          throw StateError('保存文件校验失败，章节尚未完成');
        }
      }
      if (cancelled?.call() == true) throw const StorageWriteCancelled();
      complete = true;
      return {
        'text_path': novel
            ? StorageRef(location.id, '$prefix/content.txt').encoded
            : '',
        'image_dir': novel ? '' : StorageRef(location.id, prefix).encoded,
      };
    } finally {
      if (!complete) {
        try {
          if (await backend.exists(prefix)) await backend.delete(prefix);
        } catch (_) {}
      }
    }
  }

  Future<void> _commitChapter(Map<String, Object?> row) async {
    final db = await OfflineDb.instance();
    await db.transaction((txn) async {
      await txn.insert(
        'offline_chapters',
        row,
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await txn.rawUpdate(
        'UPDATE offline_works SET downloaded_chapters = '
        '(SELECT COUNT(*) FROM offline_chapters WHERE source = ? AND work_id = ? AND downloaded = 1), updated_at = ? '
        'WHERE source = ? AND work_id = ?',
        [
          row['source'],
          row['work_id'],
          DateTime.now().millisecondsSinceEpoch,
          row['source'],
          row['work_id'],
        ],
      );
    });
    UserDataEvents.changed();
  }

  Future<void> saveNovelChapter({
    required String source,
    required String workId,
    required ChapterRef chapter,
    required String text,
    bool Function()? cancelled,
  }) async {
    await _ensureReady();
    if (text.isEmpty) throw StateError('空章节不能保存');
    final dir = await chapterDirectory(source, workId, chapter.id);
    final partial = Directory('${dir.path}.partial');
    final previous = Directory('${dir.path}.previous');
    if (await partial.exists()) await partial.delete(recursive: true);
    if (await previous.exists()) await previous.delete(recursive: true);
    await partial.create(recursive: true);
    await File(p.join(partial.path, 'content.txt'))
        .writeAsString(text, flush: true);
    if (await dir.exists()) await dir.rename(previous.path);
    await partial.rename(dir.path);
    try {
      final pointers = await _publishChapter(
        dir,
        source,
        workId,
        chapter,
        true,
        cancelled,
      );
      await _commitChapter({
        'source': source,
        'work_id': workId,
        'chapter_id': chapter.id,
        'title': chapter.title,
        'chapter_index': chapter.index,
        'content_type': 'novel',
        ...pointers,
        'content_text': '',
        'image_count': 0,
        'downloaded': 1,
        'created_at': DateTime.now().millisecondsSinceEpoch,
      });
    } catch (_) {
      if (await dir.exists()) await dir.delete(recursive: true);
      if (await previous.exists()) await previous.rename(dir.path);
      rethrow;
    }
    try {
      if (await previous.exists()) await previous.delete(recursive: true);
      if (StorageLocations.instance.locations.isNotEmpty &&
          StorageLocations.instance.current.documentTree &&
          await dir.exists())
        await dir.delete(recursive: true);
    } catch (_) {
      /* Cleanup cannot turn a committed chapter into a failure. */
    }
  }

  Future<void> saveComicChapter({
    required String source,
    required String workId,
    required ChapterRef chapter,
    required List<String> images,
    bool Function()? cancelled,
  }) async {
    await _ensureReady();
    if (images.isEmpty) throw StateError('空章节不能保存');
    final dir = await chapterDirectory(source, workId, chapter.id);
    final previous = Directory('${dir.path}.previous');
    try {
      if (await inspectChapterFiles(
            dir,
            ContentType.comic,
            expectedImageCount: images.length,
          ) ==
          null)
        throw StateError('章节图片尚未完整保存');
      final pointers = await _publishChapter(
        dir,
        source,
        workId,
        chapter,
        false,
        cancelled,
      );
      await _commitChapter({
        'source': source,
        'work_id': workId,
        'chapter_id': chapter.id,
        'title': chapter.title,
        'chapter_index': chapter.index,
        'content_type': 'comic',
        ...pointers,
        'image_count': images.length,
        'downloaded': 1,
        'created_at': DateTime.now().millisecondsSinceEpoch,
      });
    } catch (_) {
      if (await dir.exists()) await dir.delete(recursive: true);
      if (await previous.exists()) await previous.rename(dir.path);
      rethrow;
    }
    try {
      if (await previous.exists()) await previous.delete(recursive: true);
      if (StorageLocations.instance.locations.isNotEmpty &&
          StorageLocations.instance.current.documentTree &&
          await dir.exists())
        await dir.delete(recursive: true);
    } catch (_) {
      /* Preserve successful DB commit. */
    }
  }

  /// 删除未完成/已取消章节；所有目录都由哈希布局生成并再次校验根边界。
  Future<void> discardChapter(
    String source,
    String workId,
    String chapterId,
  ) async {
    await _ensureReady();
    final db = await OfflineDb.instance();
    final dir = await chapterDirectory(source, workId, chapterId);
    for (final candidate in [
      dir,
      Directory('${dir.path}.partial'),
      Directory('${dir.path}.previous'),
    ]) {
      if (_isInsideRoot(candidate.path) && (await candidate.exists())) {
        await candidate.delete(recursive: true);
      }
    }
    await db.delete(
      'offline_chapters',
      where: 'source = ? AND work_id = ? AND chapter_id = ?',
      whereArgs: [source, workId, chapterId],
    );
    await _bumpWorkDownloadedCount(source, workId);
  }

  Future<void> _bumpWorkDownloadedCount(String source, String workId) async {
    final db = await OfflineDb.instance();
    final count = Sqflite.firstIntValue(
      await db.rawQuery(
        'SELECT COUNT(*) FROM offline_chapters WHERE source = ? AND work_id = ? AND downloaded = 1',
        [source, workId],
      ),
    );
    await db.update(
      'offline_works',
      {
        'downloaded_chapters': count ?? 0,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'source = ? AND work_id = ?',
      whereArgs: [source, workId],
    );
  }

  Future<List<ChapterRef>> listChapters(String source, String workId) async {
    await _ensureReady();
    final db = await OfflineDb.instance();
    final list = await db.query(
      'offline_chapters',
      where: 'source = ? AND work_id = ? AND downloaded = 1',
      whereArgs: [source, workId],
      orderBy: 'chapter_index ASC, created_at ASC, chapter_id ASC',
    );
    final chapters = list
        .map(
          (r) => ChapterRef(
            id: r['chapter_id'] as String,
            title: r['title'] as String,
            index: r['chapter_index'] as int? ?? 0,
          ),
        )
        .toList();
    return orderChaptersForLibrary(chapters);
  }

  /// Repairs the two legacy ordering failures without disturbing good source
  /// indices: repeated batch-local indices, and a complete descending list.
  /// Numeric title ordering is used only when every chapter exposes a numeric
  /// ordinal, otherwise the stored source order remains authoritative.
  static List<ChapterRef> orderChaptersForLibrary(
    Iterable<ChapterRef> chapters,
  ) {
    final ordered = chapters.toList(growable: false);
    if (ordered.length < 2) return ordered;

    final indexed =
        <({ChapterRef chapter, int position})>[
          for (var i = 0; i < ordered.length; i++)
            (chapter: ordered[i], position: i),
        ]..sort((a, b) {
          final byIndex = a.chapter.index.compareTo(b.chapter.index);
          return byIndex != 0 ? byIndex : a.position.compareTo(b.position);
        });

    final hasDuplicateIndices =
        indexed.map((item) => item.chapter.index).toSet().length !=
        indexed.length;
    final ordinals = indexed
        .map((item) => _numericChapterOrdinal(item.chapter.title))
        .toList(growable: false);
    if (ordinals.any((value) => value.isEmpty)) {
      return indexed.map((item) => item.chapter).toList(growable: false);
    }

    var descendingTransitions = 0;
    for (var i = 1; i < ordinals.length; i++) {
      final direction = _compareOrdinals(ordinals[i - 1], ordinals[i]);
      if (direction > 0) descendingTransitions++;
    }
    final fullyDescending = descendingTransitions == indexed.length - 1;
    if (!hasDuplicateIndices && !fullyDescending) {
      return indexed.map((item) => item.chapter).toList(growable: false);
    }

    indexed.sort((a, b) {
      final byOrdinal = _compareOrdinals(
        _numericChapterOrdinal(a.chapter.title),
        _numericChapterOrdinal(b.chapter.title),
      );
      if (byOrdinal != 0) return byOrdinal;
      final byIndex = a.chapter.index.compareTo(b.chapter.index);
      return byIndex != 0 ? byIndex : a.position.compareTo(b.position);
    });
    return indexed.map((item) => item.chapter).toList(growable: false);
  }

  static List<int> _numericChapterOrdinal(String title) =>
      RegExp(r'\d+')
          .allMatches(title)
          .map((match) => int.tryParse(match.group(0)!) ?? 0)
          .toList(growable: false);

  static int _compareOrdinals(List<int> a, List<int> b) {
    final length = a.length < b.length ? a.length : b.length;
    for (var i = 0; i < length; i++) {
      final result = a[i].compareTo(b[i]);
      if (result != 0) return result;
    }
    return a.length.compareTo(b.length);
  }

  Future<String?> getNovelChapterText(
    String source,
    String workId,
    String chapterId,
  ) async {
    await _ensureReady();
    final db = await OfflineDb.instance();
    final list = await db.query(
      'offline_chapters',
      where: 'source = ? AND work_id = ? AND chapter_id = ? AND downloaded = 1',
      whereArgs: [source, workId, chapterId],
      limit: 1,
    );
    if (list.isEmpty) return null;
    final path = _resolveStoredPath(list.first['text_path'] as String? ?? '');
    if (path.isEmpty) return null;
    final file = File(path);
    if (StorageRef.parse(path) != null)
      return (await StorageLocations.instance.file(path)).readAsString();
    if (!await file.exists()) return null;
    return file.readAsString();
  }

  Future<List<String>?> getComicChapterImages(
    String source,
    String workId,
    String chapterId,
  ) async {
    await _ensureReady();
    final db = await OfflineDb.instance();
    final list = await db.query(
      'offline_chapters',
      where: 'source = ? AND work_id = ? AND chapter_id = ? AND downloaded = 1',
      whereArgs: [source, workId, chapterId],
      limit: 1,
    );
    if (list.isEmpty) return null;
    final dirPath = _resolveStoredPath(
      list.first['image_dir'] as String? ?? '',
    );
    if (dirPath.isEmpty) return null;
    final storageRef = StorageRef.parse(dirPath);
    if (storageRef != null) {
      final entries = await StorageLocations.instance
          .backend(storageRef.location)
          .list(storageRef.path);
      final names =
          entries
              .where(
                (e) =>
                    e['directory'] != true &&
                    const [
                      '.jpg',
                      '.jpeg',
                      '.png',
                      '.webp',
                      '.gif',
                    ].contains(p.extension(e['name'] as String).toLowerCase()),
              )
              .map((e) => e['name'] as String)
              .toList()
            ..sort();
      return names
          .map(
            (n) => StorageRef(
              storageRef.location,
              '${storageRef.path}/$n',
            ).encoded,
          )
          .toList();
    }
    final dir = Directory(dirPath);
    if (!(await dir.exists())) return null;
    final files = <File>[];
    await for (final entry in dir.list()) {
      if (entry is File) {
        final path = entry.path;
        if (path.endsWith('.jpg') ||
            path.endsWith('.jpeg') ||
            path.endsWith('.png') ||
            path.endsWith('.webp') ||
            path.endsWith('.gif')) {
          files.add(entry);
        }
      }
    }
    files.sort((a, b) {
      final an = int.tryParse(p.basenameWithoutExtension(a.path)) ?? 0;
      final bn = int.tryParse(p.basenameWithoutExtension(b.path)) ?? 0;
      return an.compareTo(bn);
    });
    return files.map((f) => f.path).toList();
  }

  Future<bool> isChapterDownloaded(
    String source,
    String workId,
    String chapterId,
  ) async {
    await _ensureReady();
    final db = await OfflineDb.instance();
    final count = Sqflite.firstIntValue(
      await db.rawQuery(
        'SELECT COUNT(*) FROM offline_chapters WHERE source = ? AND work_id = ? AND chapter_id = ? AND downloaded = 1',
        [source, workId, chapterId],
      ),
    );
    if ((count ?? 0) == 0) return false;
    // 再确认文件仍在
    final list = await db.query(
      'offline_chapters',
      columns: ['content_type', 'text_path', 'image_dir'],
      where: 'source = ? AND work_id = ? AND chapter_id = ?',
      whereArgs: [source, workId, chapterId],
      limit: 1,
    );
    if (list.isEmpty) return false;
    final row = list.first;
    final pointer = (row['text_path'] as String? ?? '').isNotEmpty
        ? row['text_path'] as String
        : row['image_dir'] as String? ?? '';
    final ref = StorageRef.parse(pointer);
    if (ref != null)
      return StorageLocations.instance.backend(ref.location).exists(ref.path);
    if (row['content_type'] == 'novel') {
      final path = _resolveStoredPath(row['text_path'] as String? ?? '');
      return path.isNotEmpty && File(path).existsSync();
    }
    final dir = _resolveStoredPath(row['image_dir'] as String? ?? '');
    return dir.isNotEmpty && Directory(dir).existsSync();
  }

  /// Reconciles the durable v2 chapter directory with SQLite metadata.
  ///
  /// A final directory is committed atomically only after a complete chapter
  /// download. If the process dies between the file rename and DB insert, the
  /// files remain authoritative: metadata is rebuilt and the downloader skips
  /// the chapter. Conversely, stale metadata with missing/incomplete files is
  /// cleared so the chapter is downloaded again.
  Future<bool> reconcileDownloadedChapter({
    required String source,
    required String workId,
    required ChapterRef chapter,
    required ContentType contentType,
  }) async {
    await _ensureReady();
    final db = await OfflineDb.instance();
    final rows = await db.query(
      'offline_chapters',
      where: 'source = ? AND work_id = ? AND chapter_id = ?',
      whereArgs: [source, workId, chapter.id],
      limit: 1,
    );
    final row = rows.isEmpty ? null : rows.first;
    final storedRef = StorageRef.parse(
      (row?['text_path'] as String? ?? '').isNotEmpty
          ? row!['text_path'] as String
          : row?['image_dir'] as String? ?? '',
    );
    if (storedRef != null && row?['downloaded'] == 1) {
      final backend = StorageLocations.instance.backend(storedRef.location);
      if (contentType == ContentType.novel)
        return backend.exists(storedRef.path);
      final images = await backend.list(storedRef.path);
      final files = images
          .where(
            (f) => f['directory'] != true && (f['size'] as num? ?? 0) >= 100,
          )
          .length;
      return files > 0 && files >= (row?['image_count'] as int? ?? 0);
    }
    final deterministicDir = await chapterDirectory(source, workId, chapter.id);

    if (contentType == ContentType.novel) {
      final storedPath = _resolveStoredPath(row?['text_path'] as String? ?? '');
      var file = storedPath.isEmpty ? null : File(storedPath);
      final storedFileValid =
          file != null &&
          await FileSystemEntity.type(file.path, followLinks: false) ==
              FileSystemEntityType.file &&
          await file.exists() &&
          await file.length() > 0;
      if (!storedFileValid) {
        file = File(p.join(deterministicDir.path, 'content.txt'));
      }
      final valid = await file.exists() && await file.length() > 0;
      if (valid) {
        final stored = _toStoredPath(file.path);
        final needsRepair =
            row == null ||
            row['downloaded'] != 1 ||
            row['content_type'] != 'novel' ||
            row['text_path'] != stored ||
            row['chapter_index'] != chapter.index ||
            row['title'] != chapter.title;
        if (needsRepair) {
          await db.insert('offline_chapters', {
            'source': source,
            'work_id': workId,
            'chapter_id': chapter.id,
            'title': chapter.title,
            'chapter_index': chapter.index,
            'content_type': 'novel',
            'text_path': stored,
            'image_dir': '',
            'image_count': 0,
            'content_text': row?['content_text'] as String? ?? '',
            'downloaded': 1,
            'created_at':
                row?['created_at'] as int? ??
                DateTime.now().millisecondsSinceEpoch,
          }, conflictAlgorithm: ConflictAlgorithm.replace);
          await _bumpWorkDownloadedCount(source, workId);
        }
        return true;
      }
    } else {
      final storedPath = _resolveStoredPath(row?['image_dir'] as String? ?? '');
      var dir = storedPath.isEmpty ? null : Directory(storedPath);
      final expected = row?['image_count'] as int? ?? 0;
      var count = dir == null
          ? null
          : await inspectChapterFiles(
              dir,
              contentType,
              expectedImageCount: expected,
            );
      if (count == null) {
        dir = deterministicDir;
        count = await inspectChapterFiles(
          dir,
          contentType,
          expectedImageCount: expected,
        );
      }
      if (count != null) {
        final stored = _toStoredPath(dir!.path);
        final needsRepair =
            row == null ||
            row['downloaded'] != 1 ||
            row['content_type'] != 'comic' ||
            row['image_dir'] != stored ||
            row['image_count'] != count ||
            row['chapter_index'] != chapter.index ||
            row['title'] != chapter.title;
        if (needsRepair) {
          await db.insert('offline_chapters', {
            'source': source,
            'work_id': workId,
            'chapter_id': chapter.id,
            'title': chapter.title,
            'chapter_index': chapter.index,
            'content_type': 'comic',
            'text_path': '',
            'image_dir': stored,
            'image_count': count,
            'content_text': '',
            'downloaded': 1,
            'created_at':
                row?['created_at'] as int? ??
                DateTime.now().millisecondsSinceEpoch,
          }, conflictAlgorithm: ConflictAlgorithm.replace);
          await _bumpWorkDownloadedCount(source, workId);
        }
        return true;
      }
    }

    if (row != null && row['downloaded'] == 1) {
      await db.update(
        'offline_chapters',
        {'downloaded': 0},
        where: 'source = ? AND work_id = ? AND chapter_id = ?',
        whereArgs: [source, workId, chapter.id],
      );
      await _bumpWorkDownloadedCount(source, workId);
    }
    return false;
  }

  /// Returns 1 for a complete novel, the image count for a complete comic, or
  /// null when the final directory is missing/incomplete.
  static Future<int?> inspectChapterFiles(
    Directory directory,
    ContentType contentType, {
    int expectedImageCount = 0,
  }) async {
    if (!await directory.exists() ||
        await FileSystemEntity.type(directory.path, followLinks: false) !=
            FileSystemEntityType.directory) {
      return null;
    }
    if (contentType == ContentType.novel) {
      final file = File(p.join(directory.path, 'content.txt'));
      if (await FileSystemEntity.type(file.path, followLinks: false) !=
              FileSystemEntityType.file ||
          !await file.exists() ||
          await file.length() == 0) {
        return null;
      }
      return 1;
    }

    var count = 0;
    await for (final entry in directory.list(followLinks: false)) {
      if (entry is! File) continue;
      final extension = p.extension(entry.path).toLowerCase();
      if (!const {
        '.jpg',
        '.jpeg',
        '.png',
        '.webp',
        '.gif',
      }.contains(extension)) {
        continue;
      }
      if (await entry.length() < 100) return null;
      count++;
    }
    if (count == 0 || (expectedImageCount > 0 && count < expectedImageCount)) {
      return null;
    }
    return count;
  }

  Future<bool> isWorkOffline(String source, String workId) async {
    await _ensureReady();
    final db = await OfflineDb.instance();
    final count = Sqflite.firstIntValue(
      await db.rawQuery(
        'SELECT COUNT(*) FROM offline_works WHERE source = ? AND work_id = ?',
        [source, workId],
      ),
    );
    return (count ?? 0) > 0;
  }
}
