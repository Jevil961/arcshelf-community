import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../services/apk_plugin_manifest.dart';
import '../services/plugin_feedback.dart';
import '../stores/apk_plugin_store.dart';
import '../stores/content_store.dart';

/// Installed APKs are content providers inside ArcShelf, not separate readers.
class PluginUseButton extends StatefulWidget {
  const PluginUseButton({
    super.key,
    required this.store,
    required this.plugin,
    this.compact = false,
    this.iconOnly = false,
  });
  final ApkPluginStore store;
  final InstalledApkPlugin plugin;
  final bool compact;
  final bool iconOnly;

  @override
  State<PluginUseButton> createState() => _PluginUseButtonState();
}

class _PluginUseButtonState extends State<PluginUseButton> {
  bool _busy = false;

  Future<void> _open() async {
    if (_busy) return;
    setState(() => _busy = true);
    final store = widget.store;
    try {
      var plugin = store.installed
          .where((p) => p.package == widget.plugin.package)
          .firstOrNull;
      if (plugin == null) throw StateError('插件已卸载，请重新安装');
      if (plugin.descriptor.minHostBuild > store.clientBuild) {
        throw StateError('请先升级 ArcShelf 后再启用此插件');
      }
      if (!store.trusted(plugin)) {
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (dialog) => AlertDialog(
            title: Text('启用 ${plugin!.descriptor.name}'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '作者 ${plugin.descriptor.author} · 已安装 v${plugin.versionName}',
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    '启用后，可直接在 ArcShelf 浏览、搜索和阅读。插件会连接作者配置的网站，处理搜索词和作品编号。',
                  ),
                  const SizedBox(height: 12),
                  const Text('请仅信任你认可的作者。无需官方证书，作者自签名也可使用。'),
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: const Text('查看作者证书'),
                    children: [SelectableText(plugin.certificate)],
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog, false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialog, true),
                child: const Text('信任并启用'),
              ),
            ],
          ),
        );
        if (confirmed != true || !mounted) return;
        await store.trustLocal(plugin);
      }
      await store.setEnabled(plugin.package, true);
      if (!mounted) return;
      plugin = store.installed
          .where((p) => p.package == widget.plugin.package)
          .firstOrNull;
      if (plugin == null || !store.usable(plugin)) {
        throw StateError('插件尚未就绪，请在插件管理中刷新后重试');
      }
      final sources = plugin.descriptor.sources.where((s) {
        final caps = (s['capabilities'] as List).cast<String>();
        return caps.contains('discover') || caps.contains('search');
      }).toList();
      if (sources.isEmpty) throw StateError('此插件没有可浏览或搜索的来源');
      var source = sources.first;
      if (sources.length > 1) {
        final selected = await showModalBottomSheet<Map<String, dynamic>>(
          context: context,
          showDragHandle: true,
          useSafeArea: true,
          builder: (sheet) => ListView.builder(
            shrinkWrap: true,
            itemCount: sources.length,
            itemBuilder: (_, i) => ListTile(
              leading: const Icon(Icons.menu_book_rounded),
              title: Text(sources[i]['name'] as String),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Navigator.pop(sheet, sources[i]),
            ),
          ),
        );
        if (selected == null || !mounted) return;
        source = selected;
      }
      final id = plugin.descriptor.sourceId(source['id'] as String);
      final content = context.read<ContentStore>();
      await content.openPluginSource(
        id,
        source['content_type'] == 'novel'
            ? ContentType.novel
            : ContentType.comic,
      );
      if (!mounted) return;
      final discover = (source['capabilities'] as List).contains('discover');
      if (discover) {
        context.go('/library');
      } else {
        context.push('/search?source=${Uri.encodeComponent(id)}');
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(pluginErrorText(error))));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.store,
    builder: (context, _) {
      final p = widget.store.installed
          .where((p) => p.package == widget.plugin.package)
          .firstOrNull;
      final types = widget.plugin.descriptor.sources
          .map((s) => s['content_type'])
          .toSet();
      final label = types.length == 1
          ? (types.single == 'novel' ? '小说' : '漫画')
          : '内容';
      final ready = p != null && widget.store.usable(p);
      if (widget.iconOnly)
        return IconButton.filledTonal(
          tooltip: ready ? '打开$label' : '启用并打开$label',
          onPressed: _busy || p == null ? null : _open,
          icon: _busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Icon(
                  ready
                      ? Icons.play_arrow_rounded
                      : Icons.power_settings_new_rounded,
                ),
        );
      return FilledButton.icon(
        onPressed: _busy || p == null ? null : _open,
        icon: _busy
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Icon(
                ready ? Icons.auto_stories_rounded : Icons.play_arrow_rounded,
              ),
        label: Text(
          _busy
              ? '正在启用'
              : ready
              ? (widget.compact ? '打开' : '打开$label')
              : widget.compact
              ? '启用'
              : '启用并打开$label',
        ),
      );
    },
  );
}
