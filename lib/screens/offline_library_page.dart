import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../core/storage/offline_store.dart';
import '../models/models.dart';
import '../stores/library_store.dart';
import '../services/local_book_importer.dart';
import '../services/local_book_parser.dart' show naturalBookOrder;
import '../services/reading_progress_cache.dart';
import '../widgets/collection_ui.dart';
import '../widgets/common.dart';
import '../widgets/studio_ui.dart';

class OfflineLibraryPage extends StatefulWidget {
  const OfflineLibraryPage({
    super.key,
    this.embedded = false,
    this.home = false,
  });

  final bool embedded;
  final bool home;
  @override
  State<OfflineLibraryPage> createState() => _OfflineLibraryPageState();
}

class _OfflineLibraryPageState extends State<OfflineLibraryPage> {
  ContentType? _filter;
  final _search = TextEditingController();
  String _query = '';
  String _sort = 'recent';

  Future<void> _chooseImport() async {
    final directory = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (sheetContext) => Padding(
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.description_outlined),
              title: const Text('导入文件'),
              subtitle: const Text('TXT、文本 EPUB、CBZ 或 ZIP'),
              onTap: () => Navigator.of(sheetContext).pop(false),
            ),
            ListTile(
              leading: const Icon(Icons.folder_open_rounded),
              title: const Text('导入书籍文件夹'),
              subtitle: const Text('选择一本书的目录，按章节读取正文或图片'),
              onTap: () => Navigator.of(sheetContext).pop(true),
            ),
          ],
        ),
      ),
    );
    if (directory != null && mounted) await _import(directory: directory);
  }

  Future<void> _import({bool directory = false}) async {
    try {
      final work = await LocalBookImporter.instance.pickAndImport(
        directory: directory,
      );
      if (!mounted || work == null) return;
      await context.read<LibraryStore>().refresh();
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('已导入 ${work.title}')));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.toString().replaceFirst('FormatException: ', '')),
          ),
        );
      }
    }
  }

  Widget _importButton({bool compact = false}) => ValueListenableBuilder<bool>(
    valueListenable: LocalBookImporter.instance.busy,
    builder: (_, busy, __) => compact
        ? IconButton.filledTonal(
            tooltip: busy ? '正在导入' : '导入图书',
            onPressed: busy ? null : _chooseImport,
            icon: busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.add_rounded),
          )
        : FilledButton.icon(
            onPressed: busy ? null : _chooseImport,
            icon: busy
                ? const SizedBox(
                    width: 17,
                    height: 17,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.add_rounded, size: 20),
            label: Text(busy ? '正在导入' : '导入图书'),
          ),
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        context.read<LibraryStore>().refresh();
      }
    });
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Widget _importProgress() => ValueListenableBuilder<bool>(
    valueListenable: LocalBookImporter.instance.busy,
    builder: (_, busy, __) => !busy
        ? const SizedBox.shrink()
        : ValueListenableBuilder<String>(
            valueListenable: LocalBookImporter.instance.status,
            builder: (_, status, __) => Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Column(
                children: [
                  const LinearProgressIndicator(),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          status,
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                      TextButton(
                        onPressed:
                            status.startsWith('正在保存') ||
                                status.startsWith('正在取消')
                            ? null
                            : () => LocalBookImporter.instance.cancel(),
                        child: const Text('取消'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
  );

  Widget _searchAndSort() => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: Row(
      children: [
        Expanded(
          child: TextField(
            controller: _search,
            onChanged: (value) => setState(() => _query = value.trim()),
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: '搜索本地图书',
              isDense: true,
              prefixIcon: const Icon(Icons.search_rounded, size: 20),
              suffixIcon: _query.isEmpty
                  ? null
                  : IconButton(
                      tooltip: '清除搜索',
                      onPressed: () {
                        _search.clear();
                        setState(() => _query = '');
                      },
                      icon: const Icon(Icons.close_rounded, size: 18),
                    ),
            ),
          ),
        ),
        PopupMenuButton<String>(
          tooltip: '图书排序',
          initialValue: _sort,
          onSelected: (value) => setState(() => _sort = value),
          icon: const Icon(Icons.sort_rounded),
          itemBuilder: (_) => const [
            PopupMenuItem(value: 'recent', child: Text('最近阅读')),
            PopupMenuItem(value: 'name', child: Text('按书名')),
            PopupMenuItem(value: 'imported', child: Text('最近导入')),
          ],
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final store = context.watch<LibraryStore>();
    final cs = Theme.of(context).colorScheme;
    final body = RefreshIndicator(
      onRefresh: store.refresh,
      child: _buildBody(store),
    );
    if (widget.embedded) {
      return Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 12, 22, 0),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Column(
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      ..._filters(),
                      _importButton(),
                      IconButton(
                        tooltip: '刷新离线作品',
                        onPressed: store.refresh,
                        icon: const Icon(Icons.refresh_rounded, size: 20),
                      ),
                    ],
                  ),
                  if (store.works.isNotEmpty) _searchAndSort(),
                  _importProgress(),
                ],
              ),
            ),
          ),
          Expanded(child: body),
        ],
      );
    }
    return Scaffold(
      body: FixedHeaderPageBody(
        appBar: StudioPageHeader(
          key: const ValueKey('offline-library-app-bar'),
          title: widget.home ? '我的书库' : '离线作品',
          subtitle: '你的图书 随时可读',
          actions: [
            if (Navigator.of(context).canPop())
              IconButton(
                tooltip: '返回',
                icon: const Icon(Icons.arrow_back_rounded, size: 20),
                onPressed: () => Navigator.of(context).pop(),
              ),
            _importButton(compact: true),
            if (widget.home)
              IconButton(
                tooltip: '插件与仓库',
                icon: const Icon(Icons.extension_outlined),
                onPressed: () => context.push('/plugins'),
              ),
          ],
        ),
        header: Padding(
          padding: const EdgeInsets.fromLTRB(22, 0, 22, 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              StudioPanel(
                key: const ValueKey('library-offline-banner'),
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 14,
                ),
                child: Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: cs.primary.withValues(alpha: .1),
                        borderRadius: BorderRadius.circular(13),
                      ),
                      child: Icon(
                        Icons.offline_pin_outlined,
                        size: 21,
                        color: cs.primary,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            '阅读 从你的收藏开始',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            '本地 ${store.works.length} 部 · 无需账号即可阅读',
                            style: TextStyle(
                              fontSize: 11,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Wrap(spacing: 8, runSpacing: 6, children: _filters()),
              if (store.works.isNotEmpty) _searchAndSort(),
              _importProgress(),
            ],
          ),
        ),
        body: body,
      ),
    );
  }

  List<Widget> _filters() => [
    ChoiceChip(
      label: const Text('全部'),
      selected: _filter == null,
      showCheckmark: false,
      onSelected: (_) => setState(() => _filter = null),
    ),
    ChoiceChip(
      label: const Text('漫画'),
      selected: _filter == ContentType.comic,
      showCheckmark: false,
      onSelected: (_) => setState(() => _filter = ContentType.comic),
    ),
    ChoiceChip(
      label: const Text('小说'),
      selected: _filter == ContentType.novel,
      showCheckmark: false,
      onSelected: (_) => setState(() => _filter = ContentType.novel),
    ),
  ];

  Widget _buildBody(LibraryStore store) {
    if (store.loading && store.works.isEmpty) {
      return const LoadingGrid();
    }
    if (store.error != null && store.works.isEmpty) {
      return collectionStateScroll(
        ErrorRetry(message: store.error!, onRetry: store.refresh),
      );
    }
    final works = store.works
        .where(
          (w) =>
              (_filter == null || w.contentType == _filter) &&
              (_query.isEmpty ||
                  '${w.title}\n${w.author}'.toLowerCase().contains(
                    _query.toLowerCase(),
                  )),
        )
        .toList();
    if (_sort == 'name') {
      works.sort((a, b) => naturalBookOrder(a.title, b.title));
    }
    if (_sort == 'recent') {
      works.sort(
        (a, b) => (store.lastReadAt(b) ?? DateTime(1970)).compareTo(
          store.lastReadAt(a) ?? DateTime(1970),
        ),
      );
    }
    if (works.isEmpty) {
      return collectionStateScroll(
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CollectionEmpty(
              icon: Icons.auto_stories_outlined,
              title: _query.isNotEmpty
                  ? '没有找到这本书'
                  : store.works.isEmpty
                  ? '第一本故事 由你带来'
                  : '这里还没有${_filter == ContentType.novel ? '小说' : '漫画'}',
              subtitle: _query.isNotEmpty
                  ? '试试其他书名或作者'
                  : '导入文件或整本书的文件夹\n小说与漫画都可离线阅读',
            ),
            _importButton(),
            const SizedBox(height: 10),
            TextButton.icon(
              onPressed: () => context.push('/plugins'),
              icon: const Icon(Icons.extension_outlined),
              label: const Text('添加插件与仓库'),
            ),
          ],
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) => CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          if (_query.isEmpty &&
              store.recent
                  .where(
                    (e) => _filter == null || e.work.contentType == _filter,
                  )
                  .isNotEmpty)
            SliverToBoxAdapter(
              child: _recentReading(
                store.recent.firstWhere(
                  (e) => _filter == null || e.work.contentType == _filter,
                ),
              ),
            ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(22, 16, 22, 20),
              child: StudioSectionTitle(
                title: '随时可读',
                trailing: CollectionPill(
                  label: '${works.length} 部',
                  icon: Icons.check_rounded,
                ),
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(22, 0, 22, 28),
            sliver: SliverGrid(
              gridDelegate: collectionGridDelegate(
                context,
                constraints.maxWidth,
              ),
              delegate: SliverChildBuilderDelegate((_, index) {
                final work = works[index];
                return CollectionCoverCard(
                  title: work.title,
                  cover: work.cover,
                  source: work.source,
                  subtitle: work.author.isNotEmpty
                      ? work.author
                      : (work.contentType == ContentType.novel ? '小说' : '漫画'),
                  badge: work.source == 'local' ? '本地' : '已离线',
                  onTap: () => _openWork(context, work),
                  onMore: () => _showOptions(context, store, work),
                  onLongPress: () {
                    HapticFeedback.mediumImpact();
                    _showOptions(context, store, work);
                  },
                );
              }, childCount: works.length),
            ),
          ),
        ],
      ),
    );
  }

  Widget _recentReading(LocalReadingEntry entry) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 18, 22, 0),
      child: StudioPanel(
        padding: EdgeInsets.zero,
        child: InkWell(
          borderRadius: BorderRadius.circular(22),
          onTap: () => _continueReading(entry),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Icon(
                  Icons.play_circle_fill_rounded,
                  size: 38,
                  color: cs.primary,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '继续阅读',
                        style: TextStyle(
                          fontSize: 11,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        entry.work.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 16,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        entry.positionLabel,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right_rounded, size: 20),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _continueReading(LocalReadingEntry entry) async {
    try {
      final chapters = await context.read<LibraryStore>().chapters(
        entry.work.source,
        entry.work.workId,
      );
      final progress = await ReadingProgressCache.read(
        entry.work.source,
        entry.work.workId,
      );
      if (!mounted || chapters.isEmpty) return;
      final chapter =
          chapters.where((c) => c.id == progress?.chapterId).firstOrNull ??
          chapters.where((c) => c.id == entry.chapter.id).firstOrNull ??
          chapters.first;
      context.push(
        '/read/${entry.work.source}/${Uri.encodeComponent(entry.work.workId)}/${Uri.encodeComponent(chapter.id)}',
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('阅读位置读取失败，请重试')));
      }
    }
  }

  void _openWork(BuildContext context, Work work) {
    showModalBottomSheet(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _OfflineChapterSheet(work: work),
    );
  }

  void _showOptions(BuildContext context, LibraryStore store, Work work) {
    showModalBottomSheet(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: Text(
                  work.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: const Text('已下载的内容保存在这台设备中'),
              ),
              ListTile(
                leading: const Icon(Icons.menu_book_outlined),
                title: const Text('查看离线章节'),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  _openWork(context, work);
                },
              ),
              ListTile(
                leading: Icon(
                  Icons.delete_outline_rounded,
                  color: Theme.of(context).colorScheme.error,
                ),
                title: const Text('删除离线作品'),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  _confirmDelete(context, store, work);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _confirmDelete(BuildContext context, LibraryStore store, Work work) {
    showDialog(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('删除离线作品'),
        content: Text('将删除「${work.title}」及全部已下载章节，不可恢复。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () async {
              Navigator.of(dialogContext).pop();
              try {
                await store.delete(work.source, work.workId);
                if (context.mounted) {
                  ScaffoldMessenger.of(context)
                      .showSnackBar(const SnackBar(content: Text('离线作品已删除')));
                }
              } catch (_) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context)
                      .showSnackBar(const SnackBar(content: Text('删除失败，请重试')));
                }
              }
            },
            child: const Text('删除'),
          ),
        ],
      ),
    );
  }
}

