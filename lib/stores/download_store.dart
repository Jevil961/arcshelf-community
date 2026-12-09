import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/downloader/download_executor.dart';
import '../core/session.dart';
import '../core/storage/offline_store.dart';
import '../models/models.dart';
import '../services/background_download_service.dart';
import '../core/storage/storage_backend.dart';
import '../services/device_conditions.dart';
import '../core/operation_error.dart';

/// 本地下载任务（APP 内执行）
class LocalDownloadTask {
  const LocalDownloadTask({
    required this.id,
    required this.work,
    required this.chapters,
    required this.status,
    this.progress = 0,
    this.completedChapters = 0,
    this.failedChapters = 0,
    this.currentChapterTitle = '',
    this.error = '',
    this.createdAt,
    this.currentChapterIndex = -1,
    this.currentChapterTotal = 0,
    this.receivedBytes = 0,
    this.speedBps = 0,
    this.successChapters = 0,
  });

  final String id;
  final Work work;
  final List<ChapterRef> chapters;
  final String status;
  // queued | running | pausing | paused | completed | partial | failed | cancelled
  final double progress;
  final int completedChapters;
  final int failedChapters;
  final String currentChapterTitle;
  final String error;
  final DateTime? createdAt;
  final int currentChapterIndex;
  final int currentChapterTotal;
  final int receivedBytes;
  final int speedBps;

  /// 新提交的完整章节数（不含已存在章节）。
  final int successChapters;

  bool get terminal =>
      status == 'completed' ||
      status == 'partial' ||
      status == 'failed' ||
      status == 'cancelled';

  Map<String, dynamic> toJson() => {
    'id': id,
    'work': work.toJson(),
    'chapters': chapters.map((c) => c.toJson()).toList(),
    'status': status,
    'progress': progress,
    'completed_chapters': completedChapters,
    'failed_chapters': failedChapters,
    'current_chapter_title': currentChapterTitle,
    'error': error,
    'created_at': createdAt?.toIso8601String(),
    'success_chapters': successChapters,
    'current_chapter_index': currentChapterIndex,
    'current_chapter_total': currentChapterTotal,
    'received_bytes': receivedBytes,
  };

  factory LocalDownloadTask.fromJson(Map<String, dynamic> j) {
    final workMap = j['work'];
    final chList = j['chapters'];
    return LocalDownloadTask(
      id: (j['id'] ?? '').toString(),
      work: workMap is Map
          ? Work.fromJson(Map<String, dynamic>.from(workMap))
          : const Work(
              source: '',
              workId: '',
              title: '',
              contentType: ContentType.comic,
            ),
      chapters: chList is List
          ? chList
                .whereType<Map>()
                .map((e) => ChapterRef.fromJson(Map<String, dynamic>.from(e)))
                .toList()
          : const [],
      status: (j['status'] ?? 'failed').toString(),
      progress: (j['progress'] as num?)?.toDouble() ?? 0,
      completedChapters: (j['completed_chapters'] as num?)?.toInt() ?? 0,
      failedChapters: (j['failed_chapters'] as num?)?.toInt() ?? 0,
      currentChapterTitle: (j['current_chapter_title'] ?? '').toString(),
      error: (j['error'] ?? '').toString(),
      createdAt: j['created_at'] != null
          ? DateTime.tryParse(j['created_at'].toString())
          : null,
      successChapters: (j['success_chapters'] as num?)?.toInt() ?? 0,
      currentChapterIndex: (j['current_chapter_index'] as num?)?.toInt() ?? -1,
      currentChapterTotal: (j['current_chapter_total'] as num?)?.toInt() ?? 0,
      receivedBytes: (j['received_bytes'] as num?)?.toInt() ?? 0,
    );
  }
}

/// 下载任务状态管理
///
/// Download directly through the selected user plugin into device storage.
/// 仅保存完整章节；取消保留已完成内容并清理当前临时章节。
typedef DownloadExecutorFactory = DownloadExecutor Function(SourceInfo source);
typedef DownloadPreflight = Future<List<ChapterRef>> Function(
  SourceInfo source,
  Work work,
  List<ChapterRef> orderedChapters,
);
typedef DownloadConditionCheck = Future<void> Function();

