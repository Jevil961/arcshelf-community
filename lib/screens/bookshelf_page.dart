import '../widgets/template_sections.dart';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../core/crawler/crawler_engine.dart';
import '../models/models.dart';
import '../services/reading_progress_cache.dart';
import '../stores/bookshelf_store.dart';
import '../widgets/collection_ui.dart';
import '../widgets/common.dart';
import '../widgets/studio_ui.dart';
import '../models/app_design.dart';
import '../widgets/design_ui.dart';

class BookshelfPage extends StatefulWidget {
  const BookshelfPage({super.key});
  @override
  State<BookshelfPage> createState() => _BookshelfPageState();
}

class _BookshelfPageState extends State<BookshelfPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  bool _editing = false;
  int _selectedTab = 0;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 2, vsync: this)..addListener(_onTabChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        context.read<BookshelfStore>().refresh();
      }
    });
  }

  void _onTabChanged() {
    if (_selectedTab != _tabs.index) {
      setState(() => _selectedTab = _tabs.index);
    }
  }

  @override
  void dispose() {
    _tabs.removeListener(_onTabChanged);
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final loading = context.select((BookshelfStore s) => s.loading);
    final bookmarks = context.select((BookshelfStore s) => s.bookmarks);
    final recent = context.select((BookshelfStore s) => s.recent);
    final bookmarksError = context.select(
      (BookshelfStore s) => s.bookmarksError,
    );
    final recentError = context.select((BookshelfStore s) => s.recentError);
    final store = context.read<BookshelfStore>();
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      body: FixedHeaderPageBody(
        appBar: StudioPageHeader(
          key: const ValueKey('bookshelf-app-bar'),
          title: '我的书架',
          subtitle: '读到哪里，故事就等在哪里。',
          actions: [
            if (_selectedTab == 0 && recent.isNotEmpty)
              IconButton(
                tooltip: '清空阅读足迹',
                icon: const Icon(Icons.delete_sweep_outlined),
                onPressed: store.historyBusy
                    ? null
                    : () => _confirmHistory(store),
              ),
            IconButton.filledTonal(
              tooltip: '刷新书架',
              icon: const Icon(Icons.refresh_rounded, size: 20),
              onPressed: store.refresh,
            ),
          ],
        ),
        header: Padding(
          padding: const EdgeInsets.fromLTRB(22, 0, 22, 8),
          child: Row(
            children: [
              Expanded(
                child: !AppDesign.of(context).original
                    ? DesignSegments<int>(
                        labels: const {0: '最近阅读', 1: '我的收藏'},
                        selected: _selectedTab,
                        onChanged: _tabs.animateTo,
                      )
                    : Container(
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          color: cs.surfaceContainerLow,
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: TabBar(
                          controller: _tabs,
                          dividerHeight: 0,
                          indicatorSize: TabBarIndicatorSize.tab,
                          labelStyle: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                          indicator: BoxDecoration(
                            color: cs.primary.withValues(alpha: .13),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          labelColor: cs.primary,
                          tabs: const [
                            Tab(text: '最近阅读'),
                            Tab(text: '我的收藏'),
                          ],
                        ),
                      ),
              ),
              if ((_selectedTab == 1 && bookmarks.isNotEmpty) ||
                  (_selectedTab == 0 && recent.isNotEmpty)) ...[
                const SizedBox(width: 8),
                TextButton(
                  onPressed: () => setState(() => _editing = !_editing),
                  child: Text(_editing ? '完成' : '管理'),
                ),
              ],
            ],
          ),
        ),
        body: TabBarView(
          controller: _tabs,
          children: [
            RefreshIndicator(
              onRefresh: store.refresh,
              child: _buildShelf(
                items: recent,
                loading: loading,
                error: recentError,
                store: store,
                recent: true,
              ),
            ),
            RefreshIndicator(
              onRefresh: store.refresh,
              child: _buildShelf(
                items: bookmarks,
                loading: loading,
                error: bookmarksError,
                store: store,
                recent: false,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildShelf({
    required List<Bookmark> items,
    required bool loading,
    required String? error,
    required BookshelfStore store,
    required bool recent,
  }) {
    if (loading && items.isEmpty) {
      return const LoadingGrid();
    }
    if (error != null && items.isEmpty) {
      return collectionStateScroll(
        ErrorRetry(message: error, onRetry: store.refresh),
      );
    }
    if (items.isEmpty) {
      return collectionStateScroll(
        CollectionEmpty(
          icon: recent
              ? Icons.auto_stories_outlined
              : Icons.bookmark_add_outlined,
          title: recent ? '故事，从这里继续' : '为喜欢的故事留个位置',
          subtitle: recent ? '打开一部作品，阅读位置会自动保存在这里。' : '在作品详情页轻点收藏，就能随时找到它。',
        ),
      );
    }
    final gridItems = recent ? items.skip(1).toList(growable: false) : items;
    return LayoutBuilder(
      builder: (context, constraints) => CustomScrollView(
        key: PageStorageKey(recent ? 'recent-shelf' : 'saved-shelf'),
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: templateSections(context, 'shelf', {
          'status': [
            if (error != null)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(22, 12, 22, 0),
                  child: Text(
                    '暂时无法刷新，已保留上次的书架。',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
          ],
          'continue': [
            if (recent)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(22, 16, 22, 26),
                  child: _ContinueCard(
                    bookmark: items.first,
                    onRemove: () => _confirmHistory(store, items.first),
                  ),
                ),
              ),
          ],
          'books': [
            if (gridItems.isNotEmpty) ...[
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(22, recent ? 0 : 18, 22, 18),
                  child: StudioSectionTitle(
                    title: recent ? '阅读足迹' : '珍藏的故事',
                    trailing: CollectionPill(label: '${gridItems.length} 部'),
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(22, 0, 22, 28),
                sliver: AppearanceCollectionSliver(
                  gridDelegate: collectionGridDelegate(
                    context,
                    constraints.maxWidth,
                  ),
                  delegate: SliverChildBuilderDelegate((_, index) {
                    final b = gridItems[index];
                    return CollectionCoverCard(
                      title: b.title,
                      cover: b.cover,
                      source: b.source,
                      subtitle: b.lastChapter.isNotEmpty
                          ? b.lastChapter
                          : (b.author.isNotEmpty ? b.author : '等待翻开'),
                      onTap: () => _openBookmark(context, b),
                      onLongPress: () => recent
                          ? _confirmHistory(store, b)
                          : _confirmRemove(context, store, b),
                      onMore: _editing
                          ? () => recent
                                ? _confirmHistory(store, b)
                                : _confirmRemove(context, store, b)
                          : null,
                      remove: _editing,
                      actionTooltip: recent ? '删除阅读足迹' : null,
                    );
                  }, childCount: gridItems.length),
                ),
              ),
            ] else
              const SliverToBoxAdapter(child: SizedBox(height: 28)),
          ],
          'footer': [
            if (AppDesign.of(context).apple)
              const SliverToBoxAdapter(child: SizedBox(height: 110)),
          ],
        }),
      ),
    );
  }

  Future<void> _confirmHistory(
    BookshelfStore store, [
    Bookmark? bookmark,
  ]) async {
    if (store.historyBusy) return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(bookmark == null ? '清空阅读足迹？' : '删除这条阅读足迹？'),
        content: Text(
          '${bookmark == null ? '' : '${bookmark.title}\n\n'}收藏、离线图书和书内阅读位置会保留。再次阅读时会重新记录足迹。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(bookmark == null ? '清空' : '删除'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    try {
      if (bookmark == null) {
        await store.clearRecent();
      } else {
        await store.removeRecent(bookmark.source, bookmark.workId);
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(bookmark == null ? '阅读足迹已清空' : '阅读足迹已删除')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('删除未完成，请重试')));
      }
    }
  }

  void _confirmRemove(BuildContext context, BookshelfStore store, Bookmark b) {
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
                leading: Icon(
                  Icons.bookmark_remove_outlined,
                  color: Theme.of(context).colorScheme.error,
                ),
                title: const Text('移出书架'),
                subtitle: Text(
                  b.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () async {
                  Navigator.of(sheetContext).pop();
                  final removed = await store.remove(b.source, b.workId);
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(removed ? '已移出书架' : '移出失败，请重试')),
                    );
                  }
                },
              ),
              ListTile(
                leading: const Icon(Icons.close_rounded),
                title: const Text('取消'),
                onTap: () => Navigator.of(sheetContext).pop(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> _openShelfRoute(BuildContext context, String location) async {
  await context.push(location);
  if (context.mounted) {
    await context.read<BookshelfStore>().refresh();
  }
}

Future<void> _openBookmark(BuildContext context, Bookmark bookmark) =>
    _openShelfRoute(
      context,
      '/work/${bookmark.source}/${Uri.encodeComponent(bookmark.workId)}',
    );

class _ContinueCard extends StatelessWidget {
  const _ContinueCard({required this.bookmark, required this.onRemove});
  final VoidCallback onRemove;
  final Bookmark bookmark;

  Future<void> _continueReading(BuildContext context) async {
    ReadingProgress? progress;
    try {
      progress = await ReadingProgressCache.read(
        bookmark.source,
        bookmark.workId,
      );
    } catch (_) {
      // Opening the work remains available when the local cache cannot be read.
    }
    if (!context.mounted) {
      return;
    }
    if (progress != null &&
        progress.source == bookmark.source &&
        progress.workId == bookmark.workId &&
        progress.chapterId.trim().isNotEmpty) {
      await _openShelfRoute(
        context,
        '/read/${bookmark.source}/${Uri.encodeComponent(bookmark.workId)}/${Uri.encodeComponent(progress.chapterId)}',
      );
      return;
    }
    await _openBookmark(context, bookmark);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final referer =
        CrawlerEngine.instance
            .sourceDef(bookmark.source)
            ?.config['cdn_referer']
            ?.toString() ??
        '';
    return StudioPanel(
      padding: const EdgeInsets.all(16),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact =
              constraints.maxWidth < 260 ||
              MediaQuery.textScalerOf(context).scale(14) > 21;
          final cover = SizedBox(
            width: compact ? 76 : 94,
            child: AspectRatio(
              aspectRatio: 3 / 4,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: bookmark.cover.trim().isEmpty
                    ? TitleCoverPlaceholder(title: bookmark.title)
                    : ProtectedImage(
                        ticketOrUrl: bookmark.cover,
                        referer: referer,
                        placeholder: TitleCoverPlaceholder(
                          title: bookmark.title,
                        ),
                        fit: BoxFit.cover,
                      ),
              ),
            ),
          );
          final details = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '上次翻开的故事',
                      style: TextStyle(
                        fontSize: 11,
                        color: cs.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '删除阅读足迹',
                    onPressed: onRemove,
                    icon: const Icon(Icons.close_rounded, size: 18),
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ),
              const SizedBox(height: 9),
              Text(
                bookmark.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 19,
                  height: 1.35,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -.4,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                bookmark.lastChapter.isNotEmpty
                    ? bookmark.lastChapter
                    : '故事正在等你',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.4,
                  color: cs.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: () => _continueReading(context),
                icon: const Icon(Icons.play_arrow_rounded, size: 18),
                label: const Text('接着读'),
              ),
            ],
          );
          if (compact) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [cover, const SizedBox(height: 16), details],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              cover,
              const SizedBox(width: 18),
              Expanded(child: details),
            ],
          );
        },
      ),
    );
  }
}
