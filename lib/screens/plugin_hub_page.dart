import 'dart:convert';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../core/rules/rule_source.dart';
import '../stores/apk_plugin_store.dart';
import '../stores/json_plugin_store.dart';
import '../widgets/studio_ui.dart';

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
          .showSnackBar(SnackBar(content: Text(error.toString())));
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

  void _add() => showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    builder: (sheet) => SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(12, 14, 12, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Padding(
            padding: EdgeInsets.all(12),
            child: Text(
              '添加来源',
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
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

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: Listenable.merge([store, apk]),
    builder: (context, _) {
      final cs = Theme.of(context).colorScheme;
      final records = store.records
          .where(
            (r) =>
                _filter == 'all' ||
                (_filter == 'enabled' ? r.enabled : r.rule.type == _filter),
          )
          .where(
            (r) =>
                _query.isEmpty ||
                '${r.rule.name} ${r.rule.baseUrl} ${r.rule.author}'
                    .toLowerCase()
                    .contains(_query),
          )
          .toList();
      final enabled = store.enabledCount;
      return Scaffold(
        body: SafeArea(
          bottom: false,
          child: CustomScrollView(
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '插件',
                              style: Theme.of(context).textTheme.headlineLarge
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                          ),
                          IconButton(
                            tooltip: '插件使用说明',
                            onPressed: () => context.push('/help'),
                            icon: const Icon(Icons.help_outline_rounded),
                          ),
                          IconButton.filledTonal(
                            tooltip: '添加来源',
                            onPressed: _busy ? null : _add,
                            icon: const Icon(Icons.add_rounded),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Text(
                        '把喜欢的内容，接进自己的书库',
                        style: TextStyle(
                          fontSize: 15,
                          color: cs.onSurfaceVariant,
                          height: 1.5,
                        ),
                      ),
                      const SizedBox(height: 24),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(22),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(28),
                          gradient: LinearGradient(
                            colors: [
                              cs.primaryContainer.withValues(alpha: .6),
                              cs.tertiaryContainer.withValues(alpha: .28),
                            ],
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              Icons.extension_rounded,
                              color: cs.primary,
                              size: 32,
                            ),
                            const SizedBox(height: 18),
                            Text(
                              enabled == 0
                                  ? '你的来源，由你选择'
                                  : '$enabled 个 JSON 来源已启用',
                              style: const TextStyle(
                                fontSize: 23,
                                fontWeight: FontWeight.w600,
                                height: 1.3,
                              ),
                            ),
                            const SizedBox(height: 8),
                            const Text(
                              '支持网络规则与独立 APK 插件\n首次使用没有预装来源',
                              style: TextStyle(fontSize: 14, height: 1.65),
                            ),
                            const SizedBox(height: 20),
                            FilledButton.icon(
                              onPressed: _busy ? null : _add,
                              icon: _busy
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.add_rounded),
                              label: Text(_busy ? '正在解析' : '添加来源'),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 20),
                      Row(
                        children: [
                          Expanded(
                            child: _LinkCard(
                              icon: Icons.android_rounded,
                              title: '插件市场',
                              subtitle: '发现漫画与小说插件',
                              onTap: () => context.push('/plugins/apk'),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: _LinkCard(
                              icon: Icons.inventory_2_outlined,
                              title: '插件仓库',
                              subtitle: apk.repositories.repositories.isEmpty
                                  ? '添加 ArcShelf 仓库'
                                  : '${apk.repositories.repositories.length} 个已添加',
                              onTap: () =>
                                  context.push('/plugins/repositories'),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 28),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'JSON 来源',
                              style: Theme.of(context).textTheme.titleLarge
                                  ?.copyWith(fontWeight: FontWeight.w600),
                            ),
                          ),
                          if (records.isNotEmpty)
                            PopupMenuButton<bool>(
                              tooltip: '批量管理当前筛选',
                              icon: const Icon(
                                Icons.playlist_add_check_rounded,
                              ),
                              enabled: !_busy,
                              itemBuilder: (_) => [
                                PopupMenuItem(
                                  value: true,
                                  child: Text('启用这 ${records.length} 个来源'),
                                ),
                                PopupMenuItem(
                                  value: false,
                                  child: Text('停用这 ${records.length} 个来源'),
                                ),
                              ],
                              onSelected: (enabled) async {
                                setState(() => _busy = true);
                                try {
                                  await store.setEnabledMany(
                                    records.map((r) => r.rule.id),
                                    enabled,
                                  );
                                } catch (error) {
                                  _error(error);
                                } finally {
                                  if (mounted) setState(() => _busy = false);
                                }
                              },
                            ),
                          if (store.records.isNotEmpty)
                            IconButton(
                              tooltip: '导出所有 JSON 来源',
                              onPressed: () async {
                                await Clipboard.setData(
                                  ClipboardData(text: store.exportJson()),
                                );
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text('来源 JSON 已复制'),
                                    ),
                                  );
                                }
                              },
                              icon: const Icon(Icons.ios_share_rounded),
                            ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (final filter in [
                              ('all', '全部'),
                              ('enabled', '已启用'),
                              ('comic', '漫画'),
                              ('novel', '小说'),
                            ])
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: ChoiceChip(
                                  label: Text(filter.$2),
                                  selected: _filter == filter.$1,
                                  onSelected: (_) =>
                                      setState(() => _filter = filter.$1),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      TextField(
                        controller: _queryController,
                        decoration: InputDecoration(
                          prefixIcon: const Icon(Icons.search_rounded),
                          hintText: '搜索名称、作者或域名',
                          suffixIcon: _query.isEmpty
                              ? null
                              : IconButton(
                                  tooltip: '清空筛选',
                                  icon: const Icon(Icons.close_rounded),
                                  onPressed: () {
                                    _queryController.clear();
                                    setState(() => _query = '');
                                  },
                                ),
                        ),
                        onChanged: (value) =>
                            setState(() => _query = value.trim().toLowerCase()),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        '显示 ${records.length} / ${store.records.length} 个来源',
                      ),
                      if (store.error != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 14),
                          child: Text(
                            store.error!,
                            style: TextStyle(color: cs.error),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              if (records.isEmpty)
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(24, 12, 24, 42),
                  sliver: SliverToBoxAdapter(
                    child: Column(
                      children: [
                        Icon(Icons.data_object_rounded, size: 44),
                        SizedBox(height: 16),
                        Text(
                          store.records.isEmpty ? '还没有添加来源' : '没有匹配的来源',
                          style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        SizedBox(height: 8),
                        Text(
                          store.records.isEmpty
                              ? '从网络链接、本地文件或剪贴板导入\n小说和漫画使用同一套阅读体验'
                              : '试试其他关键词，或切换上方筛选',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 14, height: 1.6),
                        ),
                      ],
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  sliver: SliverList.builder(
                    itemCount: records.length,
                    itemBuilder: (context, index) {
                      final record = records[index], rule = record.rule;
                      return Padding(
                        key: ValueKey(rule.id),
                        padding: const EdgeInsets.only(bottom: 10),
                        child: StudioPanel(
                          padding: EdgeInsets.zero,
                          child: ListTile(
                            contentPadding: const EdgeInsets.fromLTRB(
                              16,
                              8,
                              10,
                              8,
                            ),
                            leading: Container(
                              width: 46,
                              height: 46,
                              decoration: BoxDecoration(
                                color: cs.secondaryContainer,
                                borderRadius: BorderRadius.circular(15),
                              ),
                              child: Icon(
                                rule.type == 'comic'
                                    ? Icons.auto_stories_rounded
                                    : Icons.menu_book_rounded,
                                color: cs.onSecondaryContainer,
                              ),
                            ),
                            title: Text(
                              rule.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            subtitle: Text(
                              store.health[rule.id] ??
                                  '${rule.format} · ${rule.type == 'comic' ? '漫画' : '小说'}${rule.legacyHttp ? ' · HTTP' : ''}',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 13, height: 1.5),
                            ),
                            onTap: () => _details(record),
                            trailing: Switch(
                              value: record.enabled,
                              onChanged: (enabled) async {
                                try {
                                  await store.setEnabled(rule.id, enabled);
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
                ),
              const SliverToBoxAdapter(child: SizedBox(height: 24)),
            ],
          ),
        ),
      );
    },
  );
}

class _LinkCard extends StatelessWidget {
  const _LinkCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });
  final IconData icon;
  final String title, subtitle;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => StudioPanel(
    padding: EdgeInsets.zero,
    child: InkWell(
      borderRadius: BorderRadius.circular(24),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon),
            const SizedBox(height: 16),
            Text(
              title,
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16),
            ),
            const SizedBox(height: 4),
            Text(subtitle, style: const TextStyle(fontSize: 13)),
          ],
        ),
      ),
    ),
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