class DownloadStore extends ChangeNotifier {
  DownloadStore(
    AppSession session, {
    this.onLibraryRefresh,
    DownloadExecutorFactory? executorFactory,
    this._downloadPreflight,
    DownloadConditionCheck? downloadConditionCheck,
  }) : _executorFactory = executorFactory ?? DownloadExecutor.new,
       _downloadConditionCheck =
           downloadConditionCheck ??
           (() => DeviceConditions.ensureDownloadAllowed(session));

  final Future<void> Function()? onLibraryRefresh;

  final BackgroundDownloadService _background =
      BackgroundDownloadService.instance;
  final DownloadExecutorFactory _executorFactory;
  final DownloadPreflight? _downloadPreflight;
  final DownloadConditionCheck _downloadConditionCheck;

  static const _kPersist = 'download_tasks_v1';
  static const _maxConcurrent = 2;

  final Map<String, LocalDownloadTask> _tasks = {};
  final Map<String, DownloadExecutor> _executors = {};
  final List<String> _queue = [];
  Timer? _cleanupTimer;
  bool _loaded = false;
  bool _disposed = false;
  void _requireActive() {
    if (_disposed) throw StateError('下载管理已关闭');
  }

  List<LocalDownloadTask> get tasks => _tasks.values.toList()
    ..sort(
      (a, b) => (b.createdAt?.millisecondsSinceEpoch ?? 0).compareTo(
        a.createdAt?.millisecondsSinceEpoch ?? 0,
      ),
    );

  List<LocalDownloadTask> get activeTasks =>
      tasks.where((t) => !t.terminal).toList();
  List<LocalDownloadTask> get history =>
      tasks.where((t) => t.terminal).toList();

  int get runningCount =>
      _tasks.values.where((t) => t.status == 'running').length;

  /// Converts any UI order (including a reversed chapter list) back to the
  /// authoritative order in [work.chapters]. Duplicate selections are removed.
  static List<ChapterRef> canonicalizeDownloadChapters(
    Work work,
    Iterable<ChapterRef> selected,
  ) {
    final canonicalIndex = <String, int>{};
    for (var i = 0; i < work.chapters.length; i++) {
      canonicalIndex.putIfAbsent(work.chapters[i].id, () => i);
    }
    final seen = <String>{};
    final ordered = <({ChapterRef chapter, int position})>[];
    var position = 0;
    for (final chapter in selected) {
      if (!seen.add(chapter.id)) continue;
      final index = canonicalIndex[chapter.id] ?? chapter.index;
      ordered.add((
        chapter: ChapterRef(id: chapter.id, title: chapter.title, index: index),
        position: position++,
      ));
    }
    ordered.sort((a, b) {
      final byIndex = a.chapter.index.compareTo(b.chapter.index);
      return byIndex != 0 ? byIndex : a.position.compareTo(b.position);
    });
    return ordered.map((item) => item.chapter).toList(growable: false);
  }

