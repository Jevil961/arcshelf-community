import '../models/interface_theme.dart';
import '../widgets/interface_composer.dart';

import 'dart:async';

import 'package:flutter/material.dart';

import '../models/feature_plugin.dart';

import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../core/crawler/crawler_engine.dart';
import '../core/reader_route_data.dart';
import '../core/page_visibility.dart';
import '../models/models.dart';
import '../services/reading_progress_cache.dart';
import '../stores/bookshelf_store.dart';
import '../stores/content_store.dart';
import '../stores/download_store.dart';
import '../stores/reader_store.dart';
import '../widgets/common.dart';
import '../widgets/cover_stage.dart';
import '../widgets/cover_atmosphere.dart';
import '../widgets/studio_ui.dart';
import 'storage_location_page.dart';
import '../core/operation_error.dart';
import '../models/app_design.dart';
import '../widgets/design_ui.dart';
import '../widgets/modern_surfaces.dart';

class WorkDetailScreen extends StatefulWidget {
  const WorkDetailScreen({
    super.key,
    required this.source,
    required this.workId,
    this.sourceInfo,
    this.searchGroup,
    this.searchRevision,
  });

  final String source;
  final String workId;
  final SourceInfo? sourceInfo;
  final SearchResultGroup? searchGroup;
  final int? searchRevision;

  @override
  State<WorkDetailScreen> createState() => _WorkDetailScreenState();
}

class _WorkDetailScreenState extends State<WorkDetailScreen> with RouteAware {
  ModalRoute<dynamic>? _observedRoute;
  Work? _work;
  SourceInfo? _sourceInfo;
  bool _loading = true;
  String? _error;
  bool _showAllChapters = false;
  String? _progressChapterId;
  bool _chapterSortDesc = false;
  bool _openingReader = false;
  bool _descriptionExpanded = false;
  int _loadGeneration = 0;
  SearchResultGroup? _knownGroup;

  /// 当前阅读章节的 GlobalKey，用于自动滚动定位
  final _progressChapterKey = GlobalKey();
  bool _hasScrolledToProgress = false;

