import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../stores/content_store.dart';
import '../models/app_design.dart';
import 'design_ui.dart';

/// An intentional source-free state, never disguised as a network error.
class PluginEmptyState extends StatelessWidget {
  const PluginEmptyState({super.key, this.searchOnly = false});
  final bool searchOnly;
  @override
  Widget build(BuildContext context) => Consumer<ContentStore>(
    builder: (context, store, _) => Scaffold(
      appBar: AppBar(
        title: const Text('发现'),
        actions: [
          IconButton(
            tooltip: '搜索',
            onPressed: () => context.push('/search'),
            icon: const Icon(Icons.search_rounded),
          ),
          IconButton(
            tooltip: '插件管理',
            onPressed: () => context.push('/plugins'),
            icon: const Icon(Icons.extension_outlined),
          ),
        ],
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(32),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DesignSegments<ContentType>(
                  labels: const {
                    ContentType.comic: '漫画',
                    ContentType.novel: '小说',
                  },
                  selected: store.contentType,
                  onChanged: store.setContentType,
                ),
                const SizedBox(height: 28),
                Container(
                  padding: const EdgeInsets.all(28),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.primary
                        .withValues(alpha: .08),
                    borderRadius: BorderRadius.circular(32),
                  ),
                  child: Icon(
                    Icons.extension_outlined,
                    size: 52,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
                const SizedBox(height: 28),
                Text(
                  AppDesign.of(context).original
                      ? (searchOnly ? '从搜索 开始下一本' : '让书库 向外延伸')
                      : (searchOnly ? '搜索作品' : '添加内容来源'),
                  style: Theme.of(context).textTheme.headlineSmall
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 12),
                Text(
                  searchOnly
                      ? '当前来源提供搜索功能\n搜索书名或作者，找到想读的故事\n也可以添加支持浏览的来源'
                      : '尚无可浏览的${store.contentType == ContentType.comic ? '漫画' : '小说'}来源\n添加你信任的来源与仓库\n也可以随时回到本地阅读',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    height: 1.8,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 28),
                DesignPrimaryButton(
                  onPressed: () =>
                      context.push(searchOnly ? '/search' : '/plugins'),
                  icon: searchOnly ? Icons.search_rounded : Icons.add_rounded,
                  label: searchOnly ? '搜索作品' : '添加插件与仓库',
                ),
                const SizedBox(height: 12),
                TextButton(
                  onPressed: () => context.go('/'),
                  child: const Text('打开本地书库'),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
