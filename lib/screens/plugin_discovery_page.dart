import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/plugin_discovery.dart';
import '../stores/apk_plugin_store.dart';
import '../stores/json_plugin_store.dart';
import 'apk_plugin_market_page.dart';
import 'plugin_repositories_page.dart';

class PluginDiscoveryPage extends StatefulWidget {
  const PluginDiscoveryPage({
    super.key,
    this.client,
    this.apkStore,
    this.jsonStore,
  });
  final PluginDiscoveryClient? client;
  final ApkPluginStore? apkStore;
  final JsonPluginStore? jsonStore;
  @override
  State<PluginDiscoveryPage> createState() => _PluginDiscoveryPageState();
}

class _PluginDiscoveryPageState extends State<PluginDiscoveryPage> {
  late final client = widget.client ?? PluginDiscoveryClient();
  late final apk = widget.apkStore ?? ApkPluginStore.instance;
  late final json = widget.jsonStore ?? JsonPluginStore.instance;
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
    _scroll.addListener(() {
      if (_scroll.position.extentAfter < 450 &&
          _tab == 0 &&
          _hasMore &&
          !_loading) {
        _load();
      }
    });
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

  Widget _card(DiscoveredPlugin p) {
    final cs = Theme.of(context).colorScheme;
    final version = _installedVersion(p, apk, json);
    final label = version == null
        ? '查看'
        : version < p.versionCode
        ? '更新'
        : '已安装';
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(22),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _details(p),
          child: Padding(
            padding: const EdgeInsets.all(17),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _MarketIcon(bytes: p.icon, kind: p.kind),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            p.name,
                            style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            p.author,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: cs.onSurfaceVariant,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 13),
                Text(
                  p.summary,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(height: 1.55, color: cs.onSurfaceVariant),
                ),
                const SizedBox(height: 13),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _Tag(p.kind.toUpperCase()),
                    _Tag(_types(p)),
                    _Tag('v${p.versionName}'),
                    TextButton(
                      onPressed: () => _details(p),
                      child: Text(label),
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
            subtitle: Text('v${p.versionName}'),
            trailing: TextButton(
              onPressed: _manageApk,
              child: const Text('管理'),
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
    animation: Listenable.merge([apk, json]),
    builder: (context, _) {
      final cs = Theme.of(context).colorScheme;
      final entries = _entries
          .where(
            (p) =>
                (_type == '全部' ||
                    p.types.contains(_type == '漫画' ? 'comic' : 'novel')) &&
                (_format == '全部' || p.kind == _format.toLowerCase()),
          )
          .toList();
      return Scaffold(
        appBar: AppBar(
          title: const Text('插件市场'),
          actions: [
            IconButton(
              tooltip: '插件仓库',
              onPressed: _repositories,
              icon: const Icon(Icons.inventory_2_outlined),
            ),
            IconButton(
              tooltip: '刷新市场',
              onPressed: _loading ? null : _refresh,
              icon: const Icon(Icons.refresh_rounded),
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
                  const Text(
                    '为阅读增添可能',
                    style: TextStyle(
                      fontSize: 30,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -1,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '发现独立作者的漫画与小说插件',
                    style: TextStyle(color: cs.onSurfaceVariant, height: 1.6),
                  ),
                  const SizedBox(height: 24),
                  SegmentedButton<int>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: 0, label: Text('发现')),
                      ButtonSegment(value: 1, label: Text('已安装')),
                      ButtonSegment(value: 2, label: Text('开发者')),
                    ],
                    selected: {_tab},
                    onSelectionChanged: (value) =>
                        setState(() => _tab = value.first),
                  ),
                  const SizedBox(height: 24),
                  if (_tab == 0) ...[
                    TextField(
                      controller: _search,
                      textInputAction: TextInputAction.search,
                      onSubmitted: (_) {
                        _query = _search.text.trim();
                        _load(reset: true);
                      },
                      decoration: InputDecoration(
                        hintText: '搜索插件、作者或关键词',
                        prefixIcon: const Icon(Icons.search_rounded),
                        suffixIcon: IconButton(
                          tooltip: '搜索',
                          icon: const Icon(Icons.arrow_forward_rounded),
                          onPressed: () {
                            FocusScope.of(context).unfocus();
                            _query = _search.text.trim();
                            _load(reset: true);
                          },
                        ),
                        filled: true,
                        fillColor: cs.surfaceContainerLow,
                        border: OutlineInputBorder(
                          borderSide: BorderSide.none,
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        for (final type in ['全部', '漫画', '小说'])
                          ChoiceChip(
                            label: Text(type),
                            selected: _type == type,
                            onSelected: (_) => setState(() => _type = type),
                          ),
                        DropdownButton<String>(
                          value: _format,
                          underline: const SizedBox.shrink(),
                          items: [
                            for (final f in ['全部', 'APK', 'JSON'])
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
                    const SizedBox(height: 18),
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
                    _installed()
                  else ...[
                    const Text(
                      '写一个插件，分享你的发现',
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 14),
                    const Text(
                      '在自己的 GitHub 仓库发布 APK 或 JSON，填写展示资料并添加 arcshelf-plugin 标签。市场会自动发现，无需向 ArcShelf 投稿。',
                      style: TextStyle(height: 1.8),
                    ),
                    const SizedBox(height: 20),
                    FilledButton.icon(
                      onPressed: () => _open(context, pluginDiscoveryGuide),
                      icon: const Icon(Icons.code_rounded),
                      label: const Text('查看发布指南与模板'),
                    ),
                    const SizedBox(height: 14),
                    const Text(
                      '作者保管自己的签名。资料和插件由作者维护，市场收录不代表人工审核。',
                      style: TextStyle(height: 1.7),
                    ),
                  ],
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
  });
  final DiscoveredPlugin plugin;
  final PluginDiscoveryClient client;
  final ApkPluginStore apkStore;
  final JsonPluginStore jsonStore;
  @override
  State<PluginDiscoveryDetailPage> createState() =>
      _PluginDiscoveryDetailPageState();
}

class _PluginDiscoveryDetailPageState extends State<PluginDiscoveryDetailPage> {
  bool _busy = false;
  String? _error;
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
      if (p.kind == 'apk') {
        await _apk();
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
    final descriptor = await store.repositories.prepare(p.repositoryUrl);
    final preview = await store.repositories.inspect(descriptor);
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
    if (store.repositories.byId(descriptor.id) == null) {
      await store.repositories.add(descriptor);
    } else {
      await store.repositories.refresh();
    }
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
    animation: Listenable.merge([widget.apkStore, widget.jsonStore]),
    builder: (context, _) {
      final cs = Theme.of(context).colorScheme;
      final installed = _installedVersion(p, widget.apkStore, widget.jsonStore);
      final compatible = p.minHostBuild <= widget.apkStore.clientBuild;
      final progress = widget.apkStore.progress[p.package];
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
                    const _Tag('作者自主发布'),
                    if (installed != null) const _Tag('已安装'),
                  ],
                ),
                const SizedBox(height: 24),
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
                        ? '需升级 ArcShelf'
                        : _busy
                        ? '正在处理'
                        : installed == null
                        ? '下载安装'
                        : installed < p.versionCode
                        ? '更新插件'
                        : '重新安装',
                  ),
                ),
                if (progress != null) ...[
                  const SizedBox(height: 12),
                  LinearProgressIndicator(value: progress),
                  TextButton(
                    onPressed: () => widget.apkStore.cancelDownload(p.package),
                    child: const Text('取消下载'),
                  ),
                ],
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 14),
                    child: Text(_error!, style: TextStyle(color: cs.error)),
                  ),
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
) {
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

String _types(DiscoveredPlugin p) =>
    p.types.map((v) => v == 'comic' ? '漫画' : '小说').join(' · ');
String _errorText(Object e) => e is FormatException
    ? e.message
    : e.toString().replaceFirst('Bad state: ', '');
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
        kind == 'apk' ? Icons.extension_rounded : Icons.data_object_rounded,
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
