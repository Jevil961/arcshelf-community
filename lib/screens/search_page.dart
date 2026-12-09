import '../widgets/template_sections.dart';
import '../widgets/source_picker.dart';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../core/session.dart';
import '../models/models.dart';
import '../stores/content_store.dart';
import '../widgets/common.dart';
import '../widgets/studio_ui.dart';
import '../models/app_design.dart';
import '../widgets/design_ui.dart';

class SearchPage extends StatefulWidget {
  const SearchPage({super.key, this.initialQuery, this.initialSource});

  final String? initialQuery;
  final String? initialSource;

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final _ctrl = TextEditingController();
  final _focus = FocusNode();
  String? _searchSourceId;

  @override
  void initState() {
    super.initState();
    final store = context.read<ContentStore>();
    _searchSourceId =
        store.sources.any((s) => s.id == widget.initialSource && s.ready)
        ? widget.initialSource
        : null;
    // 恢复上次关键词到输入框（结果仍在 store 里）
    final initial = widget.initialQuery?.trim() ?? '';
    if (initial.isNotEmpty) {
      _ctrl.text = initial;
    } else if (store.query.isNotEmpty) {
      _ctrl.text = store.query;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (initial.isNotEmpty) {
        _doSearch(initial);
      } else {
        _focus.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _doSearch(String q) async {
    final t = q.trim();
    if (t.isEmpty) return;
    final store = context.read<ContentStore>();
    final session = context.read<AppSession>();
    _focus.unfocus();
    await session.addSearchHistory(t);
    if (!mounted) return;
    await store.search(t, sourceId: _searchSourceId);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<ContentStore>();
    final session = context.watch<AppSession>();
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () =>
              context.canPop() ? context.pop() : context.go('/library'),
        ),
        title: const Text(
          '搜索',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
        ),
      ),
      body: Column(
        children: [
          // Keep this slot when the keyboard opens. Removing the leading
          // Padding makes Flutter replace the following, also unkeyed Padding
          // and disposes the live text input connection during the inset update.
          Visibility(
            visible:
                AppDesign.of(context).original &&
                MediaQuery.viewInsetsOf(context).bottom == 0,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(22, 8, 22, 16),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          '下一段故事，在这里',
                          style: TextStyle(
                            fontSize: 27,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -.8,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '一起寻找漫画与文字里的万千世界',
                          style: TextStyle(
                            fontSize: 12,
                            color: Theme.of(context)
                                .colorScheme
                                .onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          ...templateSections(context, 'search', {
            'search': [
              KeyedSubtree(
                key: const ValueKey('ui-search-search'),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: DesignSearchField(
                    controller: _ctrl,
                    focusNode: _focus,
                    hint: '搜索作品名或作者',
                    onSubmitted: _doSearch,
                    onClear: () {
                      store.clearQueryKeepResults();
                      setState(() {});
                    },
                    onChanged: (_) => setState(() {}),
                  ),
                ),
              ),
            ],
            'summary': [
              KeyedSubtree(
                key: const ValueKey('ui-search-summary'),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                  child: Row(
                    children: [
                      Icon(
                        Icons.travel_explore_rounded,
                        size: 16,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          store.searching
                              ? '已返回 ${store.searchCompleted}/${store.searchTotal} 条线路 · 同名作品自动合并'
                              : '找到 ${store.searchGroups.length} 部作品 · ${store.searchResults.length} 条线路结果',
                          style: TextStyle(
                            fontSize: 11,
                            color: Theme.of(context)
                                .colorScheme
                                .onSurfaceVariant,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () => _doSearch(_ctrl.text),
                        child: const Text('搜索'),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            'filters': [
              KeyedSubtree(
                key: const ValueKey('ui-search-filters'),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextButton.icon(
                          icon: const Icon(Icons.filter_list_rounded, size: 18),
                          label: Text(
                            _searchSourceId == null
                                ? '全部已启用来源'
                                : store.sources
                                          .where((s) => s.id == _searchSourceId)
                                          .firstOrNull
                                          ?.name ??
                                      '选择搜索来源',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onPressed: () async {
                            final choice = await showSourcePicker(
                              context: context,
                              sources: store.sources
                                  .where(
                                    (s) =>
                                        s.ready &&
                                        s.capabilities.contains('search'),
                                  )
                                  .toList(),
                              title: '搜索范围',
                              selectedId: _searchSourceId ?? 'auto',
                              automaticLabel: '全部已启用来源',
                              automaticDescription: '分批搜索，结果陆续显示；可以随时停止',
                            );
                            if (!mounted || choice == null) return;
                            setState(
                              () => _searchSourceId = choice == 'auto'
                                  ? null
                                  : choice,
                            );
                            if (_ctrl.text.trim().isNotEmpty)
                              _doSearch(_ctrl.text);
                          },
                        ),
                      ),
                      if (store.searching)
                        TextButton.icon(
                          onPressed: store.stopSearch,
                          icon: const Icon(
                            Icons.stop_circle_outlined,
                            size: 18,
                          ),
                          label: const Text('停止'),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          }),
          if (store.searching) const LinearProgressIndicator(minHeight: 2),
          Expanded(child: _buildBody(store, session)),
        ],
      ),
    );
  }

  Widget _buildBody(ContentStore store, AppSession session) {
    final showHistory =
        store.query.isEmpty && store.searchResults.isEmpty && !store.searching;
    if (showHistory) {
      return _buildHistory(session);
    }
    // 有上次结果但输入为空：仍展示结果 + 顶部历史条
    if (store.query.isEmpty && store.searchResults.isNotEmpty) {
      return Column(
        children: [
          if (session.searchHistory.isNotEmpty)
            _historyChips(session, compact: true),
          Expanded(child: _buildResults(store)),
        ],
      );
    }
    if (store.searching && store.searchResults.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (store.searchError != null) {
      return ErrorRetry(
        message: store.searchError!,
        onRetry: () => _doSearch(store.query),
      );
    }
    if (store.searchResults.isEmpty) {
      return EmptyState(
        icon: Icons.search_off_rounded,
        title: '没有找到「${store.query}」相关结果',
        subtitle: '可尝试切换线路或更换关键词',
      );
    }
    return _buildResults(store);
  }

  Widget _buildResults(ContentStore store) {
    final width = MediaQuery.sizeOf(context).width;
    final columns = width >= 700
        ? 5
        : width >= 500
        ? 4
        : 3;
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columns,
        crossAxisSpacing: 12,
        mainAxisSpacing: 16,
        mainAxisExtent:
            ((width - 40 - (columns - 1) * 12) / columns) * 4 / 3 +
            90 * MediaQuery.textScalerOf(context).scale(1),
      ),
      itemCount: store.searchGroups.length,
      itemBuilder: (_, i) {
        final group = store.searchGroups[i];
        final item = group.primary;
        final source = store.sourceForItem(item);
        return WorkCard(
          key: ValueKey('search-work-${group.id}'),
          item: item,
          source: source,
          showSource: true,
          sourceLabel: '${group.sourceCount} 条线路 · 详情可切换',
          onTap: () => context.push(
            '/work/${item['source']}/${Uri.encodeComponent(item['work_id'].toString())}',
            extra: groupedWorkRouteExtra(
              sourceInfo: source,
              group: group,
              searchRevision: store.searchRevision,
            ),
          ),
        );
      },
    );
  }

  Widget _buildHistory(AppSession session) {
    final hist = session.searchHistory;
    return ListView(
      padding: const EdgeInsets.fromLTRB(22, 12, 22, 24),
      children: [
        Row(
          children: [
            const Expanded(child: StudioSectionTitle(title: '最近搜索')),
            if (hist.isNotEmpty)
              TextButton(
                onPressed: () async {
                  await session.clearSearchHistory();
                },
                child: const Text('清空'),
              ),
          ],
        ),
        if (hist.isEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 16),
            child: EmptyState(
              icon: Icons.manage_search_rounded,
              title: '从一个名字开始',
              subtitle: '输入书名或作者，多条线路一起找\n最近搜索的作品会留在这里',
            ),
          )
        else
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final q in hist)
                InputChip(
                  label: Text(q, style: const TextStyle(fontSize: 13)),
                  onPressed: () {
                    _ctrl.text = q;
                    _doSearch(q);
                  },
                  onDeleted: () => session.removeSearchHistory(q),
                  deleteIconColor: Theme.of(context).colorScheme.onSurface
                      .withValues(alpha: 0.45),
                ),
            ],
          ),
      ],
    );
  }

  Widget _historyChips(AppSession session, {bool compact = false}) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Align(
        alignment: Alignment.centerLeft,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final q in session.searchHistory.take(12))
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ActionChip(
                    label: Text(q, style: const TextStyle(fontSize: 12)),
                    visualDensity: VisualDensity.compact,
                    onPressed: () {
                      _ctrl.text = q;
                      _doSearch(q);
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
