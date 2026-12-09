import '../widgets/template_sections.dart';

import 'package:flutter/cupertino.dart';

import '../models/app_design.dart';
import '../widgets/design_ui.dart';

import 'dart:convert';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../core/rules/rule_source.dart';
import '../stores/apk_plugin_store.dart';
import '../stores/json_plugin_store.dart';
import '../services/plugin_feedback.dart';
import '../widgets/apk_plugin_icon.dart';
import '../widgets/studio_ui.dart';
import '../widgets/plugin_layout.dart';
import '../models/interface_theme.dart';
import '../widgets/plugin_use_actions.dart';
import '../services/apk_plugin_manifest.dart';

class PluginHubPage extends StatefulWidget {
  const PluginHubPage({super.key, this.jsonStore, this.apkStore});
  final JsonPluginStore? jsonStore;
  final ApkPluginStore? apkStore;
  @override
  State<PluginHubPage> createState() => _PluginHubPageState();
}

class _PluginHubPageState extends State<PluginHubPage> {
  JsonPluginStore get store => widget.jsonStore ?? JsonPluginStore.instance;
  ApkPluginStore get apk => widget.apkStore ?? ApkPluginStore.instance;
  String _filter = 'all';
  String _query = '';
  final _queryController = TextEditingController();
  @override
  void dispose() {
    _queryController.dispose();
    super.dispose();
  }

