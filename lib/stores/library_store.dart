import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/storage/offline_store.dart';
import '../models/models.dart';
import '../services/reading_progress_cache.dart';
import '../services/local_bookshelf.dart';

class LocalReadingEntry {
  const LocalReadingEntry(this.work, this.chapter, this.progress);
  final Work work;
  final ChapterRef chapter;
  final ReadingProgress progress;
  String get positionLabel =>
      '${chapter.title} · 第 ${progress.pageIndex + 1} '
      '${work.contentType == ContentType.comic ? '页' : '段'}';
}

/// 离线书库状态
class LibraryStore extends ChangeNotifier {
  LibraryStore._() {
    ReadingProgressCache.changes.addListener(_progressChanged);
    LocalBookshelf.removals.addListener(_footprintsRemoved);
  }
  static final LibraryStore instance = LibraryStore._();

  List<Work> _works = const [];
  bool _loading = false;
  String? _error;
  int _revision = 0;
  int _historyRevision = 0;
  void _footprintsRemoved() {
    final change = LocalBookshelf.removals.value;
    if (change == null) return;
    _historyRevision++;
    _recent.removeWhere(
      (_, entry) => change.matches(entry.work.source, entry.work.workId),
    );
    notifyListeners();
  }

  Map<String, ReadingProgress> _positions = {};
  final Map<String, LocalReadingEntry> _recent = {};
  final Map<String, List<ChapterRef>> _chapterLists = {};
  static String _key(String source, String workId) => '$source\u0000$workId';
  List<LocalReadingEntry> get recent {
    final list = _recent.values.toList()
      ..sort(
        (a, b) => (b.progress.updatedAt ?? DateTime(1970)).compareTo(
          a.progress.updatedAt ?? DateTime(1970),
        ),
      );
    return list.take(12).toList();
  }

  DateTime? lastReadAt(Work work) =>
      _positions[_key(work.source, work.workId)]?.updatedAt;

  void _progressChanged() {
    final progress = ReadingProgressCache.changes.value;
    if (progress != null) {
      unawaited(_updateRecent(progress).catchError((Object _) {}));
    }
  }

  Future<void> _updateRecent(ReadingProgress progress) async {
    final revision = _revision;
    final historyRevision = _historyRevision;
    final key = _key(progress.source, progress.workId);
    final work = _works
        .where(
          (w) => w.source == progress.source && w.workId == progress.workId,
        )
        .firstOrNull;
    if (work == null || progress.pageIndex < 0) return;
    final old = _positions[key];
    if (old?.updatedAt != null &&
        progress.updatedAt != null &&
        old!.updatedAt!.isAfter(progress.updatedAt!)) {
      return;
    }
    _positions[key] = progress;
    final visible = await LocalBookshelf.isRecentVisible(
      progress.source,
      progress.workId,
      progress.updatedAt,
    );
    if (revision != _revision || historyRevision != _historyRevision) return;
    if (!visible) {
      if (_recent.remove(key) != null) notifyListeners();
      return;
    }
    var chapters = _chapterLists[key];
    if (chapters == null) {
      chapters = await OfflineStore.instance.listChapters(
        work.source,
        work.workId,
      );
      if (revision != _revision) return;
      _chapterLists[key] = chapters;
    }
    if (revision != _revision ||
        historyRevision != _historyRevision ||
        !identical(_positions[key], progress)) {
      return;
    }
    final chapter = chapters
        .where((c) => c.id == progress.chapterId)
        .firstOrNull;
    if (chapter == null) {
      if (_recent.remove(key) != null) notifyListeners();
      return;
    }
    _recent[key] = LocalReadingEntry(work, chapter, progress);
    notifyListeners();
  }

  List<Work> get works => _works;
  bool get loading => _loading;
  String? get error => _error;

  Future<void> refresh() async {
    final revision = ++_revision;
    _loading = true;
    _error = null;
    notifyListeners();
    try {
      await OfflineStore.instance.init();
      final works = await OfflineStore.instance.listWorks();
      if (revision != _revision) return;
      _works = works;
      _chapterLists.clear();
      _recent.clear();
      final positions = await Future.wait(
        _works.map((w) => ReadingProgressCache.read(w.source, w.workId)),
      );
      if (revision != _revision) return;
      final loadedPositions = {
        for (final p in positions.whereType<ReadingProgress>())
          _key(p.source, p.workId): p,
      };
      final workKeys = _works.map((w) => _key(w.source, w.workId)).toSet();
      for (final entry in _positions.entries) {
        if (workKeys.contains(entry.key)) {
          loadedPositions[entry.key] = ReadingProgressCache.newest(
            entry.value,
            loadedPositions[entry.key],
          )!;
        }
      }
      _positions = loadedPositions;
      final latest = _positions.values.toList()
        ..sort(
          (a, b) => (b.updatedAt ?? DateTime(1970)).compareTo(
            a.updatedAt ?? DateTime(1970),
          ),
        );
      for (final progress in latest.take(12)) {
        await _updateRecent(progress);
      }
    } catch (e) {
      if (revision == _revision) _error = e.toString();
    }
    if (revision == _revision) {
      _loading = false;
      notifyListeners();
    }
  }

  Future<void> delete(String source, String workId) async {
    ++_revision;
    _loading = false;
    final previous = _works;
    final key = _key(source, workId);
    final previousRecent = _recent.remove(key);
    _chapterLists.remove(key);
    _works = _works
        .where((w) => !(w.source == source && w.workId == workId))
        .toList(growable: false);
    notifyListeners();
    try {
      await OfflineStore.instance.deleteWork(source, workId);
    } catch (_) {
      _works = previous;
      if (previousRecent != null) _recent[key] = previousRecent;
      notifyListeners();
      rethrow;
    }
  }

  @override
  void dispose() {
    ReadingProgressCache.changes.removeListener(_progressChanged);
    LocalBookshelf.removals.removeListener(_footprintsRemoved);
    super.dispose();
  }

  /// 获取离线作品的章节列表
  Future<List<ChapterRef>> chapters(String source, String workId) {
    return OfflineStore.instance.listChapters(source, workId);
  }
}
