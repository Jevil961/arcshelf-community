import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';
import 'package:go_router/go_router.dart';

import '../core/system_ui_controller.dart';
import '../widgets/cover_stage.dart';
import '../widgets/cover_atmosphere.dart';
import '../stores/content_store.dart';
import '../models/interface_theme.dart';
import '../models/app_design.dart';
import '../widgets/modern_surfaces.dart';

import 'package:flutter/rendering.dart';

import 'package:provider/provider.dart';

/// 主导航壳：底部导航 + IndexedStack 保活的子页面
///
/// 5 个 Tab：本地 / 书架 / 发现 / 插件 / 设置
/// 使用 [StatefulNavigationShell] 切换 Tab 时不销毁页面、不重复拉网。
class MainShell extends StatefulWidget {
  const MainShell({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _tabMotion = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
    value: 1,
  );
  late final _tabCurve = CurvedAnimation(
    parent: _tabMotion,
    curve: Curves.easeOutCubic,
  );
  late final _tabOpacity = Tween<double>(begin: .88, end: 1).animate(_tabCurve);
  late final _tabPosition = Tween<Offset>(
    begin: const Offset(0, .012),
    end: Offset.zero,
  ).animate(_tabCurve);
  late int _lastBranchIndex;
  bool _reduceMotion = false;
  bool _dockCompact = false;
  static const _destinations = <NavigationDestination>[
    NavigationDestination(
      icon: Icon(Icons.auto_stories_outlined),
      selectedIcon: Icon(Icons.auto_stories),
      label: '本地',
    ),
    NavigationDestination(
      icon: Icon(Icons.bookmark_border_outlined),
      selectedIcon: Icon(Icons.bookmark),
      label: '书架',
    ),
    NavigationDestination(
      icon: Icon(Icons.category_outlined),
      selectedIcon: Icon(Icons.category_rounded),
      label: '发现',
    ),
    NavigationDestination(
      icon: Icon(Icons.extension_outlined),
      selectedIcon: Icon(Icons.extension_rounded),
      label: '插件',
    ),
    NavigationDestination(
      icon: Icon(Icons.settings_outlined),
      selectedIcon: Icon(Icons.settings),
      label: '设置',
    ),
  ];

  @override
  void initState() {
    super.initState();
    _lastBranchIndex = widget.navigationShell.currentIndex;
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        AppSystemUiController.reassertMainIfNoReader();
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      AppSystemUiController.reassertMainIfNoReader();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion =
        MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.accessibleNavigationOf(context);
    if (_reduceMotion) _tabMotion.value = 1;
  }

  @override
  void didUpdateWidget(MainShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_lastBranchIndex != widget.navigationShell.currentIndex) {
      _lastBranchIndex = widget.navigationShell.currentIndex;
      _dockCompact = false;
      if (!_reduceMotion) _tabMotion.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _tabCurve.dispose();
    _tabMotion.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final layout = InterfaceTheme.of(context);
    final order = layout.navigationOrder;
    final design = AppDesign.of(context);
    if (design.apple && layout.navigation == 'floating') {
      const icons = [
        CupertinoIcons.book,
        CupertinoIcons.bookmark,
        CupertinoIcons.compass,
        CupertinoIcons.square_grid_2x2,
        CupertinoIcons.settings,
      ];
      return Scaffold(
        extendBody: true,
        body: NotificationListener<UserScrollNotification>(
          onNotification: (event) {
            if (event.depth == 0 &&
                event.metrics.axis == Axis.vertical &&
                event.direction != ScrollDirection.idle) {
              final compact = event.direction == ScrollDirection.reverse;
              if (_dockCompact != compact)
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted) setState(() => _dockCompact = compact);
                });
            }
            return false;
          },
          child: widget.navigationShell,
        ),
        bottomNavigationBar: MediaQuery.viewInsetsOf(context).bottom > 0
            ? null
            : LiquidNavigationDock(
                selected: order.indexOf(widget.navigationShell.currentIndex),
                compact: _dockCompact,
                items: [
                  for (final i in order)
                    (icon: icons[i], label: _destinations[i].label),
                ],
                onSelected: (index) =>
                    widget.navigationShell.goBranch(order[index]),
                onSearch: () => context.push('/search'),
              ),
      );
    }

    if (layout.navigation != 'floating' || design.google) {
      final rail =
          (layout.navigation == 'rail' &&
              MediaQuery.sizeOf(context).width >= 600) ||
          (design.google && MediaQuery.sizeOf(context).width >= 840);
      void select(int index) => widget.navigationShell.goBranch(order[index]);
      final selected = order.indexOf(widget.navigationShell.currentIndex);
      return Scaffold(
        body: Row(
          children: [
            if (rail)
              SafeArea(
                child: NavigationRail(
                  selectedIndex: selected,
                  onDestinationSelected: select,
                  labelType: NavigationRailLabelType.all,
                  destinations: [
                    for (final i in order)
                      NavigationRailDestination(
                        icon: _destinations[i].icon,
                        selectedIcon: _destinations[i].selectedIcon,
                        label: Text(_destinations[i].label),
                      ),
                  ],
                ),
              ),
            Expanded(child: widget.navigationShell),
          ],
        ),
        bottomNavigationBar: rail
            ? null
            : Padding(
                padding: design.google
                    ? const EdgeInsets.fromLTRB(12, 0, 12, 10)
                    : EdgeInsets.zero,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(design.google ? 32 : 0),
                  child: NavigationBar(
                    selectedIndex: selected,
                    onDestinationSelected: select,
                    destinations: [for (final i in order) _destinations[i]],
                  ),
                ),
              ),
      );
    }
    final content = context.watch<ContentStore>();
    final cover = content.featuredItem['cover']?.toString() ?? '';
    return CoverAtmosphere(
      cover: cover,
      referer:
          content.selectedSource?.adapterConfig['cdn_referer']?.toString() ??
          '',
      child: Builder(
        builder: (context) => Scaffold(
          extendBody: true,
          body: Padding(
            padding: EdgeInsets.only(
              bottom: widget.navigationShell.currentIndex == 2
                  ? 0
                  : 84 + MediaQuery.paddingOf(context).bottom,
            ),
            child: FadeTransition(
              opacity: _tabOpacity,
              child: SlideTransition(
                position: _tabPosition,
                child: widget.navigationShell,
              ),
            ),
          ),
          bottomNavigationBar: SafeArea(
            minimum: const EdgeInsets.fromLTRB(22, 8, 22, 10),
            child: Center(
              heightFactor: 1,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 540),
                child: GlassSurface(
                  child: SizedBox(
                    height: 64,
                    child: Row(
                      children: [
                        for (final i in order)
                          Expanded(
                            child: Semantics(
                              selected:
                                  widget.navigationShell.currentIndex == i,
                              button: true,
                              label: _destinations[i].label,
                              child: InkWell(
                                borderRadius: BorderRadius.circular(28),
                                onTap: () {
                                  if (i !=
                                      widget.navigationShell.currentIndex) {
                                    widget.navigationShell.goBranch(i);
                                  }
                                },
                                child: AnimatedContainer(
                                  duration: _reduceMotion
                                      ? Duration.zero
                                      : const Duration(milliseconds: 220),
                                  margin: const EdgeInsets.symmetric(
                                    horizontal: 4,
                                    vertical: 5,
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 6,
                                  ),
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(25),
                                    color:
                                        i == widget.navigationShell.currentIndex
                                        ? Theme.of(context).colorScheme.primary
                                              .withValues(alpha: .14)
                                        : Colors.transparent,
                                  ),
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      IconTheme(
                                        data: IconThemeData(
                                          size: 22,
                                          color:
                                              i ==
                                                  widget
                                                      .navigationShell
                                                      .currentIndex
                                              ? Theme.of(context)
                                                    .colorScheme
                                                    .primary
                                              : Theme.of(context)
                                                    .colorScheme
                                                    .onSurface,
                                        ),
                                        child:
                                            i ==
                                                widget
                                                    .navigationShell
                                                    .currentIndex
                                            ? (_destinations[i].selectedIcon ??
                                                  _destinations[i].icon)
                                            : _destinations[i].icon,
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        _destinations[i].label,
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w600,
                                          color:
                                              i ==
                                                  widget
                                                      .navigationShell
                                                      .currentIndex
                                              ? Theme.of(context)
                                                    .colorScheme
                                                    .primary
                                              : null,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
