import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/arcshelf_plugin_repository.dart';
import '../services/plugin_repository.dart';
import '../stores/plugin_repository_store.dart';

class PluginRepositoriesPage extends StatefulWidget {
  const PluginRepositoriesPage({super.key, required this.store});
  final PluginRepositoryStore store;
  @override
  State<PluginRepositoriesPage> createState() => _PluginRepositoriesPageState();
}

class _PluginRepositoriesPageState extends State<PluginRepositoriesPage> {
  bool _busy = false;

  Future<void> _action(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.toString().replaceFirst('FormatException: ', '')),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _add() async {
    final controller = TextEditingController();
    final input = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('添加插件仓库'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('填写 GitHub 用户名/仓库名，或仓库描述文件的 HTTPS 地址'),
            const SizedBox(height: 16),
            TextField(
              controller: controller,
              autofocus: true,
              autocorrect: false,
              enableSuggestions: false,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                hintText: 'owner/arcshelf-extensions',
                labelText: '仓库地址',
              ),
              onSubmitted: (v) => Navigator.of(dialogContext).pop(v),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(controller.text),
            child: const Text('继续'),
          ),
        ],
      ),
    );
    // Dispose after the route has completed its transition.
    WidgetsBinding.instance.addPostFrameCallback((_) => controller.dispose());
    if (input == null || input.trim().isEmpty || !mounted) return;
    await _reviewAndAdd(input);
  }

  Future<void> _reviewAndAdd(String input) => _action(() async {
    final descriptor = await widget.store.prepare(input);
    if (!mounted) return;
    final trusted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('添加 ${descriptor.name}'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('此仓库的发布者可以提供和更新插件。安装 APK 前仍会检查作者证书，并由系统确认安装。'),
              const SizedBox(height: 16),
              SelectableText(descriptor.homepage),
              const SizedBox(height: 16),
              const Text('发布者公钥 SHA-256'),
              const SizedBox(height: 6),
              SelectableText(
                descriptor.fingerprint,
                style: Theme.of(dialogContext).textTheme.bodySmall,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('信任并添加'),
          ),
        ],
      ),
    );
    if (trusted == true) {
      await widget.store.add(descriptor);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('仓库已添加，返回 APK 扩展即可选择安装插件')),
        );
      }
    }
  });

  Future<void> _openArcShelfRepository() async {
    final opened = await launchUrl(
      Uri.parse(arcShelfPluginRepositoryHomepage),
      mode: LaunchMode.externalApplication,
    );
    if (!opened && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('暂时无法打开 GitHub，请稍后重试')));
    }
  }

  Widget _arcShelfRepositoryCard(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Card(
        margin: EdgeInsets.zero,
        color: cs.primaryContainer.withValues(alpha: .4),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.extension_rounded, color: cs.primary),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'ArcShelf Extensions',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              const Text('按需选择小说与漫画插件，独立安装和更新。添加前会显示发布者信息，由你确认。'),
              const SizedBox(height: 8),
              Text(
                arcShelfPluginRepositoryInput,
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
              ),
              const SizedBox(height: 18),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: _busy
                        ? null
                        : () => _reviewAndAdd(arcShelfPluginRepositoryInput),
                    icon: const Icon(Icons.add_rounded),
                    label: const Text('添加 ArcShelf 仓库'),
                  ),
                  TextButton.icon(
                    onPressed: _busy ? null : _openArcShelfRepository,
                    icon: const Icon(Icons.open_in_new_rounded),
                    label: const Text('查看 GitHub'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _remove(UserPluginRepository repo) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('移除仓库'),
        content: Text(
          '移除 ${repo.descriptor.name} 后，该仓库管理的插件会停止在线访问。插件 APK、离线图书和阅读记录会保留。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('移除'),
          ),
        ],
      ),
    );
    if (yes == true) await _action(() => widget.store.remove(repo.id));
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.store,
    builder: (context, _) {
      final repositories = widget.store.repositories;
      final hasArcShelfRepository = repositories.any(
        (r) => r.descriptor.url == arcShelfPluginRepositoryUrl,
      );
      final cs = Theme.of(context).colorScheme;
      return Scaffold(
        appBar: AppBar(
          title: const Text('插件仓库'),
          actions: [
            IconButton(
              tooltip: '刷新仓库',
              onPressed: _busy || widget.store.checking
                  ? null
                  : () => _action(widget.store.refresh),
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: _busy ? null : _add,
          icon: const Icon(Icons.add_rounded),
          label: const Text('添加仓库'),
        ),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(22, 16, 22, 100),
              children: [
                Text(
                  '选择来源的地方',
                  style: Theme.of(context).textTheme.headlineSmall
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 10),
                Text(
                  '仓库由你添加与管理\nAPP 不会自动订阅或安装任何在线来源',
                  style: TextStyle(height: 1.7, color: cs.onSurfaceVariant),
                ),
                const SizedBox(height: 24),
                if (_busy || widget.store.checking)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 20),
                    child: LinearProgressIndicator(),
                  ),
                if (!hasArcShelfRepository) _arcShelfRepositoryCard(context),
                if (repositories.isEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 48,
                    ),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(24),
                    ),
                    child: Column(
                      children: [
                        Icon(
                          Icons.inventory_2_outlined,
                          size: 46,
                          color: cs.primary,
                        ),
                        const SizedBox(height: 18),
                        const Text('还没有添加仓库'),
                        const SizedBox(height: 8),
                        Text(
                          '可以使用 GitHub 托管的 ArcShelf 插件仓库\n也可以直接导入本地插件 APK',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            height: 1.6,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                for (final repo in repositories)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 14),
                    child: Card(
                      clipBehavior: Clip.antiAlias,
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Icon(Icons.inventory_2_outlined),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    repo.descriptor.name,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                Switch.adaptive(
                                  value: repo.enabled,
                                  onChanged: _busy
                                      ? null
                                      : (v) => _action(
                                          () => widget.store.setEnabled(
                                            repo.id,
                                            v,
                                          ),
                                        ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            SelectableText(
                              repo.descriptor.homepage,
                              style: TextStyle(
                                fontSize: 12,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 10),
                            Text(
                              !repo.enabled
                                  ? '已停用'
                                  : repo.index?.fresh == true
                                  ? '${repo.index!.plugins.length} 个插件 · 索引 ${repo.sequence}'
                                  : '索引已过期，请刷新',
                              style: TextStyle(
                                color: cs.onSurfaceVariant,
                                fontSize: 12,
                              ),
                            ),
                            if (repo.error != null)
                              Padding(
                                padding: const EdgeInsets.only(top: 10),
                                child: Text(
                                  repo.error!,
                                  style: TextStyle(
                                    color: cs.error,
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                            ExpansionTile(
                              tilePadding: EdgeInsets.zero,
                              title: const Text(
                                '发布者与验证信息',
                                style: TextStyle(fontSize: 12),
                              ),
                              children: [
                                SelectableText(
                                  '公钥 SHA-256\n${repo.descriptor.fingerprint}\n\n${repo.descriptor.url}',
                                  style: const TextStyle(
                                    fontSize: 11,
                                    height: 1.6,
                                  ),
                                ),
                              ],
                            ),
                            Align(
                              alignment: Alignment.centerRight,
                              child: TextButton.icon(
                                onPressed: _busy ? null : () => _remove(repo),
                                icon: const Icon(Icons.remove_circle_outline),
                                label: const Text('移除仓库'),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    },
  );
}
