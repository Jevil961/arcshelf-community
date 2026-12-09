import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../stores/feature_plugin_store.dart';
import 'feature_plugins_page.dart';

import 'package:url_launcher/url_launcher.dart';

import '../services/plugin_discovery.dart';
import '../services/plugin_feedback.dart';
import '../widgets/plugin_use_actions.dart';
import '../widgets/plugin_layout.dart';
import '../models/interface_theme.dart';
import '../stores/apk_plugin_store.dart';
import '../stores/json_plugin_store.dart';
import '../stores/theme_extension_store.dart';
import 'theme_extensions_page.dart';
import 'apk_plugin_market_page.dart';
import 'plugin_repositories_page.dart';

class PluginDiscoveryPage extends StatefulWidget {
  const PluginDiscoveryPage({
    super.key,
    this.client,
    this.apkStore,
    this.jsonStore,
    this.themeStore,
    this.initialTab = 0,
  });
  final PluginDiscoveryClient? client;
  final ApkPluginStore? apkStore;
  final JsonPluginStore? jsonStore;
  final ThemeExtensionStore? themeStore;
  final int initialTab;
  @override
  State<PluginDiscoveryPage> createState() => _PluginDiscoveryPageState();
}

class _PluginDiscoveryPageState extends State<PluginDiscoveryPage> {
  late final client = widget.client ?? PluginDiscoveryClient();
  late final apk = widget.apkStore ?? ApkPluginStore.instance;
  late final json = widget.jsonStore ?? JsonPluginStore.instance;
  late final themes = widget.themeStore ?? ThemeExtensionStore.instance;
  final _scroll = ScrollController();
  final _search = TextEditingController();
  final _entries = <DiscoveredPlugin>[];
  String _sort = 'updated', _type = '全部', _format = '全部', _query = '';
  String? _error, _notice;
  var _tab = 0, _page = 0, _request = 0;
  var _loading = false, _hasMore = false;

  @override
  void initState() {
    super.initState();
    _tab = widget.initialTab == 1 ? 1 : 0;
    _scroll.addListener(() {
      if (_scroll.position.extentAfter < 450 &&
          _tab == 0 &&
          _hasMore &&
          !_loading) {
        _load();
      }
    });
    themes.start();
    _load(reset: true);
  }

  @override
  void dispose() {
    _request++;
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load({bool reset = false, bool force = false}) async {
    if (_loading && !reset) return;
    final request = ++_request;
    final page = reset ? 1 : _page + 1;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await client.discover(
        page: page,
        sort: _sort,
        force: force,
        query: _query,
      );
      if (!mounted || request != _request) return;
      setState(() {
        if (reset) _entries.clear();
        final ids = _entries.map((p) => p.identity).toSet();
        _entries.addAll(result.plugins.where((p) => ids.add(p.identity)));
        _page = page;
        _hasMore = result.hasMore;
        _notice = [
          if (result.stale) '当前显示缓存资料，安装时会重新验证文件',
          if (result.incomplete) 'GitHub 本次返回了部分结果，可稍后刷新',
          if (result.skipped > 0) '已略过 ${result.skipped} 个暂不可用或资料不兼容的仓库',
        ].join('。');
      });
    } catch (e) {
      if (mounted && request == _request) {
        setState(() => _error = _errorText(e));
      }
    } finally {
      if (mounted && request == _request) setState(() => _loading = false);
    }
  }

  Future<void> _refresh() async {
    await _load(reset: true, force: true);
    await apk.refresh();
  }

