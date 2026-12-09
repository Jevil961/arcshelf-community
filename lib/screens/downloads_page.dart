import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:go_router/go_router.dart';

import '../core/operation_error.dart';

import '../core/crawler/crawler_engine.dart';
import '../models/models.dart';
import '../stores/download_store.dart';
import '../widgets/collection_ui.dart';
import '../widgets/common.dart';
import '../widgets/studio_ui.dart';
import 'offline_library_page.dart';

class DownloadsPage extends StatefulWidget {
  const DownloadsPage({super.key});
  @override
  State<DownloadsPage> createState() => _DownloadsPageState();
}

class _DownloadsPageState extends State<DownloadsPage> {
  DateTime? _lastRefresh;
  static const _refreshThrottle = Duration(milliseconds: 800);

  Future<void> _onRefresh() async {
    final now = DateTime.now();
    if (_lastRefresh != null &&
        now.difference(_lastRefresh!) < _refreshThrottle) {
      return;
    }
    _lastRefresh = now;
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<DownloadStore>();
    final cs = Theme.of(context).colorScheme;
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        body: FixedHeaderPageBody(
          templatePage: 'downloads',
          appBar: StudioPageHeader(
            key: const ValueKey('downloads-app-bar'),
            title: '下载',
            subtitle: '任务与离线图书',
            actions: [
              IconButton.filledTonal(
                tooltip: '刷新下载',
                onPressed: _onRefresh,
                icon: const Icon(Icons.refresh_rounded, size: 20),
              ),
            ],
          ),
          header: Padding(
            padding: const EdgeInsets.fromLTRB(22, 0, 22, 8),
            child: Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: cs.surfaceContainerLow,
                borderRadius: BorderRadius.circular(18),
              ),
              child: TabBar(
                labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                dividerHeight: 0,
                indicatorSize: TabBarIndicatorSize.tab,
                labelColor: cs.primary,
                labelStyle: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
                indicator: BoxDecoration(
                  color: cs.primary.withValues(alpha: .13),
                  borderRadius: BorderRadius.circular(14),
                ),
                tabs: [
                  Tab(
                    child: Text(
                      '下载中',
                      semanticsLabel: '下载中，${store.activeTasks.length} 个任务',
                    ),
                  ),
                  const Tab(text: '离线作品'),
                  Tab(
                    child: Text(
                      '记录',
                      semanticsLabel: '下载记录，${store.history.length} 个任务',
                    ),
                  ),
                ],
              ),
            ),
          ),
          body: TabBarView(
            children: [
              RefreshIndicator(
                onRefresh: _onRefresh,
                child: _TaskList(
                  tasks: store.activeTasks,
                  store: store,
                  history: false,
                ),
              ),
              const OfflineLibraryPage(embedded: true),
              RefreshIndicator(
                onRefresh: _onRefresh,
                child: _TaskList(
                  tasks: store.history,
                  store: store,
                  history: true,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TaskList extends StatelessWidget {
  const _TaskList({
    required this.tasks,
    required this.store,
    required this.history,
  });
  final List<LocalDownloadTask> tasks;
  final DownloadStore store;
  final bool history;

  @override
  Widget build(BuildContext context) {
    if (tasks.isEmpty) {
      return collectionStateScroll(
        CollectionEmpty(
          icon: history
              ? Icons.check_circle_outline_rounded
              : Icons.download_for_offline_outlined,
          title: history ? '暂无下载记录' : '没有进行中的下载',
          subtitle: history
              ? '完成、取消和未完成的任务会留在这里。'
              : '在作品详情页选择章节，\n下载完成后就能前往「离线作品」阅读。',
        ),
      );
    }
    return ListView.separated(
      key: PageStorageKey(history ? 'download-history' : 'download-active'),
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(22, 16, 22, 28),
      itemCount: tasks.length,
      separatorBuilder: (_, __) => const SizedBox(height: 14),
      itemBuilder: (_, index) => _TaskCard(task: tasks[index], store: store),
    );
  }
}

class _TaskCard extends StatelessWidget {
  const _TaskCard({required this.task, required this.store});
  final LocalDownloadTask task;
  final DownloadStore store;

  String _fmtBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
    }
    return '${(bytes / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
  }

  String get _statusLabel => switch (task.status) {
    'queued' => '等待下载',
    'running' => '正在下载',
    'pausing' => '正在暂停',
    'paused' => '已暂停',
    'completed' => '已完成',
    'partial' => '部分完成',
    'failed' => '下载失败',
    'cancelled' => '已取消',
    _ => '等待更新',
  };

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isComic = task.work.contentType == ContentType.comic;
    final referer =
        CrawlerEngine.instance
            .sourceDef(task.work.source)
            ?.config['cdn_referer']
            ?.toString() ??
        '';
    final failed = task.status == 'failed' || task.failedChapters > 0;
    final statusColor = failed
        ? cs.error
        : (task.status == 'running' || task.status == 'completed'
              ? cs.primary
              : cs.onSurfaceVariant);
    return StudioPanel(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 60,
                height: 80,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(11),
                  child: task.work.cover.trim().isEmpty
                      ? TitleCoverPlaceholder(title: task.work.title)
                      : ProtectedImage(
                          ticketOrUrl: task.work.cover,
                          referer: referer,
                          placeholder: TitleCoverPlaceholder(
                            title: task.work.title,
                          ),
                          fit: BoxFit.cover,
                        ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      task.work.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        height: 1.35,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 7,
                      runSpacing: 6,
                      children: [
                        CollectionPill(label: isComic ? '漫画' : '小说'),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: statusColor.withValues(alpha: .09),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            _statusLabel,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: statusColor,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          if (!task.terminal) ...[
            if (task.currentChapterTitle.isNotEmpty) ...[
              Text(
                task.currentChapterTitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.4,
                  color: cs.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 11),
            ],
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: LinearProgressIndicator(
                value: (task.progress / 100).clamp(0.0, 1.0),
                minHeight: 5,
                backgroundColor: cs.primary.withValues(alpha: .1),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 12,
              runSpacing: 7,
              children: [
                _metric(
                  context,
                  '${task.completedChapters}/${task.chapters.length} 章',
                ),
                _metric(
                  context,
                  '${task.progress.toStringAsFixed(0)}%',
                  accent: true,
                ),
                if (task.speedBps > 0)
                  _metric(context, '${_fmtBytes(task.speedBps)}/s'),
                if (task.receivedBytes > 0)
                  _metric(context, _fmtBytes(task.receivedBytes)),
              ],
            ),
            if (isComic &&
                task.currentChapterTotal > 0 &&
                task.currentChapterIndex >= 0)
              Padding(
                padding: const EdgeInsets.only(top: 9),
                child: Text(
                  '当前章节 · ${task.currentChapterIndex}/${task.currentChapterTotal} 张图片',
                  style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
                ),
              ),
            if (task.status == 'paused' && task.error.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  task.error,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.5,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ),
            const SizedBox(height: 14),
            Align(
              alignment: Alignment.centerRight,
              child: Wrap(
                spacing: 5,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  TextButton(
                    onPressed: () => _confirmCancel(context),
                    child: const Text('取消下载'),
                  ),
                  if (task.error.contains('Wi-Fi') || task.error.contains('电量'))
                    TextButton(
                      onPressed: () => context.push('/settings/downloads'),
                      child: const Text('调整下载条件'),
                    ),
                  if (task.error.contains('空间'))
                    TextButton(
                      onPressed: () => context.push('/storage'),
                      child: const Text('管理存储'),
                    ),
                  if (task.error.contains('目录') ||
                      task.error.contains('位置') ||
                      task.error.contains('授权'))
                    TextButton(
                      onPressed: () => context.push('/storage/location'),
                      child: const Text('重新选择位置'),
                    ),
                  if (task.status == 'running' || task.status == 'queued')
                    FilledButton.tonalIcon(
                      onPressed: () => store.pause(task.id),
                      icon: const Icon(Icons.pause_rounded, size: 17),
                      label: const Text('暂停'),
                    )
                  else if (task.status == 'paused')
                    FilledButton.tonalIcon(
                      onPressed: () async {
                        try {
                          await store.retry(task.id);
                        } catch (e) {
                          if (context.mounted)
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text(operationError(e))),
                            );
                        }
                      },
                      icon: const Icon(Icons.play_arrow_rounded, size: 17),
                      label: const Text('继续'),
                    )
                  else if (task.status == 'pausing')
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 12),
                      child: Text('暂停中…'),
                    ),
                ],
              ),
            ),
          ] else ...[
            Text(
              _resultSummary,
              style: TextStyle(
                fontSize: 12,
                height: 1.5,
                color: failed ? cs.error : cs.onSurfaceVariant,
              ),
            ),
            if (task.error.isNotEmpty && task.status == 'failed')
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  task.error,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, height: 1.5, color: cs.error),
                ),
              ),
            Align(
              alignment: Alignment.centerRight,
              child: Wrap(
                children: [
                  if (task.status != 'completed')
                    TextButton.icon(
                      onPressed: () async {
                        try {
                          await store.retry(task.id);
                        } catch (e) {
                          if (context.mounted)
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text(operationError(e))),
                            );
                        }
                      },
                      icon: const Icon(Icons.refresh),
                      label: const Text('重试未完成章节'),
                    ),
                  TextButton.icon(
                    onPressed: () => store.removeTask(task.id),
                    icon: const Icon(Icons.close_rounded, size: 16),
                    label: const Text('移除记录'),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  String get _resultSummary {
    if (task.failedChapters > 0) {
      return '${task.completedChapters}/${task.chapters.length} 章完成 · ${task.failedChapters} 章失败';
    }
    if (task.status == 'completed') {
      return '全部 ${task.completedChapters} 章已保存'
          '${task.receivedBytes > 0 ? ' · ${_fmtBytes(task.receivedBytes)}' : ''}';
    }
    if (task.status == 'cancelled') {
      return '已保留完成的 ${task.completedChapters}/${task.chapters.length} 章';
    }
    return '${task.completedChapters}/${task.chapters.length} 章完成';
  }

  Widget _metric(BuildContext context, String text, {bool accent = false}) =>
      Text(
        text,
        style: TextStyle(
          fontSize: 11,
          fontWeight: accent ? FontWeight.w700 : FontWeight.w400,
          color: accent
              ? Theme.of(context).colorScheme.primary
              : Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      );

  void _confirmCancel(BuildContext context) {
    showDialog(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('取消下载？'),
        content: const Text('已完成的章节会继续保存在「离线作品」。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('继续下载'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(dialogContext);
              WidgetsBinding.instance.addPostFrameCallback(
                (_) => store.cancel(task.id),
              );
            },
            child: const Text('取消任务'),
          ),
        ],
      ),
    );
  }
}