  @override
  void initState() {
    super.initState();
    _sourceInfo = widget.sourceInfo ?? _lookupSource();
    _knownGroup = widget.searchGroup;
    _load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route != null && !identical(route, _observedRoute)) {
      appPageObserver.unsubscribe(this);
      _observedRoute = route;
      appPageObserver.subscribe(this, route);
    }
  }

  @override
  void didPopNext() {
    _openingReader = false;
    unawaited(_refreshLocalProgress());
  }

  Future<void> _refreshLocalProgress() async {
    final work = _work;
    if (work == null) return;
    final generation = _loadGeneration;
    await context.read<ReaderStore>().flushProgress();
    final latest = await ReadingProgressCache.read(work.source, work.workId);
    if (mounted &&
        generation == _loadGeneration &&
        latest != null &&
        work.chapters.any((c) => c.id == latest.chapterId)) {
      setState(() => _progressChapterId = latest.chapterId);
    }
  }

  @override
  void dispose() {
    appPageObserver.unsubscribe(this);
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant WorkDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source != widget.source ||
        oldWidget.workId != widget.workId) {
      _sourceInfo = widget.sourceInfo ?? _lookupSource();
      _knownGroup = widget.searchGroup;
      _work = null;
      _progressChapterId = null;
      _showAllChapters = false;
      _hasScrolledToProgress = false;
      _descriptionExpanded = false;
      _load();
    }
  }

  SourceInfo? _lookupSource() {
    final registered = CrawlerEngine.instance.sourceInfo(widget.source);
    if (registered != null) return registered;
    try {
      final store = context.read<ContentStore>();
      for (final s in store.sources) {
        if (s.id == widget.source || s.internalId == widget.source) return s;
      }
    } catch (_) {}
    return null;
  }

  Future<void> _load() async {
    _sourceInfo = _lookupSource() ?? _sourceInfo;
    final generation = ++_loadGeneration;
    final source = widget.source;
    final workId = widget.workId;
    bool isCurrent() => mounted && generation == _loadGeneration;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final work = await context.read<ContentStore>().fetchWork(source, workId);
      if (!isCurrent()) return;
      final progress = await ReadingProgressCache.read(source, workId);
      if (!isCurrent()) return;
      _work = work;
      // Chapter IDs and page numbers belong to the selected provider. Do not
      // copy another route's position or guess from a shared chapter number.
      _progressChapterId = work.chapters.any((c) => c.id == progress?.chapterId)
          ? progress?.chapterId
          : null;
      // 有阅读进度时自动展开全部章节，确保目标章节在列表中
      if (_progressChapterId != null && _work!.chapters.length > 100) {
        _showAllChapters = true;
      }
      _loading = false;
      if (mounted) setState(() {});
    } catch (e) {
      if (!isCurrent()) return;
      _error = e.toString();
      _loading = false;
      if (mounted) setState(() {});
    }
  }

  List<ChapterRef> get _sortedChapters {
    final list = _work?.chapters ?? const <ChapterRef>[];
    if (_chapterSortDesc) return list.reversed.toList(growable: false);
    return list;
  }

  @override
  Widget build(BuildContext context) {
    // Slower search responses may arrive after the first card was opened.
    context.watch<ContentStore>();
    return CoverAtmosphere(
      cover: _work?.cover ?? '',
      referer: _sourceInfo?.adapterConfig['cdn_referer']?.toString() ?? '',
      child: Scaffold(
        extendBody: AppDesign.of(context).apple,
        appBar: _error != null
            ? AppBar(
                title: const Text('作品详情'),
                actions: [
                  TextButton.icon(
                    onPressed: _showRouteSheet,
                    icon: const Icon(Icons.alt_route_rounded),
                    label: const Text('切换线路'),
                  ),
                ],
              )
            : null,
        body: _buildBody(),
        bottomNavigationBar: _work != null && !_loading && _error == null
            ? _buildReadingDock(_work!)
            : null,
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return CustomScrollView(
        slivers: [
          SliverAppBar(
            floating: true,
            title: const Text('作品详情'),
            actions: [
              TextButton.icon(
                onPressed: _showRouteSheet,
                icon: const Icon(Icons.alt_route_rounded),
                label: const Text('切换线路'),
              ),
            ],
          ),
          const SliverFillRemaining(
            child: Center(child: CircularProgressIndicator()),
          ),
        ],
      );
    }
    if (_error != null) {
      return SafeArea(
        child: ErrorRetry(
          message: _error!.contains('连接') || _error!.contains('超时')
              ? '网络异常：请检查网络后重试，或换其它线路'
              : '加载作品失败，请重试',
          onRetry: _load,
        ),
      );
    }
    final w = _work;
    if (w == null) {
      return const Center(child: Text('未找到作品'));
    }

    final bookshelf = context.watch<BookshelfStore>();
    final bookmarked = bookshelf.isBookmarked(w.source, w.workId);
    final allChapters = _sortedChapters;
    final chaptersToShow = _showAllChapters
        ? allChapters
        : allChapters.length > 100
        ? allChapters.sublist(0, 100)
        : allChapters;

    final cs = Theme.of(context).colorScheme;
    final currentChapter = w.chapters
        .where((chapter) => chapter.id == _progressChapterId)
        .firstOrNull;
    final chaptersSliver = SliverFixedExtentList(
      itemExtent: 60,
      delegate: SliverChildBuilderDelegate((ctx, i) {
        final c = chaptersToShow[i];
        final isProgress = c.id == _progressChapterId;
        if (isProgress && !_hasScrolledToProgress) {
          _hasScrolledToProgress = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            final keyCtx = _progressChapterKey.currentContext;
            if (keyCtx != null) {
              Scrollable.ensureVisible(
                keyCtx,
                alignment: 0.3,
                duration: const Duration(milliseconds: 300),
              );
            }
          });
        }
        final number = _chapterSortDesc ? allChapters.length - i : i + 1;
        return Padding(
          key: isProgress ? _progressChapterKey : null,
          padding: const EdgeInsets.fromLTRB(16, 3, 16, 3),
          child: Material(
            color: isProgress
                ? cs.primary.withValues(alpha: .10)
                : cs.surfaceContainerLow.withValues(alpha: .60),
            borderRadius: BorderRadius.circular(16),
            child: InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: () => _openReader(w, c.id),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(
                  children: [
                    SizedBox(
                      width: 38,
                      child: Text(
                        number.toString().padLeft(2, '0'),
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: isProgress
                              ? cs.primary
                              : cs.onSurfaceVariant.withValues(alpha: .55),
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        c.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: isProgress
                              ? FontWeight.w700
                              : FontWeight.w500,
                          color: isProgress ? cs.primary : cs.onSurface,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Icon(
                      isProgress
                          ? Icons.play_circle_outline_rounded
                          : Icons.chevron_right_rounded,
                      size: isProgress ? 20 : 17,
                      color: isProgress
                          ? cs.primary
                          : cs.onSurfaceVariant.withValues(alpha: .4),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      }, childCount: chaptersToShow.length),
    );
    final custom = InterfaceTheme.of(context).detail;
    if (custom != null) {
      final composer = InterfaceComposer(
        context,
        invocation: FeatureInvocation(
          context: {'source': w.source, 'work_id': w.workId, 'title': w.title},
        ),
        slots: {
          'poster': Center(
            child: SizedBox(
              width: 160,
              height: 220,
              child: ProtectedImage(
                ticketOrUrl: w.cover,
                referer:
                    _sourceInfo?.adapterConfig['cdn_referer']?.toString() ?? '',
                borderRadius: BorderRadius.circular(
                  InterfaceTheme.of(context).radius,
                ),
              ),
            ),
          ),
          'title': Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(w.title, style: Theme.of(context).textTheme.headlineMedium),
              const SizedBox(height: 10),
              Text(
                '${w.author} · ${w.chapterCount} 章',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              if (currentChapter != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text('上次读到 ${currentChapter.title}'),
                ),
            ],
          ),
          'routes': _buildRouteSelector(),
          'description': Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (w.tags.isNotEmpty)
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final tag in w.tags.take(6)) Chip(label: Text(tag)),
                  ],
                ),
              const SizedBox(height: 12),
              Text(
                w.description,
                maxLines: _descriptionExpanded ? null : 5,
                overflow: _descriptionExpanded
                    ? TextOverflow.visible
                    : TextOverflow.ellipsis,
              ),
              TextButton(
                onPressed: () => setState(
                  () => _descriptionExpanded = !_descriptionExpanded,
                ),
                child: Text(_descriptionExpanded ? '收起简介' : '展开简介'),
              ),
              if (w.catalogueNotice.isNotEmpty)
                Text(w.catalogueNotice, style: TextStyle(color: cs.error)),
            ],
          ),
        },
        feeds: {
          'chapters': SliverMainAxisGroup(
            slivers: [
              SliverToBoxAdapter(
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '章节目录 · ${w.chapterCount} 章',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    TextButton(
                      onPressed: () =>
                          setState(() => _chapterSortDesc = !_chapterSortDesc),
                      child: Text(_chapterSortDesc ? '倒序' : '正序'),
                    ),
                  ],
                ),
              ),
              chaptersSliver,
              if (w.chapters.length > 100)
                SliverToBoxAdapter(
                  child: TextButton(
                    onPressed: () =>
                        setState(() => _showAllChapters = !_showAllChapters),
                    child: Text(
                      _showAllChapters ? '收起目录' : '查看全部 ${w.chapterCount} 章',
                    ),
                  ),
                ),
            ],
          ),
        },
      );
      return CustomScrollView(
        slivers: [
          SliverAppBar(
            pinned: true,
            title: const Text('作品详情'),
            actions: [
              IconButton(
                tooltip: bookmarked ? '取消收藏' : '收藏作品',
                onPressed: () => bookshelf.toggle(w),
                icon: Icon(bookmarked ? Icons.bookmark : Icons.bookmark_border),
              ),
            ],
          ),
          ...composer.slivers(custom),
          const SliverToBoxAdapter(child: SizedBox(height: 28)),
        ],
      );
    }
    if (!AppDesign.of(context).original)
      return _designDetail(w, bookmarked, bookshelf, chaptersSliver);
    return CustomScrollView(
      slivers: [
        SliverAppBar(
          expandedHeight: InterfaceTheme.of(context).discoveryHero == 'compact'
              ? 260
              : (MediaQuery.sizeOf(context).height * .60).clamp(380.0, 600.0),
          pinned: true,
          leading: Padding(
            padding: const EdgeInsets.all(7),
            child: IconButton.filledTonal(
              style: IconButton.styleFrom(
                backgroundColor: Colors.black.withValues(alpha: .25),
                foregroundColor: Colors.white,
              ),
              icon: const Icon(Icons.arrow_back_rounded, size: 21),
              onPressed: () => context.pop(),
            ),
          ),
          flexibleSpace: FlexibleSpaceBar(
            background: CoverStage(
              cover: w.cover,
              title: w.title,
              referer:
                  _sourceInfo?.adapterConfig['cdn_referer']?.toString() ?? '',
              subtitle: [
                w.author,
                w.status,
              ].where((s) => s.isNotEmpty).join(' · '),
              action: GlassSurface(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  child: Text(
                    w.contentType == ContentType.novel
                        ? '小说 · NOVEL'
                        : '漫画 · COMIC',
                    style: TextStyle(
                      fontSize: 10,
                      letterSpacing: 1.8,
                      color: cs.onSurface,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ),
          ),
          actions: [
            IconButton.filledTonal(
              key: const ValueKey('detail-toolbar-route-switch'),
              tooltip: '切换线路',
              style: IconButton.styleFrom(
                backgroundColor: Colors.black.withValues(alpha: .25),
                foregroundColor: Colors.white,
              ),
              onPressed: _showRouteSheet,
              icon: const Icon(Icons.alt_route_rounded),
            ),
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: IconButton.filledTonal(
                tooltip: bookmarked ? '已加入书架' : '加入书架',
                style: IconButton.styleFrom(
                  backgroundColor: Colors.black.withValues(alpha: .25),
                  foregroundColor: bookmarked
                      ? const Color(0xFFB6DFFF)
                      : Colors.white,
                ),
                icon: Icon(
                  bookmarked
                      ? Icons.bookmark_rounded
                      : Icons.bookmark_border_rounded,
                ),
                onPressed: () async {
                  await bookshelf.toggle(w);
                },
              ),
            ),
          ],
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 0, 22, 26),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: _DetailFact(
                        icon: Icons.auto_stories_outlined,
                        value: '${w.chapterCount}',
                        label: '章节',
                      ),
                    ),
                    Container(
                      width: 1,
                      height: 30,
                      color: cs.outlineVariant.withValues(alpha: .4),
                    ),
                    Expanded(
                      child: _DetailFact(
                        icon: Icons.route_outlined,
                        value: _sourceInfo?.name ?? '当前线路',
                        label: '阅读线路',
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                _buildRouteSelector(),
                if (currentChapter != null) ...[
                  const SizedBox(height: 22),
                  StudioPanel(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 14,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.history_rounded,
                          color: cs.primary,
                          size: 21,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '接着上次的故事',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                currentChapter.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Icon(
                          Icons.bookmark_added_outlined,
                          color: cs.primary,
                          size: 18,
                        ),
                      ],
                    ),
                  ),
                ],
                if (w.tags.isNotEmpty) ...[
                  const SizedBox(height: 24),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final tag in w.tags.take(6))
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 13,
                            vertical: 7,
                          ),
                          decoration: BoxDecoration(
                            color: cs.surfaceContainerHigh.withValues(
                              alpha: .65,
                            ),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            tag,
                            style: TextStyle(
                              fontSize: 11,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
                if (w.description.isNotEmpty) ...[
                  const SizedBox(height: 25),
                  const StudioSectionTitle(title: '故事简介'),
                  const SizedBox(height: 12),
                  Text(
                    w.description,
                    maxLines: _descriptionExpanded ? null : 5,
                    overflow: _descriptionExpanded
                        ? TextOverflow.visible
                        : TextOverflow.ellipsis,
                    style: TextStyle(
                      height: 1.85,
                      fontSize: 13,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      onPressed: () => setState(
                        () => _descriptionExpanded = !_descriptionExpanded,
                      ),
                      label: Text(
                        _descriptionExpanded ? '收起简介' : '展开简介',
                        style: const TextStyle(fontSize: 11),
                      ),
                      icon: Icon(
                        _descriptionExpanded
                            ? Icons.expand_less_rounded
                            : Icons.expand_more_rounded,
                        size: 17,
                      ),
                    ),
                  ),
                ],
                if (w.catalogueNotice.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  StudioPanel(
                    padding: const EdgeInsets.all(16),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.info_outline_rounded,
                          size: 18,
                          color: cs.error,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            w.catalogueNotice,
                            style: TextStyle(
                              fontSize: 12,
                              height: 1.7,
                              color: cs.error,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 0, 14, 14),
            child: StudioSectionTitle(
              title: '章节目录',
              subtitle: '共 ${w.chapterCount} 章 · 按章节开启阅读',
              trailing: TextButton.icon(
                onPressed: () =>
                    setState(() => _chapterSortDesc = !_chapterSortDesc),
                icon: Icon(
                  _chapterSortDesc ? Icons.south_rounded : Icons.north_rounded,
                  size: 16,
                ),
                label: Text(
                  _chapterSortDesc ? '倒序' : '正序',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ),
          ),
        ),
        chaptersSliver,
        if (w.chapters.length > 100)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(22, 14, 22, 0),
              child: OutlinedButton.icon(
                onPressed: () =>
                    setState(() => _showAllChapters = !_showAllChapters),
                label: Text(
                  _showAllChapters ? '收起目录' : '查看全部 ${w.chapters.length} 章',
                ),
                icon: Icon(
                  _showAllChapters
                      ? Icons.expand_less_rounded
                      : Icons.expand_more_rounded,
                ),
              ),
            ),
          ),
        const SliverPadding(padding: EdgeInsets.only(bottom: 28)),
      ],
    );
  }

  SearchResultGroup? _availableGroup(ContentStore content) {
    if (widget.searchRevision == content.searchRevision) {
      final live = content.searchGroupFor(widget.source, widget.workId);
      if (live != null) {
        _knownGroup = live;
        return live;
      }
    }
    final snapshot = _knownGroup;
    return snapshot?.contains(widget.source, widget.workId) == true
        ? snapshot
        : null;
  }

  Widget _buildRouteSelector() {
    final content = context.read<ContentStore>();
    final group = _availableGroup(content);
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.primaryContainer.withValues(alpha: .28),
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        key: const ValueKey('detail-route-switch'),
        borderRadius: BorderRadius.circular(18),
        onTap: _showRouteSheet,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              Icon(Icons.alt_route_rounded, color: cs.primary, size: 23),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _sourceInfo?.name ?? widget.source,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      group == null
                          ? '查找同名作品的其他线路'
                          : '${group.sourceCount} 条线路 · 章节与进度各自保留',
                      style: TextStyle(
                        fontSize: 11,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text('切换', style: TextStyle(color: cs.primary, fontSize: 12)),
              Icon(Icons.chevron_right_rounded, color: cs.primary, size: 18),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showRouteSheet() async {
    final selected = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (sheetContext) => Consumer<ContentStore>(
        builder: (context, content, _) {
          final group = _availableGroup(content);
          final rows =
              group?.routes ??
              [
                {
                  'source': widget.source,
                  'work_id': widget.workId,
                  'title': _work?.title ?? '',
                },
              ];
          final pending =
              widget.searchRevision == content.searchRevision &&
              content.searching;
          return ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheetContext).height * .78,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(22, 20, 10, 8),
                  child: StudioSectionTitle(
                    title: '选择阅读线路',
                    subtitle: pending
                        ? '搜索仍在进行，新线路会自动加入'
                        : '各线路的目录、收藏与阅读进度独立保留',
                    trailing: IconButton(
                      tooltip: '关闭',
                      onPressed: () => Navigator.pop(sheetContext),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ),
                ),
                if (pending) const LinearProgressIndicator(minHeight: 2),
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    itemCount: rows.length,
                    itemBuilder: (context, index) {
                      final row = rows[index];
                      final source = row['source'].toString();
                      final info = CrawlerEngine.instance.sourceInfo(source);
                      final current =
                          source == widget.source &&
                          row['work_id'] == widget.workId;
                      final enabled = info?.ready == true;
                      return ListTile(
                        key: ValueKey('detail-route-${searchRouteKey(row)}'),
                        enabled: enabled,
                        leading: Icon(
                          current
                              ? Icons.check_circle_rounded
                              : Icons.route_outlined,
                        ),
                        title: Text(info?.name ?? source),
                        subtitle: Text(
                          !enabled
                              ? '该线路当前不可用'
                              : current
                              ? '当前线路'
                              : row['title']?.toString() ?? '',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: current
                            ? const Text('使用中')
                            : const Icon(Icons.chevron_right_rounded),
                        onTap: enabled
                            ? () => Navigator.pop(sheetContext, row)
                            : null,
                      );
                    },
                  ),
                ),
                if (!pending)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(22, 4, 22, 16),
                    child: TextButton.icon(
                      onPressed: () => Navigator.pop(
                        sheetContext,
                        <String, dynamic>{'find_more': true},
                      ),
                      icon: const Icon(Icons.manage_search_rounded),
                      label: const Text('搜索更多线路'),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
    if (!mounted || selected == null) return;
    final content = context.read<ContentStore>();
    final group = _availableGroup(content);
    if (selected['find_more'] == true) {
      final title = _work?.title ?? group?.title ?? '';
      if (title.isNotEmpty) {
        final type = _work?.contentType ?? group?.contentType;
        if (type != null) content.setContentType(type);
        context.push(
          Uri(path: '/search', queryParameters: {'q': title}).toString(),
        );
      }
      return;
    }
    final source = selected['source'].toString();
    final workId = selected['work_id'].toString();
    if (source == widget.source && workId == widget.workId) return;
    if (group == null || !group.contains(source, workId)) return;
    final info = CrawlerEngine.instance.sourceInfo(source);
    if (info?.ready != true) return;
    context.pushReplacement(
      '/work/$source/${Uri.encodeComponent(workId)}',
      extra: groupedWorkRouteExtra(
        sourceInfo: info,
        group: group,
        searchRevision: widget.searchRevision ?? -1,
      ),
    );
  }

  Widget _designDetail(
    Work w,
    bool bookmarked,
    BookshelfStore bookshelf,
    Widget chapters,
  ) {
    final apple = AppDesign.of(context).apple;
    final cs = Theme.of(context).colorScheme;
    final poster = SizedBox(
      width: apple ? 144 : 96,
      height: apple ? 204 : 136,
      child: ProtectedImage(
        ticketOrUrl: w.cover,
        referer: _sourceInfo?.adapterConfig['cdn_referer']?.toString() ?? '',
        borderRadius: BorderRadius.circular(apple ? 12 : 24),
        placeholder: TitleCoverPlaceholder(title: w.title),
      ),
    );
    final summary = apple
        ? Column(
            children: [
              Center(child: poster),
              const SizedBox(height: 20),
              Text(
                w.title,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 25,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -.6,
                  color: cs.onSurface,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                [
                  w.author,
                  w.status,
                  '${w.chapterCount} 章',
                ].where((v) => v.isNotEmpty).join(' · '),
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
              ),
            ],
          )
        : Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              poster,
              const SizedBox(width: 20),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      w.title,
                      style: Theme.of(context).textTheme.headlineSmall
                          ?.copyWith(
                            fontWeight: apple
                                ? FontWeight.w700
                                : FontWeight.w500,
                          ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      w.author.isEmpty ? '作者未提供' : w.author,
                      style: TextStyle(color: cs.onSurfaceVariant),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '${w.status} · ${w.chapterCount} 章',
                      style: TextStyle(
                        fontSize: 13,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
    return CustomScrollView(
      slivers: [
        SliverAppBar(
          pinned: true,
          title: const Text('作品详情'),
          actions: [
            DesignIconButton(
              icon: bookmarked ? Icons.bookmark : Icons.bookmark_outline,
              label: bookmarked ? '取消收藏' : '收藏作品',
              onPressed: () => bookshelf.toggle(w),
            ),
            DesignIconButton(
              icon: Icons.alt_route,
              label: '切换线路',
              onPressed: _showRouteSheet,
            ),
          ],
        ),
        SliverPadding(
          padding: const EdgeInsets.all(16),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (apple)
                  summary
                else
                  Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: cs.primaryContainer,
                      borderRadius: const BorderRadius.only(
                        topLeft: Radius.circular(36),
                        topRight: Radius.circular(36),
                        bottomLeft: Radius.circular(36),
                        bottomRight: Radius.circular(12),
                      ),
                    ),
                    child: summary,
                  ),
                const SizedBox(height: 20),
                _buildRouteSelector(),
                if (w.description.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  Text('简介', style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(height: 8),
                  Text(
                    w.description,
                    maxLines: _descriptionExpanded ? null : 4,
                    overflow: _descriptionExpanded
                        ? TextOverflow.visible
                        : TextOverflow.ellipsis,
                    style: TextStyle(color: cs.onSurfaceVariant, height: 1.65),
                  ),
                  TextButton(
                    onPressed: () => setState(
                      () => _descriptionExpanded = !_descriptionExpanded,
                    ),
                    child: Text(_descriptionExpanded ? '收起' : '展开'),
                  ),
                ],
                if (w.catalogueNotice.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      w.catalogueNotice,
                      style: TextStyle(color: cs.error),
                    ),
                  ),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '章节目录',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    TextButton.icon(
                      onPressed: () =>
                          setState(() => _chapterSortDesc = !_chapterSortDesc),
                      icon: const Icon(Icons.sort),
                      label: Text(_chapterSortDesc ? '倒序' : '正序'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        chapters,
        if (w.chapters.length > 100)
          SliverToBoxAdapter(
            child: TextButton(
              onPressed: () =>
                  setState(() => _showAllChapters = !_showAllChapters),
              child: Text(
                _showAllChapters ? '收起目录' : '查看全部 ${w.chapterCount} 章',
              ),
            ),
          ),
        SliverToBoxAdapter(child: SizedBox(height: apple ? 120 : 24)),
      ],
    );
  }

  Widget _buildReadingDock(Work work) {
    final cs = Theme.of(context).colorScheme;
    if (!AppDesign.of(context).original) {
      final controls = Row(
        children: [
          DesignIconButton(
            icon: Icons.download_outlined,
            label: '下载章节',
            tonal: true,
            onPressed: work.chapters.isEmpty
                ? null
                : () => _showDownloadSheet(work),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: DesignPrimaryButton(
              label: _progressChapterId != null ? '继续阅读' : '开始阅读',
              icon: Icons.play_arrow_rounded,
              onPressed: () => _startReading(work),
            ),
          ),
        ],
      );
      return SafeArea(
        top: false,
        minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: AppDesign.of(context).apple
            ? NavigationGlass(
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: controls,
                ),
              )
            : Material(
                color: cs.secondaryContainer,
                borderRadius: BorderRadius.circular(32),
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: controls,
                ),
              ),
      );
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Theme.of(context).scaffoldBackgroundColor,
        border: Border(
          top: BorderSide(color: cs.outlineVariant.withValues(alpha: .25)),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
          child: Row(
            children: [
              IconButton.filledTonal(
                tooltip: '下载章节',
                style: IconButton.styleFrom(
                  minimumSize: const Size(52, 52),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(18),
                  ),
                ),
                onPressed: work.chapters.isEmpty
                    ? null
                    : () => _showDownloadSheet(work),
                icon: const Icon(Icons.download_for_offline_outlined, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 52),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(18),
                    ),
                  ),
                  onPressed: () => _startReading(work),
                  icon: const Icon(Icons.play_arrow_rounded, size: 23),
                  label: Text(
                    _progressChapterId != null ? '继续阅读' : '开始阅读',
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _startReading(Work w) async {
    if (_openingReader) return;
    await context.read<ReaderStore>().flushProgress();
    final latest = await ReadingProgressCache.read(w.source, w.workId);
    if (!mounted) return;
    final chapters = w.chapters;
    final candidate = latest?.chapterId ?? _progressChapterId;
    final chapterId = chapters.any((c) => c.id == candidate)
        ? candidate
        : (chapters.isNotEmpty ? chapters.first.id : null);
    if (chapterId == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('该作品暂无章节')));
      return;
    }
    await _openReader(w, chapterId);
  }

  Future<void> _openReader(Work w, String chapterId) async {
    if (_openingReader) return;
    _openingReader = true;
    try {
      await context.push(
        '/read/${w.source}/${Uri.encodeComponent(w.workId)}/${Uri.encodeComponent(chapterId)}',
        extra: ReaderRouteData(work: w, sourceInfo: _sourceInfo),
      );
      if (mounted) await _refreshLocalProgress();
    } finally {
      _openingReader = false;
    }
  }

  void _showDownloadSheet(Work w) async {
    if (!await ensureDownloadLocation(context) || !mounted) return;
    if (_sourceInfo == null || !_sourceInfo!.ready) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('暂时无法下载，请稍后重试')));
      return;
    }
    showModalBottomSheet(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (sheetContext) => _DownloadSheet(
        work: w,
        source: _sourceInfo!,
        chapters: _sortedChapters,
      ),
    );
  }
}

enum _DownloadMode { all, select, range }

class _DownloadSheet extends StatefulWidget {
  const _DownloadSheet({
    required this.work,
    required this.source,
    required this.chapters,
  });
  final Work work;
  final SourceInfo source;
  final List<ChapterRef> chapters;

  @override
  State<_DownloadSheet> createState() => _DownloadSheetState();
}

class _DownloadSheetState extends State<_DownloadSheet> {
  _DownloadMode _mode = _DownloadMode.all;
  final _selected = <String>{};
  int _rangeStart = 0;
  int _rangeEnd = 0;

  @override
  void initState() {
    super.initState();
    final len = widget.chapters.length;
    _rangeStart = 0;
    _rangeEnd = len > 0 ? len - 1 : 0;
  }

  @override
  Widget build(BuildContext context) {
    final chapters = widget.chapters;

    return SingleChildScrollView(
      child: Container(
        padding: EdgeInsets.fromLTRB(
          22,
          16,
          22,
          22 + MediaQuery.of(context).viewInsets.bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            StudioSectionTitle(
              title: '带走这段故事',
              subtitle: '选择章节，随时离线阅读',
              trailing: IconButton.filledTonal(
                icon: const Icon(Icons.close_rounded, size: 19),
                onPressed: () => Navigator.pop(context),
              ),
            ),
            const SizedBox(height: 22),
            Row(
              children: [
                Expanded(
                  child: SegmentedButton<_DownloadMode>(
                    segments: const [
                      ButtonSegment(
                        value: _DownloadMode.all,
                        label: Text('全部'),
                      ),
                      ButtonSegment(
                        value: _DownloadMode.select,
                        label: Text('选择'),
                      ),
                      ButtonSegment(
                        value: _DownloadMode.range,
                        label: Text('范围'),
                      ),
                    ],
                    selected: {_mode},
                    onSelectionChanged: (s) => setState(() => _mode = s.first),
                  ),
                ),
              ],
            ),
            if (_mode == _DownloadMode.select) ...[
              const SizedBox(height: 8),
              SizedBox(
                height: 220,
                child: ListView.builder(
                  itemCount: chapters.length,
                  itemBuilder: (_, i) {
                    final c = chapters[i];
                    return CheckboxListTile(
                      dense: true,
                      value: _selected.contains(c.id),
                      title: Text(
                        c.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onChanged: (v) {
                        setState(() {
                          if (v == true) {
                            _selected.add(c.id);
                          } else {
                            _selected.remove(c.id);
                          }
                        });
                      },
                    );
                  },
                ),
              ),
            ],
            if (_mode == _DownloadMode.range) ...[
              const SizedBox(height: 12),
              _RangeSelector(
                chapters: chapters,
                start: _rangeStart,
                end: _rangeEnd,
                onChanged: (s, e) => setState(() {
                  _rangeStart = s;
                  _rangeEnd = e;
                }),
              ),
            ],
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _submit,
              icon: const Icon(Icons.download_for_offline_outlined, size: 18),
              label: Text(_downloadLabel),
            ),
            const SizedBox(height: 6),
            Builder(
              builder: (ctx) {
                const tip = '完整保存的章节可在离线书库阅读，不需要登录';
                return Text(
                  tip,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 11,
                    color: Theme.of(context).colorScheme.onSurface
                        .withValues(alpha: 0.5),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  String get _downloadLabel {
    switch (_mode) {
      case _DownloadMode.all:
        return widget.work.catalogueState == 'partial'
            ? '下载当前可见章节（部分目录）'
            : '开始下载全部章节';
      case _DownloadMode.select:
        return '下载已选 ${_selected.length} 章';
      case _DownloadMode.range:
        final count = _rangeEnd - _rangeStart + 1;
        return '下载第 ${_rangeStart + 1}-${_rangeEnd + 1} 章 ($count章)';
    }
  }

  Future<void> _submit() async {
    // 先捕获所有依赖，pop 后 sheet 的 context 立即失效
    final store = context.read<DownloadStore>();
    final chapters = widget.chapters;
    final work = widget.work;
    final source = widget.source;
    final router = GoRouter.of(context);
    final messenger = ScaffoldMessenger.of(context);
    List<ChapterRef> toDownload;
    switch (_mode) {
      case _DownloadMode.all:
        toDownload = chapters;
        break;
      case _DownloadMode.select:
        toDownload = chapters.where((c) => _selected.contains(c.id)).toList();
        break;
      case _DownloadMode.range:
        final s = _rangeStart.clamp(0, chapters.length - 1);
        final e = _rangeEnd.clamp(s, chapters.length - 1);
        toDownload = chapters.sublist(s, e + 1);
        break;
    }
    if (toDownload.isEmpty) {
      messenger.showSnackBar(const SnackBar(content: Text('请至少选择一个章节')));
      return;
    }
    try {
      // 先启动下载任务（sheet 仍在 tree 中，context 有效）
      await store.startDownload(
        source: source,
        work: work,
        chapters: toDownload,
      );
      // 任务创建成功后关闭 sheet
      if (mounted) Navigator.pop(context);
      // 用 go() 替代 push()：/downloads 在 ShellRoute 内，
      // 从 ShellRoute 外 push 进 ShellRoute 内会触发 route key 冲突
      // go() 会重置导航栈，避免 keyReservation 断言失败
      WidgetsBinding.instance.addPostFrameCallback((_) {
        router.go('/downloads');
      });
      messenger.showSnackBar(
        const SnackBar(content: Text('下载任务已开始，可在下载页查看进度')),
      );
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(operationError(e))));
    }
  }
}

/// 范围选择器：起止章节双 Dropdown
class _RangeSelector extends StatelessWidget {
  const _RangeSelector({
    required this.chapters,
    required this.start,
    required this.end,
    required this.onChanged,
  });
  final List<ChapterRef> chapters;
  final int start;
  final int end;
  final void Function(int start, int end) onChanged;

  @override
  Widget build(BuildContext context) {
    if (chapters.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: Text('暂无章节', style: TextStyle(fontSize: 13)),
      );
    }
    return Row(
      children: [
        Expanded(
          child: DropdownButtonFormField<int>(
            isExpanded: true,
            initialValue: start,
            decoration: const InputDecoration(
              labelText: '起始章节',
              border: OutlineInputBorder(),
              isDense: true,
              contentPadding: EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 10,
              ),
            ),
            items: [
              for (int i = 0; i < chapters.length; i++)
                DropdownMenuItem(
                  value: i,
                  child: Text(
                    '${i + 1}. ${chapters[i].title}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
            ],
            onChanged: (v) {
              if (v == null) return;
              final newEnd = v > end ? v : end;
              onChanged(v, newEnd);
            },
          ),
        ),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 8),
          child: Icon(Icons.arrow_forward, size: 18),
        ),
        Expanded(
          child: DropdownButtonFormField<int>(
            isExpanded: true,
            initialValue: end,
            decoration: const InputDecoration(
              labelText: '结束章节',
              border: OutlineInputBorder(),
              isDense: true,
              contentPadding: EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 10,
              ),
            ),
            items: [
              for (int i = 0; i < chapters.length; i++)
                DropdownMenuItem(
                  value: i,
                  child: Text(
                    '${i + 1}. ${chapters[i].title}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
            ],
            onChanged: (v) {
              if (v == null) return;
              final newStart = v < start ? v : start;
              onChanged(newStart, v);
            },
          ),
        ),
      ],
    );
  }
}

class _DetailFact extends StatelessWidget {
  const _DetailFact({
    required this.icon,
    required this.value,
    required this.label,
  });
  final IconData icon;
  final String value;
  final String label;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: cs.primary),
            const SizedBox(width: 7),
            Flexible(
              child: Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(label, style: TextStyle(fontSize: 10, color: cs.onSurfaceVariant)),
      ],
    );
  }
}