  void _details(DiscoveredPlugin p) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => PluginDiscoveryDetailPage(
        plugin: p,
        client: client,
        apkStore: apk,
        jsonStore: json,
        themeStore: themes,
      ),
    ),
  );
  void _manageApk() => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => ApkPluginMarketPage(store: apk, initialTab: 1),
    ),
  );
  void _repositories() => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => PluginRepositoriesPage(store: apk.repositories),
    ),
  );

  Future<void> _developer() => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (sheet) => SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('开发与发布', style: Theme.of(sheet).textTheme.titleLarge),
          const SizedBox(height: 12),
          const Text(
            '在自己的 GitHub 仓库发布来源 APK、JSON 书源／图源或主题，并添加 arcshelf-plugin 标签。市场按作者资料发现插件，无需集中投稿。',
          ),
          const SizedBox(height: 18),
          FilledButton.icon(
            onPressed: () => _open(sheet, pluginDiscoveryGuide),
            icon: const Icon(Icons.code_rounded),
            label: const Text('查看开发与发布指南'),
          ),
          const SizedBox(height: 14),
          const Text('作者保管自己的签名并维护插件。市场收录不代表人工审核。'),
        ],
      ),
    ),
  );

  Widget _card(DiscoveredPlugin p) {
    final cs = Theme.of(context).colorScheme;
    final version = _installedVersion(p, apk, json, themes);
    final label = version == null
        ? '查看'
        : version < p.versionCode
        ? '更新'
        : '已安装';
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: cs.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(
            InterfaceTheme.of(context).radius,
          ),
          side: BorderSide(color: cs.outlineVariant.withValues(alpha: .15)),
        ),
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 5,
          ),
          leading: _MarketIcon(bytes: p.icon, kind: p.kind, size: 44),
          title: Text(
            p.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
          ),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${_types(p)} · ${p.author} · ${p.versionName}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
              ),
              Text(
                p.summary,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
              ),
            ],
          ),
          trailing: TextButton(
            onPressed: () => _details(p),
            child: Text(label),
          ),
          onTap: () => _details(p),
        ),
      ),
    );
  }

  Widget _installed() {
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.android_rounded),
          title: const Text('APK 插件'),
          subtitle: const Text('启用、更新、本地导入与卸载'),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: _manageApk,
        ),
        for (final p in apk.installed)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: _MarketIcon(bytes: p.icon, kind: 'apk', size: 40),
            title: Text(p.descriptor.name),
            subtitle: Text(
              'v${p.versionName} · ${apk.usable(p) ? '已启用' : '待启用'}',
            ),
            trailing: PluginUseButton(store: apk, plugin: p, compact: true),
            onTap: _manageApk,
          ),
        const Divider(height: 36),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.palette_outlined),
          title: const Text('主题与阅读外观'),
          subtitle: Text('${themes.records.length} 个主题 · 预览、启用与移除'),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => ThemeExtensionsPage(store: themes),
            ),
          ),
        ),
        const Divider(height: 36),
        const Text(
          'JSON 来源',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        if (json.records.isEmpty)
          Text('安装后可在这里管理', style: TextStyle(color: cs.onSurfaceVariant)),
        for (final record in json.records)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(record.rule.name),
            subtitle: Text(
              record.marketId.isEmpty
                  ? '手动导入'
                  : '作者仓库 · v${record.marketVersion}',
            ),
            trailing: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Switch.adaptive(
                  value: record.enabled,
                  onChanged: record.rule.compatible
                      ? (value) => _jsonAction(
                          () => json.setEnabled(record.rule.id, value),
                        )
                      : null,
                ),
                IconButton(
                  tooltip: '移除来源',
                  icon: const Icon(Icons.delete_outline_rounded),
                  onPressed: () => _removeJson(record),
                ),
              ],
            ),
          ),
        const SizedBox(height: 16),
        Text(
          '停用或卸载保留已下载的图书与阅读进度',
          style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
        ),
      ],
    );
  }

  Future<void> _jsonAction(Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(_errorText(e))));
      }
    }
  }

  Future<void> _removeJson(JsonPluginRecord record) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text('移除 ${record.rule.name}？'),
        content: const Text('已下载图书与阅读进度会保留'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('移除'),
          ),
        ],
      ),
    );
    if (yes == true) await _jsonAction(() => json.remove(record.rule.id));
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: Listenable.merge([
      apk,
      json,
      themes,
      FeaturePluginStore.instance,
    ]),
    builder: (context, _) {
      final cs = Theme.of(context).colorScheme;
      final entries = _entries
          .where(
            (p) =>
                (_type == '全部' ||
                    (_type == '功能'
                        ? p.kind == 'feature'
                        : _type == '主题'
                        ? p.kind == 'theme'
                        : p.types.contains(
                            _type == '漫画' ? 'comic' : 'novel',
                          ))) &&
                (_format == '全部' ||
                    p.kind ==
                        (_format == '功能'
                            ? 'feature'
                            : _format == '主题'
                            ? 'theme'
                            : _format.toLowerCase())),
          )
          .toList();
      return Scaffold(
        appBar: AppBar(
          title: const Text('插件市场'),
          actions: [
            IconButton(
              tooltip: '刷新市场',
              onPressed: _loading ? null : _refresh,
              icon: const Icon(Icons.refresh_rounded),
            ),
            PopupMenuButton<String>(
              tooltip: '更多',
              onSelected: (value) {
                if (value == 'repositories') _repositories();
                if (value == 'developer') _developer();
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'repositories', child: Text('插件仓库')),
                PopupMenuItem(value: 'developer', child: Text('开发与发布')),
              ],
            ),
          ],
        ),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: RefreshIndicator(
              onRefresh: _refresh,
              child: ListView(
                controller: _scroll,
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 40),
                children: [
                  SegmentedButton<int>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: 0, label: Text('发现')),
                      ButtonSegment(value: 1, label: Text('已安装')),
                    ],
                    selected: {_tab},
                    onSelectionChanged: (value) =>
                        setState(() => _tab = value.first),
                  ),
                  const SizedBox(height: 16),
                  if (_tab == 0) ...[
                    TextField(
                      controller: _search,
                      textInputAction: TextInputAction.search,
                      onSubmitted: (_) {
                        _query = _search.text.trim();
                        _load(reset: true);
                      },
                      style: const TextStyle(fontSize: 14),
                      decoration: pluginSearchDecoration(
                        context,
                        hint: '搜索插件、作者或关键词',
                        suffix: IconButton(
                          tooltip: '搜索',
                          icon: const Icon(
                            Icons.arrow_forward_rounded,
                            size: 20,
                          ),
                          onPressed: () {
                            FocusScope.of(context).unfocus();
                            _query = _search.text.trim();
                            _load(reset: true);
                          },
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        for (final type in ['全部', '漫画', '小说', '主题', '功能'])
                          PluginFilterChip(
                            label: type,
                            selected: _type == type,
                            onSelected: () => setState(() => _type = type),
                          ),
                        DropdownButton<String>(
                          value: _format,
                          underline: const SizedBox.shrink(),
                          items: [
                            for (final f in ['全部', 'APK', 'JSON', '主题', '功能'])
                              DropdownMenuItem(
                                value: f,
                                child: Text(f == '全部' ? '所有格式' : f),
                              ),
                          ],
                          onChanged: (value) =>
                              setState(() => _format = value!),
                        ),
                        DropdownButton<String>(
                          value: _sort,
                          underline: const SizedBox.shrink(),
                          items: const [
                            DropdownMenuItem(
                              value: 'updated',
                              child: Text('最近更新'),
                            ),
                            DropdownMenuItem(
                              value: 'stars',
                              child: Text('最多关注'),
                            ),
                          ],
                          onChanged: (value) {
                            _sort = value!;
                            _load(reset: true);
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      '作者自主发布 · 用户按需安装',
                      style: TextStyle(
                        fontSize: 12,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 10),
                    if (_error != null) ...[
                      Text(_error!, style: TextStyle(color: cs.error)),
                      TextButton(
                        onPressed: () => _load(reset: _page == 0, force: true),
                        child: const Text('重试'),
                      ),
                    ],
                    if (_notice?.isNotEmpty == true)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 16),
                        child: Text(
                          _notice!,
                          style: TextStyle(
                            fontSize: 12,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ),
                    for (final p in entries) _card(p),
                    if (_loading)
                      const Padding(
                        padding: EdgeInsets.all(24),
                        child: Center(child: CircularProgressIndicator()),
                      ),
                    if (!_loading && entries.isEmpty && _error == null)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 28),
                        child: Column(
                          children: [
                            Icon(
                              Icons.explore_outlined,
                              size: 42,
                              color: cs.onSurfaceVariant,
                            ),
                            const SizedBox(height: 14),
                            const Text('暂未发现匹配的插件'),
                            const SizedBox(height: 8),
                            const Text('可以更换筛选条件，或手动添加作者仓库'),
                            TextButton(
                              onPressed: _repositories,
                              child: const Text('添加仓库'),
                            ),
                          ],
                        ),
                      ),
                    if (_hasMore && !_loading)
                      TextButton(onPressed: _load, child: const Text('加载更多')),
                    OutlinedButton.icon(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => ApkPluginMarketPage(store: apk),
                        ),
                      ),
                      icon: const Icon(Icons.bookmarks_outlined),
                      label: const Text('浏览已添加的仓库'),
                    ),
                  ] else if (_tab == 1)
                    _installed(),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

class PluginDiscoveryDetailPage extends StatefulWidget {
  const PluginDiscoveryDetailPage({
    super.key,
    required this.plugin,
    required this.client,
    required this.apkStore,
    required this.jsonStore,
    this.themeStore,
  });
  final DiscoveredPlugin plugin;
  final PluginDiscoveryClient client;
  final ApkPluginStore apkStore;
  final JsonPluginStore jsonStore;
  final ThemeExtensionStore? themeStore;
  @override
  State<PluginDiscoveryDetailPage> createState() =>
      _PluginDiscoveryDetailPageState();
}

class _PluginDiscoveryDetailPageState extends State<PluginDiscoveryDetailPage> {
  bool _busy = false;
  String? _error;
  late final themes = widget.themeStore ?? ThemeExtensionStore.instance;
  late final _shots = {
    for (final url in widget.plugin.screenshots)
      url: widget.client.screenshot(widget.plugin, url),
  };
  DiscoveredPlugin get p => widget.plugin;

  Future<void> _install() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (p.kind == 'feature') {
        final store = FeaturePluginStore.instance;
        final plugin = await store.download(
          id: p.identity,
          url: p.downloadUrl,
          hash: p.fileHash,
          size: p.fileSize,
          package: p.package,
          certificate: p.json['certificate_sha256'] as String,
          version: p.versionCode,
        );
        if (mounted) await confirmFeatureInstall(context, plugin);
      } else if (p.kind == 'apk') {
        await _apk();
      } else if (p.kind == 'theme') {
        await _theme();
      } else {
        await _json();
      }
    } catch (e) {
      if (mounted) setState(() => _error = _errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _apk() async {
    final store = widget.apkStore;
    final descriptor = await store.repositories.prepare(
      p.repositoryUrl,
      preferCached: true,
    );
    var preview = await store.repositories.inspect(
      descriptor,
      preferCached: true,
    );
    if (!preview.plugins.any(
      (v) =>
          v.package == p.package &&
          v.versionCode == p.versionCode &&
          v.versionName == p.versionName,
    )) {
      preview = await store.repositories.inspect(descriptor);
    }
    final candidate = preview.plugins
        .where((v) => v.package == p.package)
        .firstOrNull;
    if (candidate == null ||
        candidate.status != 'ready' ||
        candidate.versionCode != p.versionCode ||
        candidate.versionName != p.versionName ||
        candidate.descriptor.minHostBuild > store.clientBuild) {
      throw const FormatException('作者仓库的版本或兼容信息已变化，请刷新市场');
    }
    if (!mounted) return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text('安装 ${p.name}？'),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '发布仓库 ${p.project.fullName}\n作者 ${candidate.descriptor.author}\n版本 ${candidate.versionName}',
              ),
              const SizedBox(height: 14),
              const Text('插件由作者自主发布。确认后添加该作者仓库，以便检查后续更新。'),
              const SizedBox(height: 14),
              SelectableText(
                '仓库公钥指纹\n${descriptor.fingerprint}\n\nAPK 作者证书\n${candidate.certificate}',
                style: Theme.of(dialog).textTheme.bodySmall,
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
            child: const Text('下载并安装'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    await store.repositories.acceptPreview(descriptor, preview);
    final repo = store.repositories.byId(descriptor.id);
    if (repo?.ready != true) throw const FormatException('此作者仓库已停用，请在仓库管理中启用');
    final entry = store.repositories.fromRepository(descriptor.id, p.package);
    if (entry == null ||
        entry.sha256 != candidate.sha256 ||
        entry.certificate != candidate.certificate ||
        entry.versionCode != candidate.versionCode) {
      throw const FormatException('插件在确认后发生变化，请重新查看');
    }
    await store.installFromMarket(entry);
    if (mounted)
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('完成系统安装后，点击「打开漫画」或「打开小说」即可阅读')),
      );
  }

  Future<void> _theme() async {
    final bytes = await widget.client.uiPackageBytes(p);
    final packaged = bytes.length > 1 && bytes[0] == 0x50 && bytes[1] == 0x4b;
    final text = packaged ? null : utf8.decode(bytes);
    final theme = packaged
        ? await themes.previewPackage(bytes)
        : await themes.previewDocument(text!);
    if (theme.id != p.id ||
        theme.versionCode != p.versionCode ||
        theme.versionName != p.versionName ||
        theme.minHostBuild != p.minHostBuild ||
        theme.name != p.name ||
        theme.author != p.author ||
        theme.license != p.license ||
        theme.hasReader != p.capabilities.contains('reader_theme') ||
        (theme.interface != null) !=
            p.capabilities.contains('interface_layout')) {
      throw const FormatException('主题文件与市场资料不一致，请刷新市场');
    }
    if (!mounted) return;
    final yes = await showThemeExtensionPreview(
      context,
      theme,
      actionLabel: '安装主题',
    );
    if (yes != true) return;
    if (packaged) {
      await themes.installPackage(
        bytes,
        publisher: p.identity,
        expectedHash: p.fileHash,
        expectedId: p.id,
        expectedVersion: p.versionCode,
        expectedMinBuild: p.minHostBuild,
      );
    } else {
      await themes.install(
        text!,
        publisher: p.identity,
        expectedHash: p.fileHash,
        expectedId: p.id,
        expectedVersion: p.versionCode,
        expectedMinBuild: p.minHostBuild,
      );
    }
    if (mounted)
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('主题已安装，在主题管理中启用即可应用')));
  }

  Future<void> _json() async {
    final store = widget.jsonStore;
    final text = await widget.client.jsonText(p);
    final candidates = await store.inspectText(text);
    final selected = <int>{};
    bool available(int index) {
      final candidate = candidates[index];
      final current = store.records
          .where((r) => r.rule.id == candidate.source?.id)
          .firstOrNull;
      return candidate.compatible &&
          (current == null || current.marketId == p.identity);
    }

    for (var i = 0; i < candidates.length; i++) {
      if (available(i)) selected.add(i);
    }
    if (!mounted) return;
    final chosen = await showDialog<List<int>>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (dialog, update) => AlertDialog(
          title: const Text('选择要导入的来源'),
          content: SizedBox(
            width: 480,
            height: 380,
            child: Column(
              children: [
                Text(
                  '来自 ${p.project.fullName}，文件完整性已验证。请按需选择，无法兼容或标识冲突的来源不会覆盖已有配置。',
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: ListView.builder(
                    itemCount: candidates.length,
                    itemBuilder: (_, i) {
                      final c = candidates[i];
                      return CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(c.name),
                        subtitle: !available(i)
                            ? Text(c.compatible ? '来源标识与已安装插件冲突' : c.notice)
                            : null,
                        value: selected.contains(i),
                        onChanged: available(i)
                            ? (yes) => update(() {
                                if (yes == true) {
                                  selected.add(i);
                                } else {
                                  selected.remove(i);
                                }
                              })
                            : null,
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: selected.isEmpty
                  ? null
                  : () => Navigator.pop(dialog, selected.toList()),
              child: Text('导入 ${selected.length} 个来源'),
            ),
          ],
        ),
      ),
    );
    if (chosen == null || !mounted) return;
    await store.installMarket(
      chosen.map((i) => candidates[i].source!).toList(),
      origin: p.downloadUrl,
      marketId: p.identity,
      marketVersion: p.versionCode,
      marketHash: p.fileHash,
    );
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('插件已导入')));
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: Listenable.merge([
      widget.apkStore,
      widget.jsonStore,
      themes,
      FeaturePluginStore.instance,
    ]),
    builder: (context, _) {
      final cs = Theme.of(context).colorScheme;
      final installed = _installedVersion(
        p,
        widget.apkStore,
        widget.jsonStore,
        themes,
      );
      final platformCompatible = p.platforms.contains(
        defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android',
      );
      final compatible =
          platformCompatible &&
          p.minHostBuild <=
              (p.kind == 'theme'
                  ? themes.clientBuild
                  : widget.apkStore.clientBuild);
      final progress = p.kind == 'feature'
          ? FeaturePluginStore.instance.downloads[p.identity]
          : widget.apkStore.progress[p.package];
      final installedApk = p.kind == 'apk'
          ? widget.apkStore.installed
                .where((v) => v.package == p.package)
                .firstOrNull
          : null;
      final canOpen = installedApk != null;
      return Scaffold(
        appBar: AppBar(title: const Text('插件详情')),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(24, 14, 24, 40),
              children: [
                _MarketIcon(bytes: p.icon, kind: p.kind, size: 82),
                const SizedBox(height: 22),
                Text(
                  p.name,
                  style: const TextStyle(
                    fontSize: 30,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -.8,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  p.summary,
                  style: TextStyle(height: 1.6, color: cs.onSurfaceVariant),
                ),
                const SizedBox(height: 18),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _Tag(p.kind.toUpperCase()),
                    _Tag(_types(p)),
                    _Tag('v${p.versionName}'),
                    _Tag(
                      p.platforms
                          .map((v) => v == 'ios' ? 'iOS' : 'Android')
                          .join(' / '),
                    ),
                    const _Tag('作者自主发布'),
                    if (installed != null) const _Tag('已安装'),
                  ],
                ),
                const SizedBox(height: 24),
                if (p.kind == 'feature' && installed != null) ...[
                  FilledButton.tonalIcon(
                    onPressed: () => context.push('/features'),
                    icon: const Icon(Icons.extension_outlined),
                    label: const Text('打开功能扩展'),
                  ),
                  const SizedBox(height: 12),
                ],
                if (installedApk != null) ...[
                  PluginUseButton(store: widget.apkStore, plugin: installedApk),
                  const SizedBox(height: 10),
                  Text(
                    '已安装 v${installedApk.versionName} · ${widget.apkStore.usable(installedApk) ? '已启用' : '首次使用需启用'}',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
                  ),
                  const SizedBox(height: 8),
                ],
                if (!canOpen)
                  FilledButton.icon(
                    onPressed: _busy || !compatible ? null : _install,
                    icon: _busy
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.download_rounded),
                    label: Text(
                      !compatible
                          ? (platformCompatible ? '需升级 ArcShelf' : '不支持当前平台')
                          : _busy
                          ? '正在处理'
                          : installed == null
                          ? '下载安装'
                          : installed < p.versionCode
                          ? '更新插件'
                          : '重新安装',
                    ),
                  ),
                if (canOpen)
                  OutlinedButton.icon(
                    onPressed: _busy || !compatible ? null : _install,
                    icon: _busy
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.system_update_alt_rounded),
                    label: Text(
                      _busy
                          ? '正在准备更新'
                          : installed! < p.versionCode
                          ? '更新至 v${p.versionName}'
                          : '重新安装 v${p.versionName}',
                    ),
                  ),
                if (p.kind == 'theme' && installed != null)
                  TextButton.icon(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => ThemeExtensionsPage(store: themes),
                      ),
                    ),
                    icon: const Icon(Icons.palette_outlined),
                    label: const Text('管理与启用主题'),
                  ),
                if (progress != null) ...[
                  const SizedBox(height: 12),
                  LinearProgressIndicator(value: progress),
                  TextButton(
                    onPressed: () => p.kind == 'feature'
                        ? FeaturePluginStore.instance.cancelDownload(p.identity)
                        : widget.apkStore.cancelDownload(p.package),
                    child: const Text('取消下载'),
                  ),
                ],
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 14),
                    child: Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: cs.errorContainer.withValues(alpha: .4),
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _error!,
                            style: TextStyle(
                              color: cs.onErrorContainer,
                              height: 1.5,
                            ),
                          ),
                          if (installedApk != null)
                            const Padding(
                              padding: EdgeInsets.only(top: 8),
                              child: Text(
                                '更新未完成，已安装的插件没有被移除。可点击上方入口启用或继续使用。',
                                style: TextStyle(fontSize: 13, height: 1.5),
                              ),
                            ),
                          TextButton.icon(
                            onPressed: _busy ? null : _install,
                            icon: const Icon(Icons.refresh_rounded),
                            label: const Text('重试下载'),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (p.kind == 'apk') ...[
                  const SizedBox(height: 20),
                  Container(
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: const Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '装好后，直接在这里阅读',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 16,
                          ),
                        ),
                        SizedBox(height: 10),
                        Text(
                          '1  完成 Android 系统安装\n2  回到本页，点击启用并打开\n3  在发现页浏览，或搜索想看的作品',
                          style: TextStyle(height: 1.8, fontSize: 14),
                        ),
                        SizedBox(height: 8),
                        Text(
                          '无需另外打开插件 APP。启用后，漫画和小说仍使用 ArcShelf 的书库、收藏与阅读器。',
                          style: TextStyle(height: 1.6, fontSize: 13),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 22),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    TextButton.icon(
                      onPressed: () => _open(context, p.project.homepage),
                      icon: const Icon(Icons.open_in_new_rounded),
                      label: const Text('作者仓库'),
                    ),
                    TextButton.icon(
                      onPressed: () =>
                          _open(context, '${p.project.homepage}/releases'),
                      icon: const Icon(Icons.history_rounded),
                      label: const Text('更新记录'),
                    ),
                  ],
                ),
                const Divider(height: 32),
                const Text(
                  '关于插件',
                  style: TextStyle(fontSize: 21, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 12),
                SelectableText(
                  p.description,
                  style: const TextStyle(height: 1.8),
                ),
                if (_shots.isNotEmpty) ...[
                  const SizedBox(height: 24),
                  SizedBox(
                    height: 270,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: [
                        for (final shot in _shots.values)
                          Padding(
                            padding: const EdgeInsets.only(right: 12),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(18),
                              child: SizedBox(
                                width: 180,
                                child: FutureBuilder<Uint8List>(
                                  future: shot,
                                  builder: (context, state) => state.hasData
                                      ? Image.memory(
                                          state.data!,
                                          fit: BoxFit.contain,
                                          cacheWidth: 720,
                                          errorBuilder: (_, _, _) =>
                                              const Center(
                                                child: Text('截图无法显示'),
                                              ),
                                        )
                                      : Center(
                                          child: state.hasError
                                              ? const Text('截图暂不可用')
                                              : const CircularProgressIndicator(),
                                        ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 26),
                const Text(
                  '发布信息',
                  style: TextStyle(fontSize: 21, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 12),
                SelectableText(
                  '作者  ${p.author}\n仓库  ${p.project.fullName}\n许可  ${p.license}\n最低主程序  build ${p.minHostBuild}',
                  style: TextStyle(height: 1.9, color: cs.onSurfaceVariant),
                ),
                const SizedBox(height: 18),
                Text(
                  '插件资料由作者提供。安装前会检查文件与兼容性，市场发现不代表人工审核。',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.7,
                    color: cs.onSurfaceVariant,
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

int? _installedVersion(
  DiscoveredPlugin p,
  ApkPluginStore apk,
  JsonPluginStore json,
  ThemeExtensionStore themes,
) {
  if (p.kind == 'feature')
    return FeaturePluginStore.instance.find(p.package)?.version;
  if (p.kind == 'theme') {
    final record = themes.find(p.id);
    return record?.publisher == p.identity ? record?.theme.versionCode : null;
  }
  if (p.kind == 'apk') {
    return apk.installed
        .where((v) => v.package == p.package)
        .firstOrNull
        ?.versionCode;
  }
  final versions = json.records
      .where((r) => r.marketId == p.identity)
      .map((r) => r.marketVersion);
  return versions.isEmpty ? null : versions.reduce((a, b) => a > b ? a : b);
}

String _types(DiscoveredPlugin p) => p.kind == 'feature'
    ? '功能工具'
    : p.kind == 'theme'
    ? '主题外观'
    : p.types.map((v) => v == 'comic' ? '漫画' : '小说').join(' · ');
String _errorText(Object e) => pluginErrorText(e);
Future<void> _open(BuildContext context, String url) async {
  if (!await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication) &&
      context.mounted) {
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('暂时无法打开链接')));
  }
}

class _Tag extends StatelessWidget {
  const _Tag(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(9),
    ),
    child: Text(text, style: const TextStyle(fontSize: 11)),
  );
}

class _MarketIcon extends StatelessWidget {
  const _MarketIcon({this.bytes, required this.kind, this.size = 54});
  final Uint8List? bytes;
  final String kind;
  final double size;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final fallback = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [cs.primaryContainer, cs.secondaryContainer],
        ),
        borderRadius: BorderRadius.circular(size * .25),
      ),
      child: Icon(
        kind == 'theme'
            ? Icons.palette_rounded
            : kind == 'apk'
            ? Icons.extension_rounded
            : Icons.data_object_rounded,
        size: size * .48,
        color: cs.onPrimaryContainer,
      ),
    );
    return Align(
      alignment: Alignment.centerLeft,
      widthFactor: 1,
      child: bytes == null
          ? fallback
          : ClipRRect(
              borderRadius: BorderRadius.circular(size * .25),
              child: Image.memory(
                bytes!,
                width: size,
                height: size,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => fallback,
              ),
            ),
    );
  }
}