  Future<void> restore() async {
    await _background.initialize(
      onCancelRequested: _cancelFromNotification,
      onPauseRequested: pause,
      onResumeRequested: resume,
    );
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kPersist);
      if (raw == null || raw.isEmpty) return;
      final list = jsonDecode(raw);
      if (list is! List) return;
      for (final item in list) {
        if (item is! Map) continue;
        final t = LocalDownloadTask.fromJson(Map<String, dynamic>.from(item));
        if (t.id.isEmpty) continue;
        // A process death is not a download failure. Completed chapters are
        // durable and the unfinished chapter is re-queued automatically when
        // the app process returns.
        final wasInterrupted =
            t.status == 'running' ||
            t.status == 'queued' ||
            t.status == 'pausing';
        final status = wasInterrupted ? 'queued' : t.status;
        final error = wasInterrupted ? '正在从上次完成的章节继续' : t.error;
        _tasks[t.id] = LocalDownloadTask(
          id: t.id,
          work: t.work,
          chapters: t.chapters,
          status: status,
          progress: t.progress,
          completedChapters: t.completedChapters,
          failedChapters: t.failedChapters,
          currentChapterTitle: t.currentChapterTitle,
          error: error,
          createdAt: t.createdAt,
          successChapters: t.successChapters,
          currentChapterIndex: t.currentChapterIndex,
          currentChapterTotal: t.currentChapterTotal,
          receivedBytes: t.receivedBytes,
        );
        if (wasInterrupted && !_queue.contains(t.id)) _queue.add(t.id);
      }
      notifyListeners();
      if (_queue.isNotEmpty) {
        await _persist();
        _pumpQueue();
      }
    } catch (e) {
      if (kDebugMode) debugPrint('[DownloadStore] restore: $e');
    }
    startCleanup();
  }

  Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final list = _tasks.values.map((t) => t.toJson()).toList();
      // 最多保留 40 条历史
      if (list.length > 40) {
        list.sort((a, b) {
          final aa = a['created_at']?.toString() ?? '';
          final bb = b['created_at']?.toString() ?? '';
          return bb.compareTo(aa);
        });
        list.removeRange(40, list.length);
      }
      await prefs.setString(_kPersist, jsonEncode(list));
    } catch (e) {
      if (kDebugMode) debugPrint('[DownloadStore] persist: $e');
    }
  }

  /// 启动下载（可部分章节）
  Future<void> startDownload({
    required SourceInfo source,
    required Work work,
    required List<ChapterRef> chapters,
  }) async {
    if (!source.ready) {
      throw Exception('暂时无法下载，请稍后重试');
    }
    if (StorageLocations.instance.busy) throw StateError('正在迁移存储，请完成后再下载');
    if (chapters.isEmpty) {
      throw Exception('请至少选择一个章节');
    }

    final orderedChapters = canonicalizeDownloadChapters(work, chapters);
    final offlineWork = work.source == source.id
        ? work
        : work.copyWith(source: source.id);

    await restore();
    final pendingChapters = await (_downloadPreflight != null
        ? _downloadPreflight(source, offlineWork, orderedChapters)
        : _reconcileOfflineFiles(source, offlineWork, orderedChapters));

    // All selected chapters already have complete files. Keep a visible local
    // result, but do not start the foreground service or hit the source.
    if (pendingChapters.isEmpty) {
      final taskId =
          'local:${source.id}:${offlineWork.workId}:${DateTime.now().millisecondsSinceEpoch}';
      _tasks[taskId] = LocalDownloadTask(
        id: taskId,
        work: offlineWork,
        chapters: orderedChapters,
        status: 'completed',
        progress: 100,
        completedChapters: orderedChapters.length,
        createdAt: DateTime.now(),
      );
      notifyListeners();
      await _persist();
      if (onLibraryRefresh != null) await onLibraryRefresh!();
      return;
    }

    _requireActive();

    await _downloadConditionCheck();
    if (StorageLocations.instance.locations.isNotEmpty &&
        !await StorageLocations.instance.available(
          StorageLocations.instance.current,
        )) {
      throw StateError('保存位置不可用，请到下载与存储重新授权文件夹');
    }
    _requireActive();

    // Android 13+ 的通知权限必须在用户主动点击下载、应用仍在前台时申请。
    // 拒绝权限不阻止下载，但系统不会把前台服务通知显示在通知抽屉。
    await _background.prepare();
    _requireActive();

    final taskId =
        'device:${source.id}:${DateTime.now().microsecondsSinceEpoch}';
    final task = LocalDownloadTask(
      id: taskId,
      work: offlineWork,
      chapters: pendingChapters,
      status: 'queued',
      createdAt: DateTime.now(),
    );
    _tasks[taskId] = task;
    _queue.add(taskId);
    notifyListeners();
    await _persist();
    _syncBackgroundNotification(immediate: true);
    _pumpQueue(sourceFor: {taskId: source});
  }

  Future<List<ChapterRef>> _reconcileOfflineFiles(
    SourceInfo source,
    Work work,
    List<ChapterRef> orderedChapters,
  ) async {
    final offline = OfflineStore.instance;
    await offline.init();
    await offline.saveWork(work);
    final pending = <ChapterRef>[];
    for (final chapter in orderedChapters) {
      final exists = await offline.reconcileDownloadedChapter(
        source: source.id,
        workId: work.workId,
        chapter: chapter,
        contentType: work.contentType,
      );
      if (!exists) pending.add(chapter);
    }
    return pending;
  }

  final Map<String, SourceInfo> _sourcesByTask = {};

  void _pumpQueue({Map<String, SourceInfo>? sourceFor}) {
    if (sourceFor != null) _sourcesByTask.addAll(sourceFor);
    // Keep pausing executors in the concurrency budget until their current
    // request has unwound and the partial directory has been cleaned.
    while (_executors.length < _maxConcurrent && _queue.isNotEmpty) {
      final id = _queue.removeAt(0);
      final t = _tasks[id];
      if (t == null || t.terminal) continue;
      final src =
          _sourcesByTask[id] ??
          SourceInfo(
            id: t.work.source,
            name: t.work.source,
            contentType: t.work.contentType,
            status: 'ready',
            capabilities: const ['search', 'work', 'chapter'],
            discoverViews: const [],
            filterOptions: const {},
            isDefault: false,
            adapterType: '',
            internalId: t.work.source,
          );
      unawaited(_executeDownload(id, src, t.work, t.chapters));
    }
  }

  Future<void> _executeDownload(
    String taskId,
    SourceInfo source,
    Work work,
    List<ChapterRef> chapters,
  ) async {
    try {
      await _downloadConditionCheck();
      _requireActive();
      if (_tasks[taskId]?.status != 'queued') {
        throw StateError('下载已暂停，请重新继续');
      }
    } catch (error) {
      _updateTask(
        taskId,
        status: 'paused',
        speedBps: 0,
        error: operationError(error),
      );
      await _persist();
      return;
    }
    final executor = _executorFactory(source);
    _executors[taskId] = executor;

    final successAtStart = _tasks[taskId]?.successChapters ?? 0;

    _updateTask(taskId, status: 'running', currentChapterTitle: '准备中…');

    List<ChapterDownloadResult> results = const [];
    try {
      results = await executor.downloadWork(
        work: work,
        chapters: chapters,
        onProgress: (u) {
          final old = _tasks[taskId];
          final checkpointSuccess =
              u.newlyDownloaded && u.committedChapterId != null
              ? (old?.successChapters ?? successAtStart) + 1
              : null;
          _updateTask(
            taskId,
            progress: u.progress,
            completedChapters: u.completedChapters,
            failedChapters: u.failedChapters,
            currentChapterTitle: u.currentChapterTitle,
            currentChapterIndex: u.currentChapterIndex,
            currentChapterTotal: u.currentChapterTotal,
            receivedBytes: u.receivedBytes,
            speedBps: u.speedBps,
            successChapters: checkpointSuccess,
          );
        },
      );

      final failed = results
          .where((r) => r.status == ChapterDownloadStatus.failed)
          .length;
      final success = results
          .where((r) => r.status == ChapterDownloadStatus.success)
          .length;
      final completed = results
          .where(
            (r) =>
                r.status == ChapterDownloadStatus.success ||
                r.status == ChapterDownloadStatus.skipped,
          )
          .length;

      final currentStatus = _tasks[taskId]?.status;
      String finalStatus;
      if (currentStatus == 'pausing' || currentStatus == 'paused') {
        finalStatus = 'paused';
      } else if (executor == _executors[taskId] &&
          currentStatus == 'cancelled') {
        finalStatus = 'cancelled';
      } else if (failed == 0) {
        finalStatus = 'completed';
      } else if (completed == 0) {
        finalStatus = 'failed';
      } else {
        finalStatus = 'partial';
      }

      final cumulativeSuccess = (_tasks[taskId]?.successChapters ?? 0).clamp(
        successAtStart + success,
        1 << 30,
      );
      _updateTask(
        taskId,
        status: finalStatus,
        progress: finalStatus == 'cancelled' || finalStatus == 'paused'
            ? (_tasks[taskId]?.progress ?? 0)
            : 100,
        completedChapters: completed,
        failedChapters: failed,
        currentChapterTitle: '',
        error: finalStatus == 'paused'
            ? '下载已暂停，点击继续可接着下载'
            : (failed > 0 ? '$failed 章下载失败' : ''),
        successChapters: cumulativeSuccess,
      );

      if (onLibraryRefresh != null) {
        await onLibraryRefresh!();
      }
    } catch (e) {
      final currentStatus = _tasks[taskId]?.status;
      final isPaused = currentStatus == 'pausing' || currentStatus == 'paused';
      final isCancelled =
          currentStatus == 'cancelled' ||
          e.toString().contains('cancelled') ||
          e.toString().contains('cancel');
      final completed = results
          .where(
            (r) =>
                r.status == ChapterDownloadStatus.success ||
                r.status == ChapterDownloadStatus.skipped,
          )
          .length;
      final success = results
          .where((r) => r.status == ChapterDownloadStatus.success)
          .length;
      final cumulativeSuccess = (_tasks[taskId]?.successChapters ?? 0).clamp(
        successAtStart + success,
        1 << 30,
      );
      if (isPaused) {
        _updateTask(
          taskId,
          status: 'paused',
          progress: _tasks[taskId]?.progress ?? 0,
          completedChapters: completed,
          currentChapterTitle: '',
          error: '下载已暂停，点击继续可接着下载',
          successChapters: cumulativeSuccess,
        );
      } else if (isCancelled) {
        _updateTask(
          taskId,
          status: 'cancelled',
          progress: _tasks[taskId]?.progress ?? 0,
          completedChapters: completed,
          currentChapterTitle: '',
          successChapters: cumulativeSuccess,
        );
      } else {
        _updateTask(taskId, status: 'failed', error: operationError(e));
      }
    } finally {
      _executors.remove(taskId);
      _sourcesByTask.remove(taskId);
      await _persist();
      _pumpQueue();
    }
  }

  void cancel(String taskId) {
    _queue.remove(taskId);
    _executors[taskId]?.cancel();
    _updateTask(taskId, status: 'cancelled');
    unawaited(_persist());
    unawaited(_syncCancelledTask(taskId));
  }

  Future<void> _syncCancelledTask(String taskId) async {}

  Future<void> pause(String taskId) async {
    final task = _tasks[taskId];
    if (task == null || (task.status != 'queued' && task.status != 'running')) {
      return;
    }
    _queue.remove(taskId);
    final executor = _executors[taskId];
    _updateTask(
      taskId,
      status: executor == null ? 'paused' : 'pausing',
      speedBps: 0,
      error: executor == null ? '下载已暂停，点击继续可接着下载' : '',
    );
    executor?.cancel();
    await _persist();
  }

  /// Resumes a paused task. DownloadExecutor skips every chapter already
  /// committed in OfflineStore, so only the unfinished remainder is fetched.
  Future<void> resume(String taskId) async {
    await restore();
    final task = _tasks[taskId];
    if (task == null ||
        task.status != 'paused' ||
        _executors.containsKey(taskId)) {
      return;
    }
    _requireActive();
    await _downloadConditionCheck();
    _requireActive();
    await _background.prepare();
    _requireActive();
    if (_tasks[taskId]?.status != 'paused') return;
    _updateTask(
      taskId,
      status: 'queued',
      currentChapterTitle: '',
      currentChapterIndex: -1,
      currentChapterTotal: 0,
      speedBps: 0,
      error: '',
    );
    if (!_queue.contains(taskId)) _queue.add(taskId);
    await _persist();
    _pumpQueue();
  }

  Future<void> retry(String taskId) async {
    await restore();
    final task = _tasks[taskId];
    if (task == null ||
        task.status == 'completed' ||
        _executors.containsKey(taskId))
      return;
    if (task.terminal) {
      _updateTask(taskId, status: 'paused', error: '');
      await _persist();
    }
    try {
      await resume(taskId);
    } catch (e) {
      _updateTask(taskId, status: 'paused', error: operationError(e));
      await _persist();
      rethrow;
    }
  }

  void _cancelFromNotification(String taskId) {
    if (taskId == '*') {
      final ids = activeTasks.map((task) => task.id).toList(growable: false);
      for (final id in ids) {
        cancel(id);
      }
      return;
    }
    cancel(taskId);
  }

  void removeTask(String taskId) {
    _queue.remove(taskId);
    _tasks.remove(taskId);
    notifyListeners();
    unawaited(_persist());
  }

  void _updateTask(
    String taskId, {
    String? status,
    double? progress,
    int? completedChapters,
    int? failedChapters,
    String? currentChapterTitle,
    String? error,
    int? currentChapterIndex,
    int? currentChapterTotal,
    int? receivedBytes,
    int? speedBps,
    int? successChapters,
  }) {
    final old = _tasks[taskId];
    if (old == null) return;
    _tasks[taskId] = LocalDownloadTask(
      id: old.id,
      work: old.work,
      chapters: old.chapters,
      status: status ?? old.status,
      progress: progress ?? old.progress,
      completedChapters: completedChapters ?? old.completedChapters,
      failedChapters: failedChapters ?? old.failedChapters,
      currentChapterTitle: currentChapterTitle ?? old.currentChapterTitle,
      error: error ?? old.error,
      createdAt: old.createdAt,
      currentChapterIndex: currentChapterIndex ?? old.currentChapterIndex,
      currentChapterTotal: currentChapterTotal ?? old.currentChapterTotal,
      receivedBytes: receivedBytes ?? old.receivedBytes,
      speedBps: speedBps ?? old.speedBps,
      successChapters: successChapters ?? old.successChapters,
    );
    notifyListeners();
    _syncBackgroundNotification(immediate: status != null);
    // Status transitions and chapter commits are durable checkpoints. Image
    // byte progress remains in-memory to avoid excessive flash writes.
    final chapterCommitted =
        (_tasks[taskId]?.completedChapters ?? 0) > old.completedChapters ||
        (_tasks[taskId]?.successChapters ?? 0) > old.successChapters;
    if (status != null || chapterCommitted) {
      unawaited(_persist());
    }
  }

  void _syncBackgroundNotification({bool immediate = false}) {
    final active = _tasks.values
        .where(
          (task) =>
              task.status == 'queued' ||
              task.status == 'running' ||
              task.status == 'pausing',
        )
        .toList();
    if (active.isEmpty) {
      final pausedTasks = tasks
          .where((task) => task.status == 'paused')
          .toList();
      if (pausedTasks.isNotEmpty) {
        final paused = pausedTasks.first;
        unawaited(
          _background.finish(
            title: '下载已暂停：${paused.work.title}',
            detail:
                '已完成 ${paused.completedChapters}/${paused.chapters.length} 章，打开应用可继续',
            success: false,
            taskId: paused.id,
            paused: true,
          ),
        );
        return;
      }
      final terminalTasks = tasks.where((task) => task.terminal).toList();
      if (terminalTasks.isEmpty) return;
      final terminal = terminalTasks.first;
      final success = terminal.status == 'completed';
      unawaited(
        _background.finish(
          title: success ? '下载完成：${terminal.work.title}' : '下载已结束',
          detail: _terminalNotificationDetail(terminal),
          success: success,
        ),
      );
      return;
    }

    active.sort((a, b) {
      if (a.status == b.status) {
        return (a.createdAt?.millisecondsSinceEpoch ?? 0).compareTo(
          b.createdAt?.millisecondsSinceEpoch ?? 0,
        );
      }
      if (a.status == 'running') return -1;
      if (b.status == 'running') return 1;
      return 0;
    });
    final primary = active.first;
    final totalProgress = active.fold<double>(
      0,
      (sum, task) => sum + task.progress,
    );
    final progress = (totalProgress / active.length).round().clamp(0, 100);
    final detailParts = <String>[
      if (primary.currentChapterTitle.isNotEmpty)
        primary.currentChapterTitle
      else if (primary.status == 'queued')
        '等待下载'
      else
        '准备中…',
      '${primary.completedChapters}/${primary.chapters.length} 章',
      if (primary.speedBps > 0) _formatSpeed(primary.speedBps),
    ];
    _background.update(
      BackgroundDownloadState(
        taskId: primary.id,
        title: primary.work.title,
        detail: detailParts.join(' · '),
        progress: progress,
        activeCount: active.length,
        indeterminate: primary.status == 'queued' && progress == 0,
      ),
      immediate: immediate,
    );
  }

  String _terminalNotificationDetail(LocalDownloadTask task) {
    return switch (task.status) {
      'completed' => '已完成 ${task.completedChapters} 章，可在「下载 → 离线作品」阅读',
      'cancelled' => '下载已取消，已完成章节仍可离线阅读',
      'partial' =>
        '部分完成：成功 ${task.completedChapters} 章，失败 ${task.failedChapters} 章',
      _ => task.error.isNotEmpty ? task.error : '下载失败，请打开应用重试',
    };
  }

  String _formatSpeed(int bytesPerSecond) {
    if (bytesPerSecond >= 1024 * 1024) {
      return '${(bytesPerSecond / (1024 * 1024)).toStringAsFixed(1)} MB/s';
    }
    return '${(bytesPerSecond / 1024).toStringAsFixed(0)} KB/s';
  }

  void startCleanup() {
    _cleanupTimer?.cancel();
    _cleanupTimer = Timer.periodic(const Duration(minutes: 30), (_) {
      final cutoff = DateTime.now().subtract(const Duration(hours: 48));
      _tasks.removeWhere(
        (id, t) => t.terminal && (t.createdAt?.isBefore(cutoff) ?? false),
      );
      notifyListeners();
      unawaited(_persist());
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _cleanupTimer?.cancel();
    for (final e in _executors.values) {
      e.cancel();
    }
    unawaited(
      _background.finish(title: '下载已停止', detail: '应用已退出', success: false),
    );
    super.dispose();
  }
}