  bool _busy = false;
  void _error(Object error) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(pluginErrorText(error))));
    }
  }

  Future<void> _network() async {
    var input = '';
    final url = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('从网络添加'),
        content: TextField(
          onChanged: (value) => input = value,
          autofocus: true,
          keyboardType: TextInputType.url,
          textInputAction: TextInputAction.done,
          onSubmitted: (v) => Navigator.of(dialog).pop(v),
          decoration: const InputDecoration(
            labelText: 'JSON 或来源详情链接',
            hintText: 'https://…',
            helperText: '阅读、异次元或 ArcShelf JSON',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialog).pop(input),
            child: const Text('解析来源'),
          ),
        ],
      ),
    );
    if (url == null || url.trim().isEmpty || !mounted) return;
    setState(() => _busy = true);
    try {
      final entries = await store.inspectUrl(url.trim());
      if (mounted) await _preview(entries, origin: url.trim());
    } catch (error) {
      _error(error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _file() async {
    try {
      const group = XTypeGroup(
        label: 'JSON 来源',
        extensions: ['json'],
        mimeTypes: ['application/json', 'text/plain'],
      );
      final file = await openFile(acceptedTypeGroups: [group]);
      if (file == null) return;
      if (await file.length() > JsonPluginStore.maxBytes) {
        throw const FormatException('文件超过 8 MiB');
      }
      final entries = await store.inspectText(
        utf8.decode(await file.readAsBytes()).replaceFirst('\uFEFF', ''),
      );
      if (mounted) await _preview(entries);
    } catch (error) {
      _error(error);
    }
  }

  Future<void> _paste() async {
    var input = '';
    final raw = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('粘贴 JSON'),
        content: SizedBox(
          width: 520,
          child: TextField(
            onChanged: (value) => input = value,
            autofocus: true,
            minLines: 6,
            maxLines: 12,
            decoration: const InputDecoration(
              hintText: '粘贴一个来源或来源数组',
              alignLabelWithHint: true,
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialog).pop(input),
            child: const Text('解析来源'),
          ),
        ],
      ),
    );
    if (raw == null || !mounted) return;
    try {
      await _preview(await store.inspectText(raw));
    } catch (error) {
      _error(error);
    }
  }

  Future<void> _preview(
    List<RuleCandidate> entries, {
    String origin = '',
  }) async {
    final sources = await showModalBottomSheet<List<RuleSource>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheet) => _ImportPreview(entries: entries),
    );
    if (sources == null || sources.isEmpty) return;
    try {
      await store.install(sources, origin: origin);
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('已添加 ${sources.length} 个来源')));
      }
    } catch (error) {
      _error(error);
    }
  }

  void _add({bool sourcesOnly = false}) => showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    builder: (sheet) => SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(12, 14, 12, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              sourcesOnly ? '导入书源／图源' : '添加插件与书源',
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
            ),
          ),
          for (final option in <(IconData, String, String, VoidCallback)>[
            (
              Icons.link_rounded,
              '网络 JSON',
              '粘贴阅读、异次元或 ArcShelf 来源地址',
              _network,
            ),
            (Icons.data_object_rounded, '本地 JSON', '导入文件或来源合集', _file),
            (Icons.content_paste_rounded, '粘贴规则', '解析剪贴板中的 JSON', _paste),
            if (!sourcesOnly) ...[
              (
                Icons.palette_outlined,
                '主题与阅读外观',
                '预览、导入与管理独立主题',
                () => context.push('/plugins/themes'),
              ),
              (
                Icons.android_rounded,
                'APK 插件',
                '安装与管理 ArcShelf API 1 扩展',
                () => context.push('/plugins/apk'),
              ),
              (
                Icons.inventory_2_outlined,
                'APK 仓库',
                '添加 GitHub 或 HTTPS 插件仓库',
                () => context.push('/plugins/repositories'),
              ),
            ],
          ])
            ListTile(
              leading: Icon(option.$1),
              title: Text(option.$2),
              subtitle: Text(option.$3),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () {
                Navigator.of(sheet).pop();
                option.$4();
              },
            ),
        ],
      ),
    ),
  );
  Future<void> _details(JsonPluginRecord record) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (sheet) => SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            record.rule.name,
            style: Theme.of(sheet).textTheme.headlineSmall,
          ),
          const SizedBox(height: 10),
          Text(
            '${record.rule.format} · ${record.rule.type == 'comic' ? '漫画' : '小说'}',
          ),
          const SizedBox(height: 10),
          SelectableText(record.rule.baseUrl),
          const SizedBox(height: 14),
          Text(
            record.rule.description,
            maxLines: 5,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 18),
          const Text('权限：访问源站及其返回的公开内容地址。纯脚本转换在独立进程运行，不提供账户、文件或网络脚本接口。'),
          const SizedBox(height: 20),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: () {
                  Navigator.of(sheet).pop();
                  store.test(record.rule.id);
                },
                icon: const Icon(Icons.speed_rounded),
                label: const Text('测试来源'),
              ),
              OutlinedButton.icon(
                onPressed: () async {
                  await Clipboard.setData(
                    ClipboardData(text: store.exportJson(record.rule.id)),
                  );
                  if (sheet.mounted) Navigator.of(sheet).pop();
                },
                icon: const Icon(Icons.copy_rounded),
                label: const Text('复制 JSON'),
              ),
              if (record.origin.isNotEmpty)
                OutlinedButton.icon(
                  onPressed: () async {
                    Navigator.of(sheet).pop();
                    try {
                      final entries = await store.inspectUrl(record.origin);
                      if (mounted) {
                        await _preview(entries, origin: record.origin);
                      }
                    } catch (e) {
                      _error(e);
                    }
                  },
                  icon: const Icon(Icons.update_rounded),
                  label: const Text('检查更新'),
                ),
              TextButton.icon(
                onPressed: () async {
                  final confirmed = await showDialog<bool>(
                    context: sheet,
                    builder: (dialog) => AlertDialog(
                      title: const Text('移除此来源？'),
                      content: const Text('已下载图书、收藏和阅读进度会保留。'),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.of(dialog).pop(false),
                          child: const Text('取消'),
                        ),
                        FilledButton(
                          onPressed: () => Navigator.of(dialog).pop(true),
                          child: const Text('移除'),
                        ),
                      ],
                    ),
                  );
                  if (confirmed != true || !sheet.mounted) return;
                  try {
                    await store.remove(record.rule.id);
                    if (sheet.mounted) Navigator.of(sheet).pop();
                  } catch (e) {
                    _error(e);
                  }
                },
                icon: const Icon(Icons.delete_outline_rounded),
                label: const Text('移除'),
              ),
            ],
          ),
        ],
      ),
    ),
  );

  Future<void> _apkAction(String action, InstalledApkPlugin plugin) async {
    try {
      if (action == 'toggle')
        await apk.setEnabled(plugin.package, !apk.enabled(plugin.package));
      if (action == 'uninstall') await apk.uninstall(plugin.package);
      if (action == 'update') {
        final entry = apk.entry(plugin.package);
        if (entry != null) await apk.installFromMarket(entry);
      }
    } catch (e) {
      _error(e);
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: Listenable.merge([store, apk]),
    builder: (context, _) {
      final cs = Theme.of(context).colorScheme;
      final records = store.records
          .where(
            (r) =>
                (_filter == 'all' ||
                    (_filter == 'enabled'
                        ? r.enabled
                        : r.rule.type == _filter)) &&
                (_query.isEmpty ||
                    '${r.rule.name} ${r.rule.baseUrl} ${r.rule.author}'
                        .toLowerCase()
                        .contains(_query)),
          )
          .toList();
      final plugins = apk.installed
          .where(
            (p) =>
                (_filter != 'enabled' || apk.usable(p)) &&
                (_filter == 'all' ||
                    _filter == 'enabled' ||
                    p.descriptor.sources.any(
                      (s) => s['content_type'] == _filter,
                    )) &&
                (_query.isEmpty ||
                    '${p.descriptor.name} ${p.descriptor.author}'
                        .toLowerCase()
                        .contains(_query)),
          )
          .toList();
      final ready = store.enabledCount + apk.installed.where(apk.usable).length;
      return Scaffold(
        body: SafeArea(
          bottom: false,
          child: CustomScrollView(
            slivers: templateSections(context, 'plugins', {
              'header': [
                if (!AppDesign.of(context).original)
                  DesignSliverHeader(
                    title: '插件',
                    compact: true,
                    actions: [
                      DesignIconButton(
                        icon: Icons.extension_outlined,
                        label: '功能扩展',
                        onPressed: () => context.push('/features'),
                      ),
                      DesignIconButton(
                        icon: Icons.add,
                        label: '添加插件与书源',
                        onPressed: _busy ? null : _add,
                      ),
                      PopupMenuButton<String>(
                        tooltip: '插件工具',
                        onSelected: (route) => context.push(route),
                        itemBuilder: (_) => const [
                          PopupMenuItem(
                            value: '/plugins/themes',
                            child: Text('主题与阅读外观'),
                          ),
                          PopupMenuItem(
                            value: '/plugins/repositories',
                            child: Text('插件仓库'),
                          ),
                          PopupMenuItem(value: '/help', child: Text('使用说明')),
                        ],
                      ),
                    ],
                  )
                else
                  SliverToBoxAdapter(
                    child: StudioPageHeader(
                      title: '插件',
                      subtitle:
                          '$ready 已启用 · ${apk.installed.length + store.records.length} 已安装',
                      actions: [
                        IconButton(
                          tooltip: '功能扩展',
                          onPressed: () => context.push('/features'),
                          icon: const Icon(Icons.extension_outlined),
                        ),
                        IconButton.filledTonal(
                          tooltip: '添加插件与书源',
                          onPressed: _busy ? null : _add,
                          icon: const Icon(Icons.add_rounded),
                        ),
                        PopupMenuButton<String>(
                          tooltip: '插件工具',
                          onSelected: (route) => context.push(route),
                          itemBuilder: (_) => const [
                            PopupMenuItem(
                              value: '/plugins/themes',
                              child: Text('主题与阅读外观'),
                            ),
                            PopupMenuItem(
                              value: '/plugins/repositories',
                              child: Text('插件仓库'),
                            ),
                            PopupMenuItem(value: '/help', child: Text('使用说明')),
                          ],
                        ),
                      ],
                    ),
                  ),
              ],
              'controls': [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(22, 0, 22, 12),
                  sliver: SliverToBoxAdapter(
                    child: Column(
                      children: [
                        if (AppDesign.of(context).apple)
                          DesignGroup(
                            children: [
                              ListTile(
                                leading: const Icon(
                                  CupertinoIcons.square_grid_2x2,
                                ),
                                title: const Text('插件市场'),
                                trailing: const Icon(
                                  CupertinoIcons.chevron_forward,
                                  size: 16,
                                ),
                                onTap: () => context.push('/plugins/apk'),
                              ),
                              ListTile(
                                key: const ValueKey('import_sources'),
                                leading: const Icon(CupertinoIcons.doc_text),
                                title: const Text('导入书源与图源'),
                                trailing: const Icon(
                                  CupertinoIcons.chevron_forward,
                                  size: 16,
                                ),
                                onTap: _busy
                                    ? null
                                    : () => _add(sourcesOnly: true),
                              ),
                            ],
                          )
                        else
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: PluginShortcut(
                                  icon: Icons.storefront_outlined,
                                  title: '插件市场',
                                  subtitle: '发现更多扩展',
                                  highlight: true,
                                  onTap: () => context.push('/plugins/apk'),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: PluginShortcut(
                                  key: const ValueKey('import_sources'),
                                  icon: Icons.data_object_rounded,
                                  title: '导入书源',
                                  subtitle: '小说与漫画图源',
                                  onTap: _busy
                                      ? null
                                      : () => _add(sourcesOnly: true),
                                ),
                              ),
                            ],
                          ),
                        const SizedBox(height: 16),
                        DesignSearchField(
                          controller: _queryController,
                          hint: '搜索插件与书源',
                          onChanged: (v) =>
                              setState(() => _query = v.trim().toLowerCase()),
                          onClear: () => setState(() => _query = ''),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: !AppDesign.of(context).original
                                  ? DesignSegments<String>(
                                      labels: const {
                                        'all': '全部',
                                        'enabled': '已启用',
                                        'comic': '漫画',
                                        'novel': '小说',
                                      },
                                      selected: _filter,
                                      onChanged: (v) =>
                                          setState(() => _filter = v),
                                    )
                                  : SingleChildScrollView(
                                      scrollDirection: Axis.horizontal,
                                      child: Row(
                                        children: [
                                          for (final f in [
                                            ('all', '全部'),
                                            ('enabled', '已启用'),
                                            ('comic', '漫画'),
                                            ('novel', '小说'),
                                          ])
                                            Padding(
                                              padding: const EdgeInsets.only(
                                                right: 6,
                                              ),
                                              child: PluginFilterChip(
                                                label: f.$2,
                                                selected: _filter == f.$1,
                                                onSelected: () => setState(
                                                  () => _filter = f.$1,
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                            ),
                            if (records.isNotEmpty)
                              PopupMenuButton<String>(
                                tooltip: '批量管理 JSON 来源',
                                onSelected: (a) async {
                                  try {
                                    if (a == 'export') {
                                      await Clipboard.setData(
                                        ClipboardData(text: store.exportJson()),
                                      );
                                    } else {
                                      await store.setEnabledMany(
                                        records.map((r) => r.rule.id),
                                        a == 'on',
                                      );
                                    }
                                  } catch (e) {
                                    _error(e);
                                  }
                                },
                                itemBuilder: (_) => [
                                  PopupMenuItem(
                                    value: 'on',
                                    child: Text(
                                      '启用这 ${records.length} 个 JSON 来源',
                                    ),
                                  ),
                                  PopupMenuItem(
                                    value: 'off',
                                    child: Text(
                                      '停用这 ${records.length} 个 JSON 来源',
                                    ),
                                  ),
                                  const PopupMenuItem(
                                    value: 'export',
                                    child: Text('导出 JSON 来源'),
                                  ),
                                ],
                              ),
                          ],
                        ),
                        if (store.error != null)
                          Text(store.error!, style: TextStyle(color: cs.error)),
                      ],
                    ),
                  ),
                ),
              ],
              'apk': [
                SliverList.builder(
                  itemCount: plugins.length,
                  itemBuilder: (context, i) {
                    final plugin = plugins[i],
                        update = apk.entry(plugins[i].package);
                    final active = apk.usable(plugin),
                        hasUpdate =
                            update != null &&
                            update.status == 'ready' &&
                            update.versionCode > plugin.versionCode;
                    return Padding(
                      key: ValueKey(plugin.package),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 22,
                        vertical: 5,
                      ),
                      child: Material(
                        color: cs.surfaceContainerLow,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(
                            AppDesign.of(context).apple
                                ? 22
                                : AppDesign.of(context).google
                                ? 28
                                : InterfaceTheme.of(context).radius,
                          ),
                          side: BorderSide(
                            color: cs.outlineVariant.withValues(alpha: .15),
                          ),
                        ),
                        child: ListTile(
                          contentPadding: const EdgeInsets.fromLTRB(
                            13,
                            7,
                            3,
                            7,
                          ),
                          leading: ApkPluginIcon(
                            descriptor: plugin.descriptor,
                            bytes: plugin.icon,
                            size: 42,
                          ),
                          title: Text(
                            plugin.descriptor.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          subtitle: Text(
                            'v${plugin.versionName} · ${active
                                ? '已启用'
                                : apk.enabled(plugin.package)
                                ? '待启用'
                                : '已停用'}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (hasUpdate)
                                IconButton(
                                  tooltip: '更新插件',
                                  onPressed: () => _apkAction('update', plugin),
                                  icon: Icon(
                                    Icons.upgrade_rounded,
                                    color: cs.primary,
                                  ),
                                ),
                              PluginUseButton(
                                store: apk,
                                plugin: plugin,
                                compact: !AppDesign.of(context).original,
                                iconOnly:
                                    AppDesign.of(context).original ||
                                    MediaQuery.sizeOf(context).width < 350 ||
                                    MediaQuery.textScalerOf(context).scale(14) >
                                        18,
                              ),
                              PopupMenuButton<String>(
                                tooltip: '管理${plugin.descriptor.name}',
                                onSelected: (a) => _apkAction(a, plugin),
                                itemBuilder: (_) => [
                                  if (apk.trusted(plugin))
                                    PopupMenuItem(
                                      value: 'toggle',
                                      child: Text(
                                        apk.enabled(plugin.package)
                                            ? '停用'
                                            : '启用',
                                      ),
                                    ),
                                  if (hasUpdate)
                                    PopupMenuItem(
                                      value: 'update',
                                      child: Text('更新到 ${update.versionName}'),
                                    ),
                                  const PopupMenuItem(
                                    value: 'uninstall',
                                    child: Text('卸载'),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ],
              'json': [
                SliverList.builder(
                  itemCount: records.length,
                  itemBuilder: (context, i) {
                    final record = records[i], rule = record.rule;
                    return Padding(
                      key: ValueKey(rule.id),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 22,
                        vertical: 5,
                      ),
                      child: Material(
                        color: cs.surfaceContainerLow,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(
                            AppDesign.of(context).apple
                                ? 22
                                : AppDesign.of(context).google
                                ? 28
                                : InterfaceTheme.of(context).radius,
                          ),
                          side: BorderSide(
                            color: cs.outlineVariant.withValues(alpha: .15),
                          ),
                        ),
                        child: ListTile(
                          contentPadding: const EdgeInsets.fromLTRB(
                            13,
                            7,
                            8,
                            7,
                          ),
                          leading: Icon(
                            rule.type == 'comic'
                                ? Icons.auto_stories_outlined
                                : Icons.menu_book_outlined,
                          ),
                          title: Text(
                            rule.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          subtitle: Text(
                            store.health[rule.id] ??
                                '${rule.format} · ${rule.type == 'comic' ? '漫画' : '小说'} · ${record.enabled ? '已启用' : '已停用'}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                          onTap: () => _details(record),
                          trailing: DesignSwitch(
                            value: record.enabled,
                            onChanged: (v) async {
                              try {
                                await store.setEnabled(rule.id, v);
                              } catch (e) {
                                _error(e);
                              }
                            },
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ],
              'empty': [
                if (records.isEmpty && plugins.isEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.all(28),
                      child: Column(
                        children: [
                          const Icon(Icons.extension_outlined, size: 36),
                          const SizedBox(height: 12),
                          Text(
                            store.records.isEmpty && apk.installed.isEmpty
                                ? '还没有安装内容插件'
                                : '没有匹配的插件',
                          ),
                          const SizedBox(height: 12),
                          FilledButton.icon(
                            onPressed: () => context.push('/plugins/apk'),
                            icon: const Icon(Icons.storefront_outlined),
                            label: const Text('浏览插件市场'),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
              'footer': [
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: AppDesign.of(context).apple ? 120 : 24,
                  ),
                ),
              ],
            }),
          ),
        ),
      );
    },
  );
}

class _ImportPreview extends StatefulWidget {
  const _ImportPreview({required this.entries});
  final List<RuleCandidate> entries;
  @override
  State<_ImportPreview> createState() => _ImportPreviewState();
}

class _ImportPreviewState extends State<_ImportPreview> {
  final selected = <int>{};
  String query = '';
  @override
  void initState() {
    super.initState();
    for (var i = 0; i < widget.entries.length; i++) {
      if (widget.entries[i].compatible &&
          widget.entries[i].source!.original['enabled'] != false) {
        selected.add(i);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final visible = [
      for (var i = 0; i < widget.entries.length; i++)
        if (widget.entries[i].name.toLowerCase().contains(query.toLowerCase()))
          i,
    ];
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: keyboard),
      child: SizedBox(
        height: (MediaQuery.sizeOf(context).height - keyboard) * .9,
        child: Column(
          children: [
            Expanded(
              child: CustomScrollView(
                slivers: [
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(20, 24, 20, 10),
                    sliver: SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            '选择要添加的来源',
                            style: TextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            '${widget.entries.where((r) => r.compatible).length} 个可导入 · ${widget.entries.where((r) => !r.compatible).length} 个待适配',
                            style: const TextStyle(fontSize: 14),
                          ),
                          const SizedBox(height: 12),
                          const Text(
                            '来源可访问源站及返回的公开内容地址。仅选择你信任且有权使用的来源。',
                            style: TextStyle(fontSize: 14, height: 1.5),
                          ),
                          const SizedBox(height: 16),
                          TextField(
                            decoration: const InputDecoration(
                              prefixIcon: Icon(Icons.search_rounded),
                              hintText: '筛选来源名称',
                            ),
                            textInputAction: TextInputAction.done,
                            onSubmitted: (_) =>
                                FocusScope.of(context).unfocus(),
                            onChanged: (s) => setState(() => query = s),
                          ),
                          Wrap(
                            children: [
                              TextButton(
                                onPressed: () => setState(() {
                                  selected.clear();
                                  for (final i in visible) {
                                    if (widget.entries[i].compatible) {
                                      selected.add(i);
                                    }
                                  }
                                }),
                                child: const Text('选择可用项'),
                              ),
                              TextButton(
                                onPressed: () =>
                                    setState(() => selected.clear()),
                                child: const Text('清空选择'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  SliverList.builder(
                    itemCount: visible.length,
                    itemBuilder: (context, index) {
                      final i = visible[index], entry = widget.entries[i];
                      return CheckboxListTile(
                        controlAffinity: ListTileControlAffinity.leading,
                        value: selected.contains(i),
                        onChanged: !entry.compatible
                            ? null
                            : (v) => setState(
                                () => v == true
                                    ? selected.add(i)
                                    : selected.remove(i),
                              ),
                        title: Text(
                          entry.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          entry.compatible
                              ? '${entry.source!.format} · ${entry.source!.type == 'comic' ? '漫画' : '小说'}${entry.source!.legacyHttp ? ' · 使用 HTTP' : ''}'
                              : entry.notice,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: selected.isEmpty
                        ? null
                        : () => Navigator.of(context).pop([
                            for (final i in selected) widget.entries[i].source!,
                          ]),
                    child: Text('添加 ${selected.length} 个来源'),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
