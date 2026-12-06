import 'package:flutter/foundation.dart';

import '../models/models.dart';
import '../services/local_bookshelf.dart';

/// 书架 / 收藏 / 最近阅读 状态
class BookshelfStore extends ChangeNotifier {
  BookshelfStore() {
    LocalBookshelf.removals.addListener(_footprintsRemoved);
  }
  int _recentMutation = 0;
  bool _historyBusy = false;
  bool get historyBusy => _historyBusy;
  void _footprintsRemoved() {
    final change = LocalBookshelf.removals.value;
    if (change == null) return;
    _recentMutation++;
    _recent = _recent
        .where((b) => !change.matches(b.source, b.workId))
        .toList(growable: false);
    notifyListeners();
  }

  Future<void> removeRecent(String source, String workId) =>
      _historyAction(() => LocalBookshelf.removeRecent(source, workId));
  Future<void> clearRecent() => _historyAction(LocalBookshelf.clearRecent);
  Future<void> _historyAction(Future<void> Function() action) async {
    if (_historyBusy) return;
    _historyBusy = true;
    notifyListeners();
    try {
      await action();
    } finally {
      _historyBusy = false;
      if (_lifecycleEpoch == 0) notifyListeners();
    }
  }

  int _generation = 0;
  int _lifecycleEpoch = 0;
  int _mutationRevision = 0;
  @override
  void dispose() {
    LocalBookshelf.removals.removeListener(_footprintsRemoved);
    _generation++;
    _lifecycleEpoch++;
    super.dispose();
  }

  List<Bookmark> _bookmarks = const [];
  List<Bookmark> _recent = const [];
  bool _loading = false;
  String? _error;
  String? _bookmarksError;
  String? _recentError;
  final Set<String> _bookmarkKeys = {}; // "source:workId"

  List<Bookmark> get bookmarks => _bookmarks;
  List<Bookmark> get recent => _recent;
  bool get loading => _loading;
  String? get error => _error;
  String? get bookmarksError => _bookmarksError;
  String? get recentError => _recentError;

  bool isBookmarked(String source, String workId) =>
      _bookmarkKeys.contains('$source:$workId');

  Future<void> refresh() async {
    final generation = ++_generation;
    final revision = _mutationRevision;
    final recentRevision = _recentMutation;
    _loading = true;
    _error = null;
    _bookmarksError = null;
    _recentError = null;
    notifyListeners();
    try {
      final rows = await LocalBookshelf.list();
      if (generation != _generation) return;
      if (revision == _mutationRevision) {
        _bookmarks = rows;
        _bookmarkKeys
          ..clear()
          ..addAll(_bookmarks.map((b) => '${b.source}:${b.workId}'));
      }
    } catch (e) {
      if (generation != _generation) return;
      _bookmarksError = e.toString();
    }
    try {
      final rows = await LocalBookshelf.list(recent: true);
      if (generation != _generation) return;
      if (recentRevision == _recentMutation) _recent = rows;
    } catch (e) {
      if (generation != _generation) return;
      _recentError = e.toString();
    }
    _error = _bookmarksError ?? _recentError;
    _loading = false;
    notifyListeners();
  }

  Future<bool> toggle(Work w) async {
    final lifecycleEpoch = _lifecycleEpoch;
    final key = '${w.source}:${w.workId}';
    if (_bookmarkKeys.contains(key)) {
      await remove(w.source, w.workId);
      return false;
    } else {
      try {
        await LocalBookshelf.save(w.toJson());
        if (lifecycleEpoch != _lifecycleEpoch) return false;
        _mutationRevision++;
        _bookmarkKeys.add(key);
        _bookmarks = [
          Bookmark(
            source: w.source,
            workId: w.workId,
            title: w.title,
            cover: w.cover,
            author: w.author,
            status: w.status,
            lastReadAt: DateTime.now(),
          ),
          ..._bookmarks,
        ];
        notifyListeners();
        return true;
      } catch (_) {
        return false;
      }
    }
  }

  Future<bool> remove(String source, String workId) async {
    final lifecycleEpoch = _lifecycleEpoch;
    final key = '$source:$workId';
    if (!_bookmarkKeys.contains(key)) return true;
    try {
      await LocalBookshelf.remove(source, workId);
      if (lifecycleEpoch != _lifecycleEpoch) return false;
      _mutationRevision++;
      _bookmarkKeys.remove(key);
      _bookmarks = _bookmarks
          .where((b) => '${b.source}:${b.workId}' != key)
          .toList(growable: false);
      notifyListeners();
      return true;
    } catch (_) {
      return false;
    }
  }
}
