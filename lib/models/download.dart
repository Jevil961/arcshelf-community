/// 下载任务模型
library arcshelf.models.download;

/// 下载任务
class DownloadTask {
  const DownloadTask({
    required this.taskId,
    required this.status,
    required this.progress,
    required this.source,
    required this.workId,
    required this.title,
    required this.executionMode,
    this.chapterCount = 0,
    this.completedChapters = 0,
    this.failedChapters = 0,
    this.currentChapterTitle = '',
    this.outputFormat = 'epub',
    this.outputMode = 'merged',
    this.downloadUrl,
    this.files = const [],
    this.clientFiles = const [],
    this.error = '',
    this.errorAction = '',
    this.canCancel = false,
    this.canRetry = false,
    this.canResume = false,
    this.terminal = false,
    this.createdAt,
  });

  factory DownloadTask.fromJson(Map<String, dynamic> j) => DownloadTask(
    taskId: (j['task_id'] ?? '').toString(),
    status: j['status'] ?? 'queued',
    progress: (j['progress'] ?? 0).toDouble(),
    source: j['source'] ?? '',
    workId: j['work_id'] ?? '',
    title: j['title'] ?? '',
    executionMode: j['execution_mode'] ?? 'client',
    chapterCount: j['chapter_count'] ?? 0,
    completedChapters: j['completed_chapters'] ?? 0,
    failedChapters: j['failed_chapters'] ?? 0,
    currentChapterTitle: j['current_chapter_title'] ?? '',
    outputFormat: j['output_format'] ?? 'epub',
    outputMode: j['output_mode'] ?? 'merged',
    downloadUrl: j['download_url'],
    files: List<String>.from(j['download_files'] ?? const []),
    clientFiles: List<String>.from(j['client_files'] ?? const []),
    error: j['error'] ?? '',
    errorAction: j['error_action'] ?? '',
    canCancel: j['can_cancel'] ?? false,
    canRetry: j['can_retry'] ?? false,
    canResume: j['can_resume'] ?? false,
    terminal: j['terminal'] ?? false,
    createdAt: j['created_at'] != null
        ? DateTime.tryParse(j['created_at'].toString())
        : null,
  );

  final String taskId;
  final String status;
  final double progress;
  final String source;
  final String workId;
  final String title;
  final String executionMode; // server | client
  final int chapterCount;
  final int completedChapters;
  final int failedChapters;
  final String currentChapterTitle;
  final String outputFormat;
  final String outputMode;
  final String? downloadUrl;
  final List<String> files;
  final List<String> clientFiles;
  final String error;
  final String errorAction;
  final bool canCancel;
  final bool canRetry;
  final bool canResume;
  final bool terminal;
  final DateTime? createdAt;

  bool get active => !terminal;
  bool get fileReady =>
      downloadUrl != null || files.isNotEmpty || clientFiles.isNotEmpty;
}
