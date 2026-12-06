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
    final selected = await showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(sheetContext).height * .55,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 4, 24, 16),
                child: Text(
                  store.contentType == ContentType.novel ? '选择小说线路' : '选择漫画线路',
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Expanded(
                child: ListView(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.bolt_rounded),
                      title: const Text('自动选择最快线路'),
                      subtitle: const Text('在抽查通过的线路中，优先打开响应最快的来源'),
                      trailing: store.automaticSource
                          ? const Icon(Icons.check_circle_rounded)
                          : null,
                      onTap: () => Navigator.of(sheetContext).pop('auto'),
                    ),
                    for (final source in store.sources)
                      ListTile(
                        leading: SourceStatusDot(status: source.status),
                        title: Text(source.name),
                        subtitle: Text(
                          !source.ready
                              ? '当前不可用'
                              : source.adapterType == 'android_plugin' &&
                                    !source.capabilities.contains('discover')
                              ? '仅提供搜索 · 可在多源搜索中使用'
                              : source.status == 'degraded'
                              ? (source.adapterConfig['_audit_note']
                                        ?.toString() ??
                                    source.availabilityNote ??
                                    '完整性抽查未通过 · 可手动重试')
                              : store.sourceFailure(source.id) != null
                              ? '最近加载失败 · 可点击重试'
                              : store.sourceLatency(source.id) != null
                              ? '${store.sourceLatency(source.id)} ms · 最近有效响应'
                              : '点击切换来源',
                        ),
                        trailing: source.id == store.selectedSource?.id
                            ? const Icon(Icons.check_circle_rounded)
                            : const Icon(Icons.chevron_right),
                        enabled:
                            source.ready &&
                            source.capabilities.contains('discover'),
                        onTap: () => Navigator.of(sheetContext).pop(source.id),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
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
    final items = store.items;
    final featured = items.take(5).toList();
    final size = MediaQuery.sizeOf(context);
    final heroHeight = (size.height * .52).clamp(320.0, 580.0);
    final source = store.selectedSource;
    if (_heroSource != source?.id) {
      _heroSource = source?.id;
      _featured = 0;
    }
    final referer = source?.adapterConfig['cdn_referer']?.toString() ?? '';
    final columns = size.width >= 700
        ? 5
        : size.width >= 500
        ? 4
        : 3;
    final cardHeight =
        ((size.width - 40 - (columns - 1) * 12) / columns) * 4 / 3 +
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
                  flexibleSpace: FlexibleSpaceBar(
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
                                      cover: item['cover']?.toString() ?? '',
                                      referer: referer,
                                      title: item['title']?.toString() ?? '',
                                      editorial: true,
                                      kicker:
                                          store.contentType == ContentType.comic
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
                                                    v.toString().isNotEmpty,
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
                                    duration: const Duration(milliseconds: 200),
                                    width: i == _featured ? 18 : 5,
                                    height: 5,
                                    margin: const EdgeInsets.symmetric(
                                      horizontal: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(4),
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onSurface
                                          .withValues(
                                            alpha: i == _featured ? .7 : .18,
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
                          const Text(
                            '可以重试、切换来源，或前往下载页阅读已保存的内容。',
                            textAlign: TextAlign.center,
                          ),
                          TextButton(
                            onPressed: store.forceRefresh,
                            child: const Text('重新加载'),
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
                                  store.error!,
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
                    sliver: SliverGrid.builder(
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: columns,
                        crossAxisSpacing: 12,
                        mainAxisSpacing: 18,
                        mainAxisExtent: cardHeight,
                      ),
                      itemCount: items.length,
                      itemBuilder: (context, i) => WorkCard(
                        item: items[i],
                        source: store.sourceForItem(items[i]),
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
