import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../stores/content_store.dart';
import '../widgets/collection_ui.dart';
import '../widgets/common.dart';
import '../widgets/design_ui.dart';
import '../widgets/source_picker.dart';

/// A source's actual catalog: filters and results stay on the same page.
class LibraryPage extends StatefulWidget {
  const LibraryPage({super.key});
  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  final _scroll = ScrollController();
  bool _grid = true;
  static const _views = {
    'all': '全部作品',
    'updates': '最近更新',
    'newest': '最新上架',
    'popular': '人气作品',
  };
  static const _labels = {
    'genre': '题材',
    'status': '状态',
    'region': '地区',
    'sort': '排序',
  };

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_next);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final store = context.read<ContentStore>();
      if (store.sources.isEmpty) await store.loadSources();
      if (mounted &&
          store.items.isEmpty &&
          !store.loading &&
          store.error == null &&
          store.selectedSource?.capabilities.contains('discover') == true) {
        await store.refresh();
      }
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _next() {
    final store = context.read<ContentStore>();
    if (_scroll.hasClients &&
        _scroll.position.extentAfter < 600 &&
        store.hasMore &&
        !store.loading &&
        !store.loadingMore &&
        store.loadMoreError == null &&
        store.error == null) {
      unawaited(store.loadMore());
    }
  }

  void _top() {
    if (_scroll.hasClients && _scroll.offset > 0) _scroll.jumpTo(0);
  }

  Future<void> _sources() async {
    final store = context.read<ContentStore>();
    final id = await showSourcePicker(
      context: context,
      sources: store.sources,
      selectedId: store.selectedSourceId,
      title: store.contentType == ContentType.comic ? '漫画来源' : '小说来源',
      description: (s) => !s.ready
          ? '当前不可用'
          : s.capabilities.contains('discover')
          ? '浏览分类与作品'
          : '仅支持搜索',
    );
    if (!mounted || id == null) return;
    _top();
    store.selectSource(id);
  }

  void _apply({String? key, String? value, String? view, bool reset = false}) {
    final store = context.read<ContentStore>();
    final source = store.selectedSource;
    if (source == null || !source.ready) return;
    final filters = <String, String?>{
      'genre': reset ? null : store.genre,
      'status': reset ? null : store.status,
      'region': reset ? null : store.region,
      'sort':
          reset || !(source.filterOptions['sort'] ?? []).contains(store.sort)
          ? null
          : store.sort,
    };
    if (key != null) filters[key] = value;
    try {
      _top();
      unawaited(
        store.explore(
          sourceId: source.id,
          view:
              view ??
              (source.discoverViews.contains(store.view) ? store.view : null),
          genre: filters['genre'],
          status: filters['status'],
          region: filters['region'],
          sort: filters['sort'],
        ),
      );
    } on ArgumentError {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('来源选项已更新，请重新选择')));
    } on StateError {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('此来源暂不可用，请切换来源')));
    }
  }

  String? _value(ContentStore store, String key) => switch (key) {
    'genre' => store.genre,
    'status' => store.status,
    'region' => store.region,
    'sort' => store.sort,
    _ => null,
  };

  Widget _filters(ContentStore store, SourceInfo source) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
    child: Column(
      children: [
        if (source.discoverViews.length > 1)
          _FilterRow(
            label: '浏览',
            values: source.discoverViews,
            selected: store.view,
            labels: _views,
            onChanged: (value) => _apply(view: value),
          ),
        for (final entry in source.filterOptions.entries)
          if (_labels.containsKey(entry.key) && entry.value.isNotEmpty)
            _FilterRow(
              label: _labels[entry.key]!,
              values: ['全部', ...entry.value.where((v) => v != '全部')],
              selected: entry.value.contains(_value(store, entry.key))
                  ? _value(store, entry.key)
                  : '全部',
              onChanged: (value) =>
                  _apply(key: entry.key, value: value == '全部' ? null : value),
            ),
        if (source.filterOptions.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(0, 4, 12, 4),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    '此插件未提供分类，可浏览全部作品',
                    style: TextStyle(fontSize: 13),
                  ),
                ),
                TextButton(
                  onPressed: () => context.push('/plugins'),
                  child: const Text('管理插件'),
                ),
              ],
            ),
          ),
      ],
    ),
  );

  void _open(ContentStore store, Map<String, dynamic> item) {
    final source = item['source']?.toString() ?? store.selectedSourceId ?? '';
    final id = item['work_id']?.toString() ?? '';
    if (source.isEmpty || id.isEmpty) return;
    context.push(
      '/work/$source/${Uri.encodeComponent(id)}',
      extra: store.sourceForItem(item) ?? store.selectedSource,
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<ContentStore>();
    final cs = Theme.of(context).colorScheme;
    final source = store.selectedSource;
    final canBrowse =
        source != null &&
        source.ready &&
        source.capabilities.contains('discover');
    final active = [
      store.genre,
      store.status,
      store.region,
      if ((source?.filterOptions['sort'] ?? []).contains(store.sort))
        store.sort,
    ].whereType<String>().where((v) => v.isNotEmpty && v != '全部').toList();
    return Scaffold(
      body: RefreshIndicator(
        onRefresh: () async {
          await store.loadSources();
          await store.forceRefresh();
        },
        child: CustomScrollView(
          controller: _scroll,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverAppBar(
              pinned: true,
              scrolledUnderElevation: 0,
              title: const Text(
                '书库',
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
              ),
              actions: [
                IconButton(
                  tooltip: '分类与筛选',
                  onPressed: _top,
                  icon: const Icon(Icons.tune_rounded),
                ),
                IconButton(
                  tooltip: '搜索作品',
                  onPressed: () => context.push('/search'),
                  icon: const Icon(Icons.search_rounded),
                ),
              ],
            ),
            DesignPinnedHeader(
              height: 60,
              child: Row(
                children: [
                  Expanded(
                    child: TextButton.icon(
                      key: const ValueKey('library-source-picker'),
                      onPressed: _sources,
                      icon: const Icon(Icons.alt_route_rounded, size: 18),
                      label: Text(
                        source?.name ?? '选择来源',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  DesignSegments<ContentType>(
                    labels: const {
                      ContentType.comic: '漫画',
                      ContentType.novel: '小说',
                    },
                    selected: store.contentType,
                    onChanged: (type) {
                      _top();
                      store.setContentType(type);
                    },
                  ),
                ],
              ),
            ),
            if (canBrowse) ...[
              SliverToBoxAdapter(child: _filters(store, source)),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 2, 8, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              active.isEmpty
                                  ? (store.contentType == ContentType.comic
                                        ? '全部漫画'
                                        : '全部小说')
                                  : active.join(' · '),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            if (store.items.isNotEmpty)
                              Text(
                                '已加载 ${store.items.length} 部',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (active.isNotEmpty)
                        TextButton(
                          onPressed: () => _apply(reset: true),
                          child: const Text('重置'),
                        ),
                      IconButton(
                        tooltip: _grid ? '切换列表' : '切换网格',
                        onPressed: () => setState(() => _grid = !_grid),
                        icon: Icon(
                          _grid
                              ? Icons.view_list_outlined
                              : Icons.grid_view_rounded,
                        ),
                      ),
                    ],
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
                    child: ErrorRetry(
                      message: '作品暂时无法加载，请重试或切换来源',
                      onRetry: store.forceRefresh,
                    ),
                  ),
                ),
              if (!store.loading && store.error == null && store.items.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.search_off_rounded, size: 38),
                        const SizedBox(height: 12),
                        const Text('没有符合条件的作品'),
                        TextButton(
                          onPressed: () => _apply(reset: true),
                          child: const Text('清空筛选'),
                        ),
                      ],
                    ),
                  ),
                ),
              if (store.items.isNotEmpty)
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  sliver: _grid
                      ? SliverLayoutBuilder(
                          builder: (context, constraints) => SliverGrid(
                            gridDelegate: collectionGridDelegate(
                              context,
                              constraints.crossAxisExtent,
                              contentWidth: true,
                            ),
                            delegate: SliverChildBuilderDelegate(
                              (context, i) => WorkCard(
                                item: store.items[i],
                                source:
                                    store.sourceForItem(store.items[i]) ??
                                    source,
                                onTap: () => _open(store, store.items[i]),
                              ),
                              childCount: store.items.length,
                            ),
                          ),
                        )
                      : SliverList.builder(
                          itemCount: store.items.length,
                          itemBuilder: (context, i) {
                            final item = store.items[i],
                                title =
                                    store.items[i]['title']?.toString() ?? '';
                            return ListTile(
                              contentPadding: const EdgeInsets.symmetric(
                                vertical: 8,
                              ),
                              leading: SizedBox(
                                width: 48,
                                height: 68,
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(6),
                                  child: ProtectedImage(
                                    ticketOrUrl:
                                        item['cover']?.toString() ?? '',
                                    referer:
                                        source.adapterConfig['cdn_referer']
                                            ?.toString() ??
                                        '',
                                    placeholder: TitleCoverPlaceholder(
                                      title: title,
                                    ),
                                  ),
                                ),
                              ),
                              title: Text(
                                title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Text(
                                item['author']?.toString() ?? '',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              onTap: () => _open(store, item),
                            );
                          },
                        ),
                ),
              if (store.items.isNotEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Center(
                      child: store.loadingMore
                          ? const CircularProgressIndicator()
                          : store.loadMoreError != null
                          ? TextButton.icon(
                              onPressed: store.loadMore,
                              icon: const Icon(Icons.refresh_rounded),
                              label: const Text('加载失败，重试'),
                            )
                          : store.hasMore
                          ? TextButton(
                              onPressed: store.loadMore,
                              child: const Text('加载更多'),
                            )
                          : Text(
                              '已显示全部作品',
                              style: TextStyle(
                                fontSize: 12,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                    ),
                  ),
                ),
            ] else
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.category_outlined, size: 42),
                        const SizedBox(height: 16),
                        Text(
                          source?.ready == true ? '此来源仅支持搜索' : '添加来源，开始浏览分类',
                        ),
                        const SizedBox(height: 12),
                        FilledButton.tonal(
                          onPressed: () => context.push(
                            source?.ready == true ? '/search' : '/plugins',
                          ),
                          child: Text(source?.ready == true ? '搜索作品' : '添加插件'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            const SliverToBoxAdapter(child: SizedBox(height: 32)),
          ],
        ),
      ),
    );
  }
}

class _FilterRow extends StatelessWidget {
  const _FilterRow({
    required this.label,
    required this.values,
    required this.selected,
    required this.onChanged,
    this.labels = const {},
  });
  final String label;
  final List<String> values;
  final String? selected;
  final ValueChanged<String> onChanged;
  final Map<String, String> labels;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      children: [
        SizedBox(
          width: 42,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final value in values)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text(labels[value] ?? value),
                      selected: selected == value,
                      showCheckmark: false,
                      visualDensity: VisualDensity.compact,
                      labelStyle: const TextStyle(fontSize: 13),
                      onSelected: (_) => onChanged(value),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}