class _OfflineChapterSheet extends StatefulWidget {
  const _OfflineChapterSheet({required this.work});
  final Work work;
  @override
  State<_OfflineChapterSheet> createState() => _OfflineChapterSheetState();
}

class _OfflineChapterSheetState extends State<_OfflineChapterSheet> {
  List<ChapterRef> _chapters = const [];
  bool _loading = true;
  bool _failed = false;
  String? _resumeChapter;
  int _resumePage = 0;
  String _chapterQuery = '';

  @override
  void initState() {
    super.initState();
    _loadChapters();
  }

  Future<void> _loadChapters() async {
    try {
      final chapters = await OfflineStore.instance.listChapters(
        widget.work.source,
        widget.work.workId,
      );
      final progress = await ReadingProgressCache.read(
        widget.work.source,
        widget.work.workId,
      );
      if (mounted) {
        setState(() {
          _chapters = chapters;
          _resumeChapter = chapters.any((c) => c.id == progress?.chapterId)
              ? progress?.chapterId
              : null;
          _resumePage = _resumeChapter == null ? 0 : progress!.pageIndex;
          _loading = false;
          _failed = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _failed = true;
        });
      }
    }
  }

  void _openChapter(String chapterId) {
    final router = GoRouter.of(context);
    final path =
        '/read/${widget.work.source}/${Uri.encodeComponent(widget.work.workId)}/${Uri.encodeComponent(chapterId)}';
    Navigator.of(context).pop();
    WidgetsBinding.instance.addPostFrameCallback((_) => router.push(path));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final visibleChapters = _chapters
        .where(
          (c) =>
              _chapterQuery.isEmpty ||
              c.title.toLowerCase().contains(_chapterQuery.toLowerCase()),
        )
        .toList();
    return DraggableScrollableSheet(
      initialChildSize: .82,
      minChildSize: .4,
      maxChildSize: .95,
      expand: false,
      builder: (_, controller) => SafeArea(
        top: false,
        child: CustomScrollView(
          controller: controller,
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(22, 12, 22, 0),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 36,
                        height: 4,
                        decoration: BoxDecoration(
                          color: cs.outlineVariant,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                    ),
                    const SizedBox(height: 24),
                    Text(
                      widget.work.title,
                      style: const TextStyle(
                        fontSize: 25,
                        height: 1.25,
                        letterSpacing: -.6,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 9),
                    Text(
                      '${_chapters.length} 章已离线 · 可直接阅读',
                      style: TextStyle(
                        fontSize: 12,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 20),
                    FilledButton.icon(
                      onPressed: _chapters.isEmpty
                          ? null
                          : () => _openChapter(
                              _resumeChapter ?? _chapters.first.id,
                            ),
                      icon: const Icon(Icons.play_arrow_rounded),
                      label: Text(_resumeChapter == null ? '从第一章开始' : '继续阅读'),
                    ),
                    if (_resumeChapter != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        '${_chapters.firstWhere((c) => c.id == _resumeChapter).title} · '
                        '第 ${_resumePage + 1} ${widget.work.contentType == ContentType.comic ? '页' : '段'}',
                        style: TextStyle(
                          fontSize: 12,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                    const SizedBox(height: 26),
                    const StudioSectionTitle(title: '离线目录'),
                    if (_chapters.length > 20)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: TextField(
                          onChanged: (value) =>
                              setState(() => _chapterQuery = value.trim()),
                          decoration: const InputDecoration(
                            hintText: '查找章节',
                            prefixIcon: Icon(Icons.search_rounded),
                          ),
                        ),
                      ),
                    const SizedBox(height: 14),
                  ],
                ),
              ),
            ),
            if (_loading)
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                ),
              )
            else if (_failed)
              SliverToBoxAdapter(
                child: ErrorRetry(
                  message: '离线目录读取失败，请重试',
                  onRetry: _loadChapters,
                ),
              )
            else if (_chapters.isEmpty)
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: 22, vertical: 24),
                  child: Text('尚无完整下载的章节。'),
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(22, 0, 22, 24),
                sliver: SliverList.builder(
                  itemCount: visibleChapters.length,
                  itemBuilder: (_, index) {
                    final chapter = visibleChapters[index];
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      minVerticalPadding: 15,
                      leading: SizedBox(
                        width: 32,
                        child: Text(
                          '${_chapters.indexWhere((c) => c.id == chapter.id) + 1}'
                              .padLeft(2, '0'),
                          style: TextStyle(
                            fontSize: 12,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ),
                      title: Text(
                        chapter.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 14, height: 1.4),
                      ),
                      selected: chapter.id == _resumeChapter,
                      trailing: Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                        color: cs.outline,
                      ),
                      onTap: () => _openChapter(chapter.id),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}
