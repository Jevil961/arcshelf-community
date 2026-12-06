import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../stores/content_store.dart';
import '../widgets/common.dart';
import '../widgets/cover_atmosphere.dart';
import '../widgets/studio_motion.dart';
import '../widgets/studio_ui.dart';

/// The active source's real discovery directory. Saved works and offline
/// chapters have their own homes in the shelf and Downloads.
class LibraryPage extends StatefulWidget {
  const LibraryPage({super.key});

  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  bool _switchingType = false;
  String? _draftSource;
  String? _status;
  String? _region;
  String? _sort;

  static const _viewLabels = {
    'updates': '最近更新',
    'newest': '新作上架',
    'popular': '人气作品',
    'all': '全部作品',
  };
  static const _viewIcons = {
    'updates': Icons.history_rounded,
    'newest': Icons.auto_awesome_outlined,
    'popular': Icons.local_fire_department_outlined,
    'all': Icons.grid_view_rounded,
  };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final store = context.read<ContentStore>();
      if (store.sources.isEmpty) await store.loadSources();
    });
  }

  Future<void> _changeType(ContentType type) async {
    final store = context.read<ContentStore>();
    if (_switchingType || type == store.contentType) return;
    HapticFeedback.selectionClick();
    setState(() => _switchingType = true);
    store.setContentType(type);
    // Do not expose the previous type's source options during its async load.
    await store.loadSources();
    if (mounted) setState(() => _switchingType = false);
  }

  void _resetDraft(SourceInfo? source) {
    if (_draftSource == source?.id) return;
    _draftSource = source?.id;
    _status = null;
    _region = null;
    _sort = null;
  }

  Future<void> _chooseSource() async {
    final store = context.read<ContentStore>();
    final chosen = await showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheetContext) => SizedBox(
        height: MediaQuery.sizeOf(sheetContext).height * .62,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 4, 24, 16),
              child: Text(
                store.contentType == ContentType.comic ? '漫画线路' : '小说线路',
                style: const TextStyle(
                  fontSize: 23,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            Expanded(
              child: ListView(
                children: [
                  for (final source in store.sources)
                    ListTile(
                      enabled: source.ready,
                      leading: SourceStatusDot(status: source.status),
                      title: Text(source.name),
                      subtitle: Text(_sourceDescription(source)),
                      trailing: source.id == store.selectedSource?.id
                          ? Icon(
                              Icons.check_circle_rounded,
                              color: Theme.of(sheetContext).colorScheme.primary,
                            )
                          : const Icon(Icons.chevron_right_rounded),
                      onTap: () => Navigator.of(sheetContext).pop(source.id),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    if (!mounted || chosen == null) return;
    HapticFeedback.selectionClick();
    store.selectSource(chosen);
  }

  String _sourceDescription(SourceInfo source) {
    if (!source.ready) return '当前不可用';
    if (source.status == 'degraded') return '近期抽查未通过 · 可手动尝试';
    final genres = _options(source, 'genre');
    if (genres.isNotEmpty) return '支持题材分类与作品发现';
    if (source.capabilities.contains('discover')) return '支持作品发现';
    return '可通过多源搜索寻找作品';
  }

  List<String> _options(SourceInfo source, String key) =>
      (source.filterOptions[key] ?? const <String>[])
          .where((value) => value.isNotEmpty && value != '全部')
          .toSet()
          .toList(growable: false);

  void _browse({String? genre, String? view, bool clearFilters = false}) {
    final store = context.read<ContentStore>();
    final source = store.selectedSource;
    if (_switchingType || source == null || !source.ready) return;
    HapticFeedback.selectionClick();
    try {
      // Pin this source and apply every filter in one request. A source race
      // cannot move a chosen category onto an incompatible second source.
      unawaited(
        store.explore(
          sourceId: source.id,
          view: view,
          genre: genre,
          status: clearFilters ? null : _status,
          region: clearFilters ? null : _region,
          sort: clearFilters ? null : _sort,
        ),
      );
      context.push('/browse');
    } on ArgumentError {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('线路选项已更新，请重新选择分类')));
    } on StateError {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('当前线路暂不支持此入口，请切换线路')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<ContentStore>();
    final source = store.selectedSource;
    _resetDraft(source);
    final cs = Theme.of(context).colorScheme;
    final novel = store.contentType == ContentType.novel;
    final ready = source != null && source.ready && !_switchingType;
    final hasDiscover = ready && source.capabilities.contains('discover');
    final genres = hasDiscover ? _options(source, 'genre') : const <String>[];
    final views = hasDiscover ? source.discoverViews : const <String>[];
    final covers = store.items
        .where((item) => item['source']?.toString() == source?.id)
        .take(6)
        .toList(growable: false);
    final cover = covers.isEmpty ? '' : covers.first['cover']?.toString() ?? '';
    final reducedMotion = StudioMotion.reduceOf(context);
    final duration = reducedMotion
        ? Duration.zero
        : const Duration(milliseconds: 280);

    return CoverAtmosphere(
      cover: cover,
      referer: source?.adapterConfig['cdn_referer']?.toString() ?? '',
      child: Builder(
        builder: (context) => Scaffold(
          body: FixedHeaderPageBody(
            appBar: StudioPageHeader(
              key: const ValueKey('library-app-bar'),
              title: '书库',
              subtitle: '从一个喜欢的题材，遇见下一本。',
              actions: [
                IconButton(
                  tooltip: '插件中心',
                  onPressed: () => context.push('/plugins'),
                  icon: const Icon(Icons.extension_outlined, size: 21),
                ),
                IconButton.filledTonal(
                  tooltip: '搜索作品',
                  onPressed: () => context.push('/search'),
                  icon: const Icon(Icons.search_rounded, size: 21),
                ),
              ],
            ),
            header: Padding(
              padding: const EdgeInsets.fromLTRB(22, 0, 22, 6),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      key: const ValueKey('library-source-picker'),
                      onPressed: _switchingType ? null : _chooseSource,
                      icon: const Icon(Icons.alt_route_rounded, size: 17),
                      label: Text(
                        source?.name ?? '选择线路',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  _TypeSwitch(
                    selected: store.contentType,
                    enabled: !_switchingType,
                    duration: duration,
                    onChanged: _changeType,
                  ),
                ],
              ),
            ),
            body: AnimatedSwitcher(
              duration: duration,
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              layoutBuilder: (current, previous) => Stack(
                alignment: Alignment.topCenter,
                children: [
                  for (final child in previous)
                    IgnorePointer(child: ExcludeSemantics(child: child)),
                  if (current != null) current,
                ],
              ),
              child: CustomScrollView(
                key: ValueKey(
                  'library-explore-${store.contentType}-${source?.id}',
                ),
                slivers: [
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(22, 18, 22, 0),
                    sliver: SliverToBoxAdapter(
                      child: StudioReveal(
                        child: _ExploreBanner(
                          novel: novel,
                          onTap: ready
                              ? () => hasDiscover
                                    ? _browse(
                                        view: views.contains('all')
                                            ? 'all'
                                            : null,
                                        clearFilters: true,
                                      )
                                    : context.push('/search')
                              : null,
                          action: hasDiscover
                              ? views.contains('all')
                                    ? '打开全部作品'
                                    : '开始探索'
                              : '多源搜索作品',
                        ),
                      ),
                    ),
                  ),
                  if (_switchingType)
                    const SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.all(30),
                        child: Center(child: CircularProgressIndicator()),
                      ),
                    )
                  else if (source == null || !source.ready)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.all(22),
                        child: StudioPanel(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                '准备好新的故事了吗？',
                                style: TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                '当前没有可用线路，可以刷新线路列表后重试。',
                                style: TextStyle(
                                  color: cs.onSurfaceVariant,
                                  height: 1.6,
                                ),
                              ),
                              const SizedBox(height: 12),
                              TextButton.icon(
                                onPressed: store.loadSources,
                                icon: const Icon(Icons.refresh_rounded),
                                label: const Text('刷新线路'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    )
                  else ...[
                    if (source.status == 'degraded')
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(24, 14, 24, 0),
                          child: Text(
                            '这条线路近期抽查未通过，部分内容可能暂时无法打开。',
                            style: TextStyle(
                              fontSize: 12,
                              height: 1.5,
                              color: cs.error,
                            ),
                          ),
                        ),
                      ),
                    if (views.isNotEmpty) ...[
                      const SliverToBoxAdapter(
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(22, 28, 22, 14),
                          child: StudioSectionTitle(title: '换个角度发现'),
                        ),
                      ),
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 22),
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final view in views)
                                ActionChip(
                                  avatar: Icon(
                                    _viewIcons[view] ?? Icons.explore_outlined,
                                    size: 17,
                                  ),
                                  label: Text(_viewLabels[view] ?? view),
                                  onPressed: () =>
                                      _browse(view: view, clearFilters: true),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ],
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(22, 28, 22, 16),
                        child: StudioSectionTitle(
                          title: novel ? '探索小说题材' : '探索漫画题材',
                          subtitle: genres.isEmpty ? null : '挑一个喜欢的，慢慢往下看',
                        ),
                      ),
                    ),
                    if (genres.isNotEmpty)
                      SliverPadding(
                        padding: const EdgeInsets.symmetric(horizontal: 22),
                        sliver: SliverLayoutBuilder(
                          builder: (context, constraints) {
                            final width = constraints.crossAxisExtent;
                            final columns = width > 720
                                ? 4
                                : width > 480
                                ? 3
                                : 2;
                            final extent =
                                112 +
                                (MediaQuery.textScalerOf(context).scale(15) -
                                        15) *
                                    2;
                            return SliverGrid.builder(
                              gridDelegate:
                                  SliverGridDelegateWithFixedCrossAxisCount(
                                    crossAxisCount: columns,
                                    crossAxisSpacing: 12,
                                    mainAxisSpacing: 12,
                                    mainAxisExtent: extent,
                                  ),
                              itemCount: genres.length,
                              itemBuilder: (_, index) => StudioReveal(
                                delay: Duration(milliseconds: (index % 4) * 35),
                                offset: 8,
                                child: _GenreCard(
                                  key: ValueKey(
                                    'library-genre-${genres[index]}',
                                  ),
                                  label: genres[index],
                                  index: index,
                                  onTap: () => _browse(genre: genres[index]),
                                ),
                              ),
                            );
                          },
                        ),
                      )
                    else
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 22),
                          child: StudioPanel(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Icon(
                                  Icons.travel_explore_rounded,
                                  color: cs.primary,
                                  size: 26,
                                ),
                                const SizedBox(height: 12),
                                const Text(
                                  '让故事主动靠近',
                                  style: TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 7),
                                Text(
                                  hasDiscover
                                      ? '当前线路未开放题材筛选。可以从最近更新发现作品，或用多源搜索寻找喜欢的故事。'
                                      : '当前线路未开放分类与发现列表。输入书名、作者或关键词，试试多源搜索。',
                                  style: TextStyle(
                                    fontSize: 12,
                                    height: 1.65,
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                                const SizedBox(height: 12),
                                FilledButton.tonalIcon(
                                  onPressed: () => context.push('/search'),
                                  icon: const Icon(
                                    Icons.search_rounded,
                                    size: 18,
                                  ),
                                  label: const Text('去搜索'),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    if (hasDiscover && _hasExtraFilters(source))
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(22, 28, 22, 0),
                          child: _buildFilters(source),
                        ),
                      ),
                    if (covers.isNotEmpty) ...[
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(22, 30, 22, 16),
                          child: StudioSectionTitle(
                            title: '刚刚遇见的故事',
                            subtitle: '来自${source.name}的当前书单',
                            trailing: hasDiscover
                                ? IconButton(
                                    tooltip: '打开当前书单',
                                    onPressed: () => context.push('/browse'),
                                    icon: const Icon(
                                      Icons.arrow_forward_rounded,
                                      size: 20,
                                    ),
                                  )
                                : null,
                          ),
                        ),
                      ),
                      SliverToBoxAdapter(
                        child: SizedBox(
                          height:
                              188 +
                              MediaQuery.textScalerOf(context).scale(12) * 2,
                          child: ListView.separated(
                            padding: const EdgeInsets.symmetric(horizontal: 22),
                            scrollDirection: Axis.horizontal,
                            itemCount: covers.length,
                            separatorBuilder: (_, index) =>
                                const SizedBox(width: 14),
                            itemBuilder: (_, index) => _RecentCover(
                              item: covers[index],
                              referer:
                                  source.adapterConfig['cdn_referer']
                                      ?.toString() ??
                                  '',
                              onTap: () {
                                final item = covers[index];
                                final id = item['work_id']?.toString() ?? '';
                                if (id.isEmpty) return;
                                context.push(
                                  '/work/${source.id}/${Uri.encodeComponent(id)}',
                                  extra: source,
                                );
                              },
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                  SliverPadding(
                    padding: EdgeInsets.only(
                      bottom: 112 + MediaQuery.paddingOf(context).bottom,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  bool _hasExtraFilters(SourceInfo source) => [
    'status',
    'region',
    'sort',
  ].any((key) => _options(source, key).isNotEmpty);

  Widget _buildFilters(SourceInfo source) {
    final cs = Theme.of(context).colorScheme;
    return StudioPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const StudioSectionTitle(title: '再挑细一点', subtitle: '也可以与上面的题材搭配使用'),
          const SizedBox(height: 20),
          for (final key in ['status', 'region', 'sort'])
            if (_options(source, key).isNotEmpty) ...[
              Text(
                {'status': '更新状态', 'region': '作品地区', 'sort': '排列方式'}[key]!,
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: 7),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final value in ['全部', ..._options(source, key)])
                    ChoiceChip(
                      label: Text(value),
                      showCheckmark: false,
                      selected: (_filterValue(key) ?? '全部') == value,
                      onSelected: (_) {
                        HapticFeedback.selectionClick();
                        setState(() {
                          final selected = value == '全部' ? null : value;
                          if (key == 'status') _status = selected;
                          if (key == 'region') _region = selected;
                          if (key == 'sort') _sort = selected;
                        });
                      },
                    ),
                ],
              ),
              const SizedBox(height: 15),
            ],
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: () => _browse(),
              icon: const Icon(Icons.arrow_forward_rounded, size: 18),
              label: const Text('探索这些作品'),
            ),
          ),
        ],
      ),
    );
  }

  String? _filterValue(String key) => key == 'status'
      ? _status
      : key == 'region'
      ? _region
      : _sort;
}

class _TypeSwitch extends StatelessWidget {
  const _TypeSwitch({
    required this.selected,
    required this.enabled,
    required this.duration,
    required this.onChanged,
  });
  final ContentType selected;
  final bool enabled;
  final Duration duration;
  final ValueChanged<ContentType> onChanged;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: .45),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final type in ContentType.values)
            AnimatedContainer(
              duration: duration,
              curve: Curves.easeOutCubic,
              decoration: BoxDecoration(
                color: selected == type ? cs.surface : Colors.transparent,
                borderRadius: BorderRadius.circular(12),
                boxShadow: selected == type
                    ? [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: .05),
                          blurRadius: 9,
                          offset: const Offset(0, 2),
                        ),
                      ]
                    : const [],
              ),
              child: TextButton(
                key: ValueKey('library-type-${type.name}'),
                onPressed: enabled ? () => onChanged(type) : null,
                style: TextButton.styleFrom(
                  minimumSize: const Size(54, 40),
                  padding: const EdgeInsets.symmetric(horizontal: 11),
                ),
                child: Text(
                  type == ContentType.comic ? '漫画' : '小说',
                  style: TextStyle(
                    color: selected == type
                        ? cs.onSurface
                        : cs.onSurfaceVariant,
                    fontWeight: selected == type
                        ? FontWeight.w700
                        : FontWeight.w400,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ExploreBanner extends StatelessWidget {
  const _ExploreBanner({
    required this.novel,
    required this.action,
    required this.onTap,
  });
  final bool novel;
  final String action;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(27),
        side: BorderSide(color: cs.primary.withValues(alpha: .14)),
      ),
      child: Ink(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              cs.primary.withValues(alpha: .14),
              cs.tertiary.withValues(alpha: .08),
              cs.surfaceContainerLow,
            ],
          ),
        ),
        child: StudioPressable(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'THE NEXT STORY',
                        style: TextStyle(
                          fontSize: 9,
                          letterSpacing: 2.1,
                          color: cs.primary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 13),
                      Text(
                        novel ? '字里有天地，\n总有你喜欢的。' : '画里有世界，\n每一种都值得。',
                        style: const TextStyle(
                          fontSize: 24,
                          height: 1.35,
                          letterSpacing: -.7,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 19),
                      Row(
                        children: [
                          Text(
                            action,
                            style: TextStyle(
                              fontSize: 12,
                              color: cs.primary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(width: 7),
                          Icon(
                            Icons.arrow_forward_rounded,
                            size: 15,
                            color: cs.primary,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (MediaQuery.sizeOf(context).width >= 380 &&
                    MediaQuery.textScalerOf(context).scale(1) < 1.3) ...[
                  const SizedBox(width: 10),
                  Container(
                    padding: const EdgeInsets.all(13),
                    decoration: BoxDecoration(
                      color: cs.surface.withValues(alpha: .65),
                      borderRadius: BorderRadius.circular(19),
                      border: Border.all(
                        color: cs.onSurface.withValues(alpha: .04),
                      ),
                    ),
                    child: Icon(
                      novel
                          ? Icons.auto_stories_outlined
                          : Icons.interests_outlined,
                      size: 28,
                      color: cs.primary.withValues(alpha: .8),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _GenreCard extends StatelessWidget {
  const _GenreCard({
    super.key,
    required this.label,
    required this.index,
    required this.onTap,
  });
  final String label;
  final int index;
  final VoidCallback onTap;

  IconData get icon {
    if (RegExp('恋|爱|愛|情').hasMatch(label)) {
      return Icons.favorite_outline_rounded;
    }
    if (RegExp('热血|熱血|格斗|竞技|運動|体育').hasMatch(label)) return Icons.bolt_rounded;
    if (RegExp('科幻|机战').hasMatch(label)) return Icons.rocket_launch_outlined;
    if (RegExp('悬疑|懸疑|推理|侦探').hasMatch(label)) return Icons.search_rounded;
    if (RegExp('校园|校園|青春').hasMatch(label)) return Icons.school_outlined;
    if (RegExp('冒险|冒險|奇幻').hasMatch(label)) return Icons.explore_outlined;
    if (RegExp('古风|历史|武侠|玄幻|魔法').hasMatch(label)) {
      return Icons.auto_awesome_outlined;
    }
    if (RegExp('搞笑|生活|治愈').hasMatch(label)) return Icons.wb_sunny_outlined;
    return Icons.interests_outlined;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tints = [cs.primary, cs.tertiary, cs.secondary];
    final tint = tints[index % tints.length];
    return Material(
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(21),
        side: BorderSide(color: tint.withValues(alpha: .1)),
      ),
      child: Ink(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [tint.withValues(alpha: .11), cs.surfaceContainerLow],
          ),
        ),
        child: StudioPressable(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(17),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Icon(icon, size: 23, color: tint.withValues(alpha: .8)),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          height: 1.25,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      Icons.north_east_rounded,
                      size: 15,
                      color: cs.onSurfaceVariant.withValues(alpha: .6),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RecentCover extends StatelessWidget {
  const _RecentCover({
    required this.item,
    required this.referer,
    required this.onTap,
  });
  final Map<String, dynamic> item;
  final String referer;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final title = item['title']?.toString() ?? '';
    return SizedBox(
      width: 110,
      child: InkWell(
        borderRadius: BorderRadius.circular(15),
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: 148,
              width: 110,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(15),
                child: ProtectedImage(
                  ticketOrUrl: item['cover']?.toString() ?? '',
                  referer: referer,
                  fit: BoxFit.cover,
                  placeholder: TitleCoverPlaceholder(title: title),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12,
                height: 1.45,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
