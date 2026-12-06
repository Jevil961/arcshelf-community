import 'dart:async';
import 'dart:convert';

import 'package:arcshelf/core/downloader/download_executor.dart';
import 'package:arcshelf/core/session.dart';
import 'package:arcshelf/models/models.dart';
import 'package:arcshelf/stores/download_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _source = SourceInfo(
  id: 'resume-source',
  name: 'Resume source',
  contentType: ContentType.comic,
  status: 'ready',
  capabilities: ['chapter'],
  discoverViews: [],
  filterOptions: {},
  isDefault: false,
  adapterType: 'test',
  internalId: 'resume-source',
);

const _chapters = <ChapterRef>[
  ChapterRef(id: 'chapter-1', title: '第一章', index: 0),
  ChapterRef(id: 'chapter-2', title: '第二章', index: 1),
];

const _work = Work(
  source: 'resume-source',
  workId: 'work-1',
  title: '续传测试',
  contentType: ContentType.comic,
  chapters: _chapters,
  chapterCount: 2,
);

class _ControlledExecutor extends DownloadExecutor {
  _ControlledExecutor(super.source);

  final Completer<List<ChapterDownloadResult>> _done = Completer();

  @override
  Future<List<ChapterDownloadResult>> downloadWork({
    required Work work,
    required List<ChapterRef> chapters,
    DownloadProgress? onProgress,
  }) {
    onProgress?.call(
      const DownloadProgressUpdate(
        completedChapters: 1,
        totalChapters: 2,
        currentChapterTitle: '第一章',
        progress: 50,
        committedChapterId: 'chapter-1',
        newlyDownloaded: true,
      ),
    );
    return _done.future;
  }

  @override
  void cancel() {
    if (!_done.isCompleted) {
      _done.complete(const <ChapterDownloadResult>[
        ChapterDownloadResult(
          chapterId: 'chapter-1',
          title: '第一章',
          status: ChapterDownloadStatus.success,
        ),
      ]);
    }
  }
}

class _ResumedExecutor extends DownloadExecutor {
  _ResumedExecutor(super.source);

  @override
  Future<List<ChapterDownloadResult>> downloadWork({
    required Work work,
    required List<ChapterRef> chapters,
    DownloadProgress? onProgress,
  }) async {
    onProgress?.call(
      const DownloadProgressUpdate(
        completedChapters: 2,
        totalChapters: 2,
        currentChapterTitle: '第二章',
        progress: 100,
      ),
    );
    return const <ChapterDownloadResult>[
      ChapterDownloadResult(
        chapterId: 'chapter-1',
        title: '第一章',
        status: ChapterDownloadStatus.skipped,
      ),
      ChapterDownloadResult(
        chapterId: 'chapter-2',
        title: '第二章',
        status: ChapterDownloadStatus.skipped,
      ),
    ];
  }
}

Future<void> _waitFor(bool Function() condition) async {
  final deadline = DateTime.now().add(const Duration(seconds: 2));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Timed out waiting for download state');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test(
    'pause keeps committed chapter checkpoint and remains resumable',
    () async {
      final session = AppSession();
      final store = DownloadStore(
        session,
        executorFactory: _ControlledExecutor.new,
        downloadPreflight: (_, __, chapters) async => chapters,
        downloadConditionCheck: () async {},
      );

      await store.startDownload(
        source: _source,
        work: _work,
        chapters: _chapters,
      );
      final taskId = store.tasks.single.id;
      await _waitFor(() => store.tasks.single.status == 'running');

      await _waitFor(() => store.tasks.single.successChapters == 1);
      await store.pause(taskId);
      await _waitFor(() => store.tasks.single.status == 'paused');

      final task = store.tasks.single;
      expect(task.completedChapters, 1);
      expect(task.successChapters, 1);
      expect(task.progress, 50);

      final prefs = await SharedPreferences.getInstance();
      final persisted =
          jsonDecode(prefs.getString('download_tasks_v1')!) as List;
      final saved = Map<String, dynamic>.from(persisted.single as Map);
      expect(saved['status'], 'paused');
      expect(saved['completed_chapters'], 1);
      expect(saved['success_chapters'], 1);

      store.dispose();
    },
  );

  test(
    'process-killed running task automatically resumes from checkpoint',
    () async {
      final interrupted = LocalDownloadTask(
        id: 'task-resume',
        work: _work,
        chapters: _chapters,
        status: 'running',
        progress: 50,
        completedChapters: 1,
        currentChapterTitle: '第二章',
        currentChapterIndex: 3,
        currentChapterTotal: 12,
        receivedBytes: 4096,
        successChapters: 1,
        createdAt: DateTime.utc(2026, 7, 14),
      );
      SharedPreferences.setMockInitialValues({
        'download_tasks_v1': jsonEncode([interrupted.toJson()]),
      });

      final store = DownloadStore(
        AppSession(),
        executorFactory: _ResumedExecutor.new,
        downloadConditionCheck: () async {},
      );
      await store.restore();

      await _waitFor(() => store.tasks.single.status == 'completed');

      expect(store.tasks.single.completedChapters, 2);
      expect(store.tasks.single.successChapters, 1);
      store.dispose();
    },
  );

  test(
    'complete files found by preflight never start another download',
    () async {
      var executorCreations = 0;
      final store = DownloadStore(
        AppSession(),
        executorFactory: (source) {
          executorCreations++;
          return _ControlledExecutor(source);
        },
        downloadPreflight: (_, __, ___) async => const <ChapterRef>[],
        downloadConditionCheck: () async {},
      );

      await store.startDownload(
        source: _source,
        work: _work,
        chapters: _chapters.reversed.toList(),
      );

      final task = store.tasks.single;
      expect(task.status, 'completed');
      expect(task.completedChapters, 2);
      expect(task.chapters.map((chapter) => chapter.id), [
        'chapter-1',
        'chapter-2',
      ]);
      expect(task.successChapters, 0);
      expect(executorCreations, 0);
      store.dispose();
    },
  );

  test(
    'cancelling a free local task retains the committed chapter checkpoint',
    () async {
      final store = DownloadStore(
        AppSession(),
        executorFactory: _ControlledExecutor.new,
        downloadPreflight: (_, __, chapters) async => chapters,
        downloadConditionCheck: () async {},
      );
      addTearDown(store.dispose);
      await store.startDownload(
        source: _source,
        work: _work,
        chapters: _chapters,
      );
      await _waitFor(() => store.tasks.single.successChapters == 1);
      store.cancel(store.tasks.single.id);
      await _waitFor(() => store.tasks.single.status == 'cancelled');
      expect(store.tasks.single.successChapters, 1);
      expect(store.tasks.single.completedChapters, 1);
    },
  );
}
