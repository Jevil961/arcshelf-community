import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';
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
import '../widgets/interface_composer.dart';
import '../models/interface_theme.dart';
import '../models/app_design.dart';
import '../widgets/design_ui.dart';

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
              leading: const Icon(Icons.cloud_outlined),
              title: const Text('WebDAV 书库'),
              subtitle: const Text('浏览网盘或恢复已备份图书'),
              onTap: () {
                final router = GoRouter.of(context);
                Navigator.of(sheetContext).pop();
                router.push('/webdav');
              },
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
    final custom = InterfaceTheme.of(context).home;
    if (widget.home && !widget.embedded && custom != null) {
      return _customHome(store, custom);
    }
    if (widget.home && !widget.embedded && !AppDesign.of(context).original)
      return _designHome(store);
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

  List<Work> _visibleWorks(LibraryStore store) {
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
    return works;
  }

  Widget _designHome(LibraryStore store) {
    final design = AppDesign.of(context), cs = Theme.of(context).colorScheme;
    final works = _visibleWorks(store);
    final recent = store.recent
        .where((e) => _filter == null || e.work.contentType == _filter)
        .firstOrNull;
    final scroll = CustomScrollView(
      physics: design.apple
          ? const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics())
          : const AlwaysScrollableScrollPhysics(),
      slivers: [
        DesignSliverHeader(
          title: '书库',
          compact: true,
          actions: [
            DesignIconButton(
              icon: Icons.extension_outlined,
              appleIcon: CupertinoIcons.square_grid_2x2,
              label: '插件与仓库',
              onPressed: () => context.push('/plugins'),
            ),
            if (design.apple)
              DesignIconButton(
                icon: Icons.add,
                appleIcon: CupertinoIcons.add_circled,
                label: '导入图书',
                onPressed: _chooseImport,
              )
            else
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: FilledButton.icon(
                  onPressed: _chooseImport,
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('导入'),
                ),
              ),
          ],
        ),
        if (design.apple)
          CupertinoSliverRefreshControl(onRefresh: store.refresh),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          sliver: SliverToBoxAdapter(
            child: DesignSearchField(
              controller: _search,
              hint: '搜索本地图书',
              onChanged: (value) => setState(() => _query = value.trim()),
            ),
          ),
        ),
        DesignPinnedHeader(
          child: Align(
            alignment: design.apple ? Alignment.center : Alignment.centerLeft,
            child: DesignSegments<String>(
              labels: const {'all': '全部', 'comic': '漫画', 'novel': '小说'},
              selected: _filter?.name ?? 'all',
              onChanged: (value) => setState(
                () => _filter = value == 'all'
                    ? null
                    : value == 'comic'
                    ? ContentType.comic
                    : ContentType.novel,
              ),
            ),
          ),
        ),
        SliverToBoxAdapter(child: _importProgress()),
        if (store.loading && store.works.isEmpty)
          const SliverFillRemaining(
            child: Center(child: CircularProgressIndicator()),
          )
        else if (store.error != null && store.works.isEmpty)
          SliverFillRemaining(
            child: ErrorRetry(message: store.error!, onRetry: store.refresh),
          )
        else if (works.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    design.apple
                        ? CupertinoIcons.book
                        : Icons.menu_book_outlined,
                    size: 58,
                    color: cs.onSurfaceVariant,
                  ),
                  const SizedBox(height: 18),
                  Text(
                    _query.isEmpty ? '还没有图书' : '没有找到这本书',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '导入 TXT、EPUB、CBZ 或书籍文件夹',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: cs.onSurfaceVariant),
                  ),
                  const SizedBox(height: 24),
                  DesignPrimaryButton(
                    label: '导入图书',
                    onPressed: _chooseImport,
                    icon: Icons.add,
                  ),
                ],
              ),
            ),
          )
        else ...[
          if (recent != null && _query.isEmpty)
            SliverToBoxAdapter(child: _recentReading(recent)),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 12, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '全部图书',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  Text(
                    '${works.length} 部',
                    style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
                  ),
                  PopupMenuButton<String>(
                    tooltip: '图书排序',
                    initialValue: _sort,
                    onSelected: (value) => setState(() => _sort = value),
                    icon: Icon(
                      design.apple
                          ? CupertinoIcons.arrow_up_arrow_down
                          : Icons.sort,
                    ),
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'recent', child: Text('最近阅读')),
                      PopupMenuItem(value: 'name', child: Text('按书名')),
                      PopupMenuItem(value: 'imported', child: Text('最近导入')),
                    ],
                  ),
                ],
              ),
            ),
          ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              design.apple ? 20 : 16,
              0,
              design.apple ? 20 : 16,
              design.apple ? 120 : 24,
            ),
            sliver: SliverLayoutBuilder(
              builder: (context, constraints) => AppearanceCollectionSliver(
                gridDelegate: collectionGridDelegate(
                  context,
                  constraints.crossAxisExtent,
                  contentWidth: true,
                ),
                delegate: SliverChildBuilderDelegate((context, index) {
                  final w = works[index];
                  return CollectionCoverCard(
                    title: w.title,
                    cover: w.cover,
                    source: w.source,
                    subtitle: w.author,
                    badge: '本地',
                    onTap: () => _openWork(context, w),
                    onLongPress: () => _showOptions(context, store, w),
                    onMore: () => _showOptions(context, store, w),
                  );
                }, childCount: works.length),
              ),
            ),
          ),
        ],
        if (design.google)
          const SliverToBoxAdapter(child: SizedBox(height: 80)),
      ],
    );
    return Scaffold(
      body: design.apple
          ? scroll
          : RefreshIndicator(onRefresh: store.refresh, child: scroll),
    );
  }

  Widget _customHome(LibraryStore store, InterfaceNode node) {
    final works = _visibleWorks(store);
    final recent = store.recent
        .where((e) => _filter == null || e.work.contentType == _filter)
        .firstOrNull;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          onRefresh: store.refresh,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final composer = InterfaceComposer(
                context,
                slots: {
                  'import': Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [_importButton(), _importProgress()],
                  ),
                  'search': _searchAndSort(),
                  'filters': Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: _filters(),
                  ),
                  'summary': Text('本地 ${store.works.length} 部 · 小说与漫画'),
                  'continue': recent == null
                      ? const SizedBox.shrink()
                      : _recentReading(recent),
                },
                feeds: {
                  'books': store.loading && works.isEmpty
                      ? const SliverToBoxAdapter(
                          child: LinearProgressIndicator(),
                        )
                      : works.isEmpty
                      ? SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 36),
                            child: Text(
                              store.error ??
                                  (_query.isEmpty
                                      ? '导入第一本书，开始阅读'
                                      : '没有找到匹配的图书'),
                              textAlign: TextAlign.center,
                            ),
                          ),
                        )
                      : AppearanceCollectionSliver(
                          gridDelegate: collectionGridDelegate(
                            context,
                            constraints.maxWidth,
                          ),
                          delegate: SliverChildBuilderDelegate((context, i) {
                            final w = works[i];
                            return CollectionCoverCard(
                              title: w.title,
                              cover: w.cover,
                              source: w.source,
                              subtitle: w.author,
                              badge: w.source == 'local' ? '本地' : '已离线',
                              onTap: () => _openWork(context, w),
                              onMore: () => _showOptions(context, store, w),
                              onLongPress: () =>
                                  _showOptions(context, store, w),
                            );
                          }, childCount: works.length),
                        ),
                },
              );
              return CustomScrollView(
                key: const PageStorageKey('theme-local-home'),
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  ...composer.slivers(node),
                  SliverToBoxAdapter(
                    child: SizedBox(
                      height: AppDesign.of(context).apple ? 120 : 32,
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildBody(LibraryStore store) {
    if (store.loading && store.works.isEmpty) {
      return const LoadingGrid();
    }
    if (store.error != null && store.works.isEmpty) {
      return collectionStateScroll(
        ErrorRetry(message: store.error!, onRetry: store.refresh),
      );
    }
    final works = _visibleWorks(store);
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
                  ? '还没有图书'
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
            sliver: AppearanceCollectionSliver(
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
    final design = AppDesign.of(context);
    if (!design.original)
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
        child: Material(
          color: design.apple ? cs.surfaceContainerLow : cs.primaryContainer,
          borderRadius: BorderRadius.circular(design.apple ? 24 : 32),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => _continueReading(entry),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(design.apple ? 8 : 18),
                    child: SizedBox(
                      width: 72,
                      height: 100,
                      child: ProtectedImage(
                        ticketOrUrl: entry.work.cover,
                        fit: BoxFit.cover,
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '继续阅读',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: design.apple
                                ? cs.primary
                                : cs.onPrimaryContainer,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          entry.work.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                            color: design.apple
                                ? cs.onSurface
                                : cs.onPrimaryContainer,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          entry.positionLabel,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: design.apple
                                ? cs.onSurfaceVariant
                                : cs.onPrimaryContainer,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(
                    design.apple
                        ? CupertinoIcons.play_circle_fill
                        : Icons.play_circle_fill,
                    size: 36,
                    color: design.apple ? cs.primary : cs.onPrimaryContainer,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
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
