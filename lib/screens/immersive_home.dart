import '../widgets/template_sections.dart';
import '../models/interface_theme.dart';
import '../core/source_read_error.dart';
import '../widgets/collection_ui.dart';
import '../widgets/source_picker.dart';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../stores/content_store.dart';
import '../widgets/common.dart';
import '../widgets/cover_stage.dart';
import '../widgets/cover_atmosphere.dart';
import '../widgets/studio_ui.dart';
import '../widgets/plugin_empty_state.dart';
import '../models/app_design.dart';
import '../widgets/design_ui.dart';

class ImmersiveHome extends StatefulWidget {
  const ImmersiveHome({super.key});
  @override
  State<ImmersiveHome> createState() => _ImmersiveHomeState();
}

class _ImmersiveHomeState extends State<ImmersiveHome> {
  int _featured = 0;
  String? _heroSource;
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _loadNext() {
    final store = context.read<ContentStore>();
    if (_scroll.hasClients &&
        _scroll.position.extentAfter < 700 &&
        store.loadMoreError == null) {
      store.loadMore();
    }
  }

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_loadNext);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final store = context.read<ContentStore>();
      if (store.sources.isEmpty) await store.loadSources();
      if (mounted && store.items.isEmpty && !store.loading) {
        await store.refresh();
      }
    });
  }

  void _open(Map<String, dynamic> item) {
    final store = context.read<ContentStore>();
    final source = item['source']?.toString() ?? store.selectedSource?.id ?? '';
    final id = item['work_id']?.toString() ?? '';
    if (source.isEmpty || id.isEmpty) return;
    context.push(
      '/work/$source/${Uri.encodeComponent(id)}',
      extra: store.sourceForItem(item),
    );
  }

  Future<void> _sources() async {
    final store = context.read<ContentStore>();
    final selected = await showSourcePicker(
      context: context,
      sources: store.sources,
      title: store.contentType == ContentType.novel ? '选择小说线路' : '选择漫画线路',
      selectedId: store.automaticSource ? 'auto' : store.selectedSourceId,
      automaticLabel: '自动选择最快线路',
      automaticDescription: '优先尝试最近响应较快的来源，先返回有效内容的线路先显示',
      enabled: (source) =>
          source.ready && source.capabilities.contains('discover'),
      description: (source) => !source.ready
          ? '当前不可用'
          : !source.capabilities.contains('discover')
          ? '仅提供搜索 · 可在多源搜索中使用'
          : store.sourceFailure(source.id) != null
          ? '最近加载失败 · 可点击重试'
          : store.sourceLatency(source.id) != null
          ? '${store.sourceLatency(source.id)} ms · 最近有效响应'
          : '点击切换来源',
    );
    if (!mounted || selected == null) return;
    setState(() => _featured = 0);
    if (selected == 'auto') {
      await store.selectAutomaticSource();
    } else if (selected == store.selectedSourceId && !store.automaticSource) {
      await store.forceRefresh();
    } else {
      store.selectSource(selected);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<ContentStore>();
    if (store.sources.isEmpty) return const PluginEmptyState();
    if (!store.sources.any(
      (s) => s.ready && s.capabilities.contains('discover'),
    )) {
      return PluginEmptyState(
        searchOnly: store.sources.any(
          (s) => s.ready && s.capabilities.contains('search'),
        ),
      );
    }
    if (!AppDesign.of(context).original) return _designDiscovery(store);
    final items = store.items;
    final featured = items.take(5).toList();
    final size = MediaQuery.sizeOf(context);
    final layout = InterfaceTheme.of(context);
    final heroHeight = layout.discoveryHero == 'none'
        ? kToolbarHeight
        : layout.discoveryHero == 'compact'
        ? 220.0
        : (size.height * .52).clamp(320.0, 580.0);
    final source = store.selectedSource;
    if (_heroSource != source?.id) {
      _heroSource = source?.id;
      _featured = 0;
    }
    final referer = source?.adapterConfig['cdn_referer']?.toString() ?? '';
    final columns = Theme.of(context).extension<InterfaceTheme>() != null
        ? layout.columns.clamp(2, ((size.width - 40) / 100).floor().clamp(2, 6))
        : size.width >= 700
        ? 5
        : size.width >= 500
        ? 4
        : 3;
    final cardHeight =
        ((size.width - 40 - (columns - 1) * 12) / columns) / layout.coverRatio +
        66 * MediaQuery.textScalerOf(context).scale(1);
    return CoverAtmosphere(
      cover: featured.isEmpty
          ? ''
          : featured[_featured.clamp(0, featured.length - 1)]['cover']
                    ?.toString() ??
                '',
      referer: referer,
      child: Builder(
        builder: (context) => Scaffold(
          body: RefreshIndicator(
            onRefresh: store.forceRefresh,
            child: CustomScrollView(
              controller: _scroll,
              key: const PageStorageKey('immersive-home'),
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverAppBar(
                  pinned: true,
                  expandedHeight: heroHeight,
                  backgroundColor: Theme.of(context).scaffoldBackgroundColor,
                  surfaceTintColor: Colors.transparent,
                  title: const GlassSurface(
                    radius: 16,
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 9,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.auto_stories_rounded, size: 17),
                          SizedBox(width: 8),
                          Text(
                            'ArcShelf',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -.4,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  actions: [
                    Padding(
                      padding: const EdgeInsets.only(right: 14),
                      child: GlassSurface(
                        child: IconButton(
                          tooltip: '搜索作品',
                          onPressed: () => context.push('/search'),
                          icon: const Icon(Icons.search_rounded),
                        ),
                      ),
                    ),
                  ],
                  flexibleSpace: layout.discoveryHero == 'none'
                      ? null
                      : layout.discoveryHero == 'compact'
                      ? FlexibleSpaceBar(
                          background: Padding(
                            padding: const EdgeInsets.fromLTRB(24, 90, 24, 20),
                            child: Align(
                              alignment: Alignment.bottomLeft,
                              child: Text(
                                featured.isEmpty
                                    ? '发现下一本喜欢的书'
                                    : featured[_featured.clamp(
                                                0,
                                                featured.length - 1,
                                              )]['title']
                                              ?.toString() ??
                                          '发现好书',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context)
                                    .textTheme
                                    .headlineMedium,
                              ),
                            ),
                          ),
                        )
                      : FlexibleSpaceBar(
                          background: Stack(
                            children: [
                              Positioned.fill(
                                child: featured.isEmpty
                                    ? CoverStage(
                                        cover: '',
                                        title: '把故事，留在身边',
                                        subtitle: store.loading
                                            ? '正在寻找新的故事…'
                                            : '漫画与小说，都有自己的角落',
                                      )
                                    : PageView.builder(
                                        key: PageStorageKey<String>(
                                          'featured-${source?.id}-${store.contentType}',
                                        ),
                                        itemCount: featured.length,
                                        onPageChanged: (i) {
                                          setState(() => _featured = i);
                                          store.setFeaturedItem(featured[i]);
                                        },
                                        itemBuilder: (context, i) {
                                          final item = featured[i];
                                          return CoverStage(
                                            cover:
                                                item['cover']?.toString() ?? '',
                                            referer: referer,
                                            title:
                                                item['title']?.toString() ?? '',
                                            editorial: true,
                                            kicker:
                                                store.contentType ==
                                                    ContentType.comic
                                                ? '画里有故事'
                                                : '字里有天地',
                                            subtitle:
                                                [
                                                      item['author'],
                                                      item['status'],
                                                      source?.name,
                                                    ]
                                                    .where(
                                                      (v) =>
                                                          v != null &&
                                                          v
                                                              .toString()
                                                              .isNotEmpty,
                                                    )
                                                    .join(' · '),
                                            onTap: () => _open(item),
                                          );
                                        },
                                      ),
                              ),
                              if (featured.length > 1)
                                Positioned(
                                  left: 0,
                                  right: 0,
                                  bottom: 12,
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      for (var i = 0; i < featured.length; i++)
                                        AnimatedContainer(
                                          duration: const Duration(
                                            milliseconds: 200,
                                          ),
                                          width: i == _featured ? 18 : 5,
                                          height: 5,
                                          margin: const EdgeInsets.symmetric(
                                            horizontal: 3,
                                          ),
                                          decoration: BoxDecoration(
                                            borderRadius: BorderRadius.circular(
                                              4,
                                            ),
                                            color: Theme.of(context)
                                                .colorScheme
                                                .onSurface
                                                .withValues(
                                                  alpha: i == _featured
                                                      ? .7
                                                      : .18,
                                                ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ),
                ),
                SliverPersistentHeader(
                  pinned: true,
                  delegate: _BrowseHeader(
                    background: Theme.of(context).scaffoldBackgroundColor,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 8,
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: TextButton.icon(
                              onPressed: _sources,
                              icon: Icon(
                                store.automaticSource
                                    ? Icons.bolt_rounded
                                    : Icons.alt_route_rounded,
                                size: 18,
                              ),
                              label: Text(
                                store.automaticSource
                                    ? '自动 · ${source?.name ?? "寻找线路"}'
                                    : source?.name ?? '选择线路',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                          _type('漫画', ContentType.comic, store),
                          _type('小说', ContentType.novel, store),
                          IconButton(
                            tooltip: '分类与筛选',
                            onPressed: () => context.push('/explore'),
                            icon: const Icon(Icons.tune_rounded, size: 20),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (store.loading)
                  const SliverToBoxAdapter(
                    child: LinearProgressIndicator(minHeight: 2),
                  ),
                if (store.error != null)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        children: [
                          const Icon(Icons.cloud_off_rounded, size: 32),
                          const SizedBox(height: 12),
                          const Text(
                            '暂时无法载入此来源',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            pluginHostRejected(store.error!)
                                ? sourceReadErrorMessage(store.error!)
                                : '可以重试、切换来源，或前往下载页阅读已保存的内容。',
                            textAlign: TextAlign.center,
                          ),
                          TextButton(
                            onPressed: store.forceRefresh,
                            child: const Text('重新加载'),
                          ),
                          if (pluginHostRejected(store.error!))
                            FilledButton.icon(
                              onPressed: () =>
                                  context.push('/plugins/apk?tab=installed'),
                              icon: const Icon(Icons.system_update_alt_rounded),
                              label: const Text('更新或管理插件'),
                            ),
                          ExpansionTile(
                            key: PageStorageKey<String>(
                              'immersive-home-source-error-${source?.id ?? 'none'}',
                            ),
                            title: const Text('查看原因'),
                            children: [
                              Padding(
                                padding: const EdgeInsets.all(12),
                                child: SelectableText(
                                  key: const PageStorageKey<String>(
                                    'immersive-home-error-message',
                                  ),
                                  pluginHostRejected(store.error!)
                                      ? sourceReadErrorMessage(store.error!)
                                      : store.error!,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                if (!store.loading && store.error == null && items.isEmpty)
                  const SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.all(32),
                      child: Center(child: Text('这个来源还没有内容，试试搜索或切换来源。')),
                    ),
                  ),
                if (items.isNotEmpty) ...[
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(22, 16, 22, 18),
                      child: Row(
                        children: [
                          Expanded(
                            child: StudioSectionTitle(
                              title: store.contentType == ContentType.comic
                                  ? '发现好漫画'
                                  : '发现好故事',
                              subtitle: '向下滑动，让下一个故事找到你',
                              trailing: Icon(
                                Icons.south_rounded,
                                size: 18,
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    sliver: AppearanceCollectionSliver(
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: columns,
                        crossAxisSpacing: 12,
                        mainAxisSpacing: 18,
                        mainAxisExtent: cardHeight,
                      ),
                      delegate: SliverChildBuilderDelegate(
                        (context, i) => WorkCard(
                          item: items[i],
                          source: store.sourceForItem(items[i]),
                          themedLayout: true,
                        ),
                        childCount: items.length,
                      ),
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Center(
                        child: store.loadingMore
                            ? const SizedBox(
                                width: 22,
                                height: 22,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : store.loadMoreError != null
                            ? TextButton.icon(
                                onPressed: store.loadMore,
                                icon: const Icon(Icons.refresh),
                                label: Text(store.loadMoreError!),
                              )
                            : store.hasMore
                            ? TextButton(
                                onPressed: store.loadMore,
                                child: const Text('继续探索'),
                              )
                            : Text(
                                '已经看到这条线路的最后一页',
                                style: TextStyle(
                                  color: Theme.of(context).hintColor,
                                ),
                              ),
                      ),
                    ),
                  ),
                ],
                SliverPadding(
                  padding: EdgeInsets.only(
                    bottom: 92 + MediaQuery.paddingOf(context).bottom,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _designDiscovery(ContentStore store) {
    final source = store.selectedSource;
    return Scaffold(
      body: RefreshIndicator(
        onRefresh: store.forceRefresh,
        child: CustomScrollView(
          controller: _scroll,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: templateSections(context, 'discover', {
            'header': [
              DesignSliverHeader(
                title: '发现',
                compact: true,
                actions: [
                  DesignIconButton(
                    icon: Icons.search,
                    label: '搜索作品',
                    onPressed: () => context.push('/search'),
                  ),
                ],
              ),
            ],
            'search': [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                sliver: SliverToBoxAdapter(
                  child: GestureDetector(
                    onTap: () => context.push('/search'),
                    child: AbsorbPointer(
                      child: DesignSearchField(hint: '搜索作品名或作者'),
                    ),
                  ),
                ),
              ),
            ],
            'filters': [
              DesignPinnedHeader(
                height: 104,
                child: Column(
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          Expanded(
                            child: TextButton.icon(
                              onPressed: _sources,
                              icon: const Icon(Icons.alt_route, size: 18),
                              label: Text(
                                store.automaticSource
                                    ? '自动选择 · ${source?.name ?? "寻找来源"}'
                                    : source?.name ?? '选择来源',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                          DesignIconButton(
                            icon: Icons.tune,
                            label: '分类与筛选',
                            onPressed: () => context.push('/explore'),
                          ),
                        ],
                      ),
                    ),
                    DesignSegments<ContentType>(
                      labels: const {
                        ContentType.comic: '漫画',
                        ContentType.novel: '小说',
                      },
                      selected: store.contentType,
                      onChanged: store.setContentType,
                    ),
                  ],
                ),
              ),
            ],
            'status': [
              if (store.loading)
                const SliverToBoxAdapter(
                  child: LinearProgressIndicator(minHeight: 2),
                ),
              if (store.error != null)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: ErrorRetry(
                      message: '此来源暂时无法加载，请重试或切换来源',
                      onRetry: store.forceRefresh,
                    ),
                  ),
                ),
              if (!store.loading && store.error == null && store.items.isEmpty)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(child: Text('暂无内容，试试搜索或切换来源')),
                ),
            ],
            'books': [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                sliver: SliverLayoutBuilder(
                  builder: (context, constraints) => AppearanceCollectionSliver(
                    gridDelegate: collectionGridDelegate(
                      context,
                      constraints.crossAxisExtent,
                      contentWidth: true,
                    ),
                    delegate: SliverChildBuilderDelegate(
                      (context, i) => WorkCard(
                        item: store.items[i],
                        source: store.sourceForItem(store.items[i]),
                        themedLayout: true,
                      ),
                      childCount: store.items.length,
                    ),
                  ),
                ),
              ),
            ],
            'more': [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Center(
                    child: store.loadingMore
                        ? const CircularProgressIndicator()
                        : store.loadMoreError != null
                        ? TextButton(
                            onPressed: store.loadMore,
                            child: const Text('加载失败，点击重试'),
                          )
                        : store.hasMore
                        ? TextButton(
                            onPressed: store.loadMore,
                            child: const Text('加载更多'),
                          )
                        : store.items.isEmpty
                        ? const SizedBox.shrink()
                        : const Text('已显示全部内容'),
                  ),
                ),
              ),
            ],
            'footer': [
              if (AppDesign.of(context).apple)
                const SliverToBoxAdapter(child: SizedBox(height: 110)),
            ],
          }),
        ),
      ),
    );
  }

  Widget _type(String title, ContentType type, ContentStore store) =>
      TextButton(
        onPressed: () {
          setState(() => _featured = 0);
          store.setContentType(type);
        },
        style: TextButton.styleFrom(
          minimumSize: const Size(52, 44),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          backgroundColor: store.contentType == type
              ? Theme.of(context).colorScheme.primary.withValues(alpha: .10)
              : Colors.transparent,
          foregroundColor: store.contentType == type
              ? Theme.of(context).colorScheme.onSurface
              : Theme.of(context).hintColor,
        ),
        child: Text(
          title,
          style: TextStyle(
            fontSize: 14,
            fontWeight: store.contentType == type
                ? FontWeight.w800
                : FontWeight.w400,
          ),
        ),
      );
}

class _BrowseHeader extends SliverPersistentHeaderDelegate {
  _BrowseHeader({required this.child, required this.background});
  final Widget child;
  final Color background;
  @override
  double get minExtent => 64;
  @override
  double get maxExtent => 64;
  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) => ColoredBox(color: background, child: child);
  @override
  bool shouldRebuild(covariant _BrowseHeader oldDelegate) => true;
}
