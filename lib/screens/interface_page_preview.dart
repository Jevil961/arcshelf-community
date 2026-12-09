import 'package:flutter/material.dart';

import '../core/theme.dart';
import '../models/theme_extension.dart';
import '../models/interface_theme.dart';
import '../widgets/interface_composer.dart';
import '../widgets/collection_ui.dart';
import '../stores/interface_style_store.dart';

/// Uses the same layout renderer and collection widgets as actual pages.
class InterfacePagePreview extends StatefulWidget {
  const InterfacePagePreview({
    super.key,
    required this.theme,
    required this.brightness,
  });
  final AppearanceTheme theme;
  final Brightness brightness;
  @override
  State<InterfacePagePreview> createState() => _InterfacePagePreviewState();
}

class _InterfacePagePreviewState extends State<InterfacePagePreview> {
  var _page = 0;
  @override
  Widget build(BuildContext context) => Theme(
    data: ArcShelfTheme.styled(
      InterfaceStyleStore.instance.style,
      widget.brightness,
      widget.theme,
    ),
    child: Builder(
      builder: (context) {
        final layout = InterfaceTheme.of(context);
        final card = Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('山间来信', style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 8),
                const Text('继续阅读 · 第十二章'),
              ],
            ),
          ),
        );
        final fallback = InterfaceTheme.parse({
          _page == 0 ? 'home' : 'detail': {
            'type': 'column',
            'padding': 20,
            'gap': 16,
            'children': [
              for (final name
                  in (_page == 0
                      ? ['import', 'search', 'filters', 'continue', 'books']
                      : [
                          'poster',
                          'title',
                          'routes',
                          'description',
                          'chapters',
                        ]))
                {'type': 'slot', 'name': name},
            ],
          },
        });
        final node =
            (_page == 0 ? layout.home : layout.detail) ??
            (_page == 0 ? fallback.home : fallback.detail)!;
        return Scaffold(
          appBar: AppBar(
            title: const Text('界面预览'),
            actions: [
              TextButton(
                onPressed: () => setState(() => _page = 1 - _page),
                child: Text(_page == 0 ? '查看详情页' : '查看首页'),
              ),
            ],
          ),
          body: LayoutBuilder(
            builder: (context, constraints) {
              final composer = InterfaceComposer(
                context,
                interactive: false,
                slots: {
                  'import': FilledButton.icon(
                    onPressed: () {},
                    icon: const Icon(Icons.add),
                    label: const Text('导入图书'),
                  ),
                  'search': const TextField(
                    readOnly: true,
                    decoration: InputDecoration(
                      hintText: '搜索我的书库',
                      prefixIcon: Icon(Icons.search),
                    ),
                  ),
                  'filters': Wrap(
                    spacing: 8,
                    children: const [
                      Chip(label: Text('全部')),
                      Chip(label: Text('小说')),
                      Chip(label: Text('漫画')),
                    ],
                  ),
                  'summary': const Text('6 部图书 · 示例内容'),
                  'continue': card,
                  'poster': Center(
                    child: Container(
                      width: 145,
                      height: 200,
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.primaryContainer,
                        borderRadius: BorderRadius.circular(layout.radius),
                      ),
                      alignment: Alignment.center,
                      child: const Icon(Icons.auto_stories_outlined, size: 64),
                    ),
                  ),
                  'title': Text(
                    '山间来信',
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                  'routes': const Chip(label: Text('本地图书')),
                  'description': const Text(
                    '风从山间来，故事从一封信开始。\n这一页只展示布局，示例图书不会加入你的书库。',
                    style: TextStyle(height: 1.8),
                  ),
                },
                feeds: {
                  'books': AppearanceCollectionSliver(
                    gridDelegate: collectionGridDelegate(
                      context,
                      constraints.maxWidth,
                    ),
                    delegate: SliverChildBuilderDelegate(
                      (context, index) => CollectionCoverCard(
                        title: [
                          '山间来信',
                          '漫长的午后',
                          '星光集',
                          '雨后的街道',
                          '远方手记',
                          '四季',
                        ][index],
                        cover: '',
                        source: 'local',
                        subtitle: '示例图书',
                        onTap: () {},
                      ),
                      childCount: 6,
                    ),
                  ),
                  'chapters': SliverList.builder(
                    itemCount: 8,
                    itemBuilder: (_, i) => ListTile(
                      title: Text('第 ${i + 1} 章  故事的开始'),
                      trailing: const Icon(Icons.chevron_right),
                    ),
                  ),
                },
              );
              return CustomScrollView(slivers: composer.slivers(node));
            },
          ),
          bottomNavigationBar: SafeArea(
            minimum: layout.navigation == 'floating'
                ? const EdgeInsets.fromLTRB(22, 8, 22, 10)
                : EdgeInsets.zero,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(
                layout.navigation == 'floating' ? 28 : 0,
              ),
              child: NavigationBar(
                selectedIndex: layout.navigationOrder.indexOf(0),
                onDestinationSelected: (_) {},
                destinations: [
                  for (final i in layout.navigationOrder)
                    const [
                      NavigationDestination(
                        icon: Icon(Icons.auto_stories_outlined),
                        label: '本地',
                      ),
                      NavigationDestination(
                        icon: Icon(Icons.bookmark_border),
                        label: '书架',
                      ),
                      NavigationDestination(
                        icon: Icon(Icons.category_outlined),
                        label: '发现',
                      ),
                      NavigationDestination(
                        icon: Icon(Icons.extension_outlined),
                        label: '插件',
                      ),
                      NavigationDestination(
                        icon: Icon(Icons.person_outline),
                        label: '我的',
                      ),
                    ][i],
                ],
              ),
            ),
          ),
        );
      },
    ),
  );
}
