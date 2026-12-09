import '../widgets/design_ui.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/apk_plugin_manifest.dart';
import '../services/plugin_feedback.dart';
import '../widgets/plugin_use_actions.dart';
import '../stores/apk_plugin_store.dart';
import '../widgets/studio_ui.dart';
import '../widgets/apk_plugin_icon.dart';
import 'plugin_repositories_page.dart';

class ApkPluginMarketPage extends StatefulWidget {
  const ApkPluginMarketPage({super.key, this.store, this.initialTab = 0});
  final int initialTab;
  final ApkPluginStore? store;
  @override
  State<ApkPluginMarketPage> createState() => _ApkPluginMarketPageState();
}

class _ApkPluginMarketPageState extends State<ApkPluginMarketPage> {
  ApkPluginStore get store => widget.store ?? ApkPluginStore.instance;
  String _type = '全部';
  String _query = '';
  late int _tab;

  @override
  void initState() {
    super.initState();
    _tab = widget.initialTab;
  }

  final _busy = <String>{};
  final _detailChanges = ValueNotifier(0);

  @override
  void dispose() {
    _detailChanges.dispose();
    super.dispose();
  }

  void _message(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> _action(String id, Future<void> Function() action) async {
    if (!_busy.add(id)) return;
    setState(() {});
    _detailChanges.value++;
    try {
      await action();
    } on PlatformException catch (e) {
      _message(e.message ?? '插件操作失败');
    } catch (e) {
      _message(pluginErrorText(e));
    } finally {
      _busy.remove(id);
      if (mounted) {
        setState(() {});
        _detailChanges.value++;
      }
    }
  }

  bool _matches(ApkPluginDescriptor d) =>
      (_type == '全部' ||
          d.sources.any(
            (s) => s['content_type'] == (_type == '漫画' ? 'comic' : 'novel'),
          )) &&
      '${d.name} ${d.author} ${d.package}'.toLowerCase().contains(
        _query.toLowerCase(),
      );

  Future<bool> _confirmTrust(InstalledApkPlugin plugin) async {
    return await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: Text('信任 ${plugin.descriptor.name}？'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '这是本地导入的 APK 插件。确认作者后再启用；插件能够联网并处理向它提交的搜索词、书籍和章节编号。',
                  ),
                  const SizedBox(height: 12),
                  const Text('ArcShelf 不会向插件传递登录凭据、书库文件或阅读记录。'),
                  const SizedBox(height: 12),
                  const Text('支持作者自行签名，无需官方证书。使用 MT 等工具签名时，请保留同一作者证书用于后续升级。'),
                  const SizedBox(height: 16),
                  SelectableText(
                    '${plugin.package}\n${plugin.versionName} (${plugin.versionCode})\n作者：${plugin.descriptor.author}\n\n证书 SHA-256\n${plugin.certificate}',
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
                child: const Text('信任作者'),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _import() => _action('import', () async {
    final plugin = await store.pick();
    if (plugin == null || !mounted || !await _confirmTrust(plugin)) return;
    await store.trustLocal(plugin);
    await store.installFile(plugin);
  });
  Future<void> _resources() async {
    final uri = Uri.parse(
      'https://github.com/Jevil961/arcshelf-extensions/tree/main/sdk',
    );
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      _message('无法打开开发包下载');
    }
  }

  void _repositories() => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => PluginRepositoriesPage(store: store.repositories),
    ),
  );

  InstalledApkPlugin? _installed(String package) {
    for (final item in store.installed) {
      if (item.package == package) return item;
    }
    return null;
  }

  String _size(int bytes) => bytes < 1024 * 1024
      ? '${(bytes / 1024).ceil()} KB'
      : '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  String _types(ApkPluginDescriptor d) => d.sources
      .map((s) => s['content_type'] == 'novel' ? '小说' : '漫画')
      .toSet()
      .join(' · ');
  String _status(InstalledApkPlugin p) => !store.trusted(p)
      ? '等待验证'
      : p.stopped
      ? '等待激活'
      : store.enabled(p.package)
      ? '已启用'
      : '已停用';

  Widget _badge(String text, {IconData? icon, Color? color}) {
    final cs = Theme.of(context).colorScheme;
    final ink = color ?? cs.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: ink.withValues(alpha: .09),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 13, color: ink),
            const SizedBox(width: 4),
          ],
          Flexible(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: ink,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _marketAction(MarketApkPlugin p, {bool compact = false}) {
    final current = _installed(p.package);
    final update = current != null && current.versionCode < p.versionCode;
    final downloading = store.progress.containsKey(p.package);
    final compatible = p.descriptor.minHostBuild <= store.clientBuild;
    final activate =
        current != null && current.stopped && store.trusted(current);
    final manage = current != null && !update && !activate;
    final label = !compatible
        ? '需升级 APP'
        : p.status != 'ready'
        ? '已下架'
        : downloading
        ? '下载中'
        : update
        ? (compact ? '更新' : '更新插件')
        : activate
        ? (compact ? '激活' : '激活并使用')
        : manage
        ? '管理'
        : (compact ? '安装' : '安装插件');
    return FilledButton.tonal(
      style: FilledButton.styleFrom(
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 16 : 22,
          vertical: compact ? 9 : 13,
        ),
        minimumSize: Size(compact ? 64 : 100, 40),
        visualDensity: VisualDensity.compact,
      ),
      onPressed:
          !compatible ||
              p.status != 'ready' ||
              downloading ||
              _busy.contains(p.package)
          ? null
          : () {
              if (manage && compact) {
                _details(p.package);
                return;
              }
              if (manage) return;
              _action(
                p.package,
                () => activate && !update
                    ? store.activate(current)
                    : store.installFromMarket(p),
              );
            },
      child: Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
    );
  }

  Widget _row({
    required ApkPluginDescriptor descriptor,
    required String version,
    required int bytes,
    required Uint8List? icon,
    required Widget action,
    String? state,
    bool update = false,
  }) {
    final cs = Theme.of(context).colorScheme;
    final progress = store.progress[descriptor.package];
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: cs.surfaceContainerLow,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(color: cs.outlineVariant.withValues(alpha: .25)),
        ),
        child: InkWell(
          onTap: () => _details(descriptor.package),
          child: Padding(
            padding: const EdgeInsets.all(15),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final inline =
                    constraints.maxWidth >= 280 &&
                    MediaQuery.textScalerOf(context).scale(14) <= 17;
                final identity = Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ApkPluginIcon(
                      descriptor: descriptor,
                      bytes: icon,
                      size: 54,
                    ),
                    const SizedBox(width: 13),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            descriptor.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -.3,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${descriptor.author} · ${_types(descriptor)}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            state ?? 'v$version · ${_size(bytes)}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              color: update ? cs.primary : cs.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (inline) ...[const SizedBox(width: 8), action],
                  ],
                );
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    identity,
                    if (!inline) ...[
                      const SizedBox(height: 10),
                      Align(alignment: Alignment.centerRight, child: action),
                    ],
                    if (progress != null) ...[
                      const SizedBox(height: 12),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(value: progress),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '正在下载 ${(progress * 100).round()}%',
                              style: TextStyle(
                                fontSize: 11,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: () =>
                                store.cancelDownload(descriptor.package),
                            child: const Text('取消'),
                          ),
                        ],
                      ),
                    ],
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _marketRow(MarketApkPlugin p) {
    final installed = _installed(p.package);
    final update = installed != null && p.versionCode > installed.versionCode;
    return _row(
      descriptor: p.descriptor,
      version: p.versionName,
      bytes: p.size,
      icon: p.icon ?? installed?.icon,
      state: update
          ? '发现新版本 · v${p.versionName}'
          : installed != null
          ? '${_status(installed)} · v${installed.versionName}'
          : null,
      update: update,
      action: _marketAction(p, compact: true),
    );
  }

  Widget _installedRow(InstalledApkPlugin p) {
    final cs = Theme.of(context).colorScheme;
    final update = (store.entry(p.package)?.versionCode ?? 0) > p.versionCode;
    return _row(
      descriptor: p.descriptor,
      version: p.versionName,
      bytes: p.size,
      icon: p.icon ?? store.entry(p.package)?.icon,
      state: '${_status(p)} · ${_size(p.size)}',
      update: update,
      action: update
          ? _marketAction(store.entry(p.package)!, compact: true)
          : store.trusted(p) && !p.stopped
          ? Switch.adaptive(
              value: store.enabled(p.package),
              onChanged: _busy.contains(p.package)
                  ? null
                  : (v) => _action(
                      p.package,
                      () => store.setEnabled(p.package, v),
                    ),
              activeThumbColor: cs.primary,
            )
          : IconButton(
              tooltip: '管理${p.descriptor.name}',
              onPressed: () => _details(p.package),
              icon: const Icon(Icons.more_horiz_rounded),
            ),
    );
  }

  Widget _installedActions(InstalledApkPlugin p) {
    final trusted = store.trusted(p), available = store.entry(p.package);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        PluginUseButton(store: store, plugin: p),
        const SizedBox(height: 10),
        if (trusted)
          DesignSwitchTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('启用插件'),
            subtitle: Text(
              store.enabled(p.package) ? '可在搜索和阅读中使用' : '离线内容与阅读进度保留',
            ),
            value: store.enabled(p.package) && !p.stopped,
            onChanged: _busy.contains(p.package)
                ? null
                : (v) =>
                      _action(p.package, () => store.setEnabled(p.package, v)),
          ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (!trusted && (available == null || available.status == 'ready'))
              FilledButton.tonal(
                onPressed: () => _action(p.package, () async {
                  if (await _confirmTrust(p)) {
                    await store.trustLocal(p);
                    if (p.stopped) await store.activate(p);
                  }
                }),
                child: const Text('验证并信任'),
              ),
            if (trusted && p.stopped)
              FilledButton.tonal(
                onPressed: _busy.contains(p.package)
                    ? null
                    : () => _action(p.package, () => store.activate(p)),
                child: const Text('激活插件'),
              ),
            if (available != null &&
                available.status == 'ready' &&
                available.versionCode > p.versionCode)
              _marketAction(available),
            OutlinedButton.icon(
              onPressed: _busy.contains(p.package)
                  ? null
                  : () => _action(p.package, () => store.uninstall(p.package)),
              icon: const Icon(Icons.delete_outline_rounded),
              label: const Text('卸载插件'),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _details(String package) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheetContext) => FractionallySizedBox(
        heightFactor: .9,
        child: AnimatedBuilder(
          animation: Listenable.merge([store, _detailChanges]),
          builder: (context, _) {
            final market = store.entry(package),
                installed = _installed(package);
            final d = market?.descriptor ?? installed?.descriptor;
            if (d == null) return const Center(child: Text('此插件已移除'));
            final cs = Theme.of(context).colorScheme;
            final version = market?.versionName ?? installed!.versionName;
            final size = market?.size ?? installed!.size;
            final capabilities = d.sources
                .expand((s) => (s['capabilities'] as List).cast<String>())
                .toSet();
            return SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                22,
                0,
                22,
                28 + MediaQuery.paddingOf(context).bottom,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Align(
                    alignment: Alignment.centerRight,
                    child: IconButton(
                      tooltip: '关闭插件详情',
                      onPressed: () => Navigator.of(sheetContext).pop(),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ApkPluginIcon(
                        descriptor: d,
                        bytes: market?.icon ?? installed?.icon,
                        size: 80,
                      ),
                      const SizedBox(width: 17),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              d.name,
                              style: const TextStyle(
                                fontSize: 24,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -.6,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              d.author,
                              style: TextStyle(color: cs.onSurfaceVariant),
                            ),
                            const SizedBox(height: 8),
                            _badge(_types(d), icon: Icons.menu_book_rounded),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _badge('v$version'),
                      _badge(_size(size)),
                      _badge('${d.sources.length} 个来源'),
                      if (market != null &&
                          store.repositories.origin(market) != null)
                        _badge(
                          store.repositories.origin(market)!.descriptor.name,
                          icon: Icons.inventory_2_outlined,
                        ),
                      if (market?.status == 'ready')
                        _badge(
                          '市场签名已验证',
                          icon: Icons.verified_outlined,
                          color: cs.primary,
                        ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  if (installed != null)
                    _installedActions(installed)
                  else if (market != null)
                    _marketAction(market),
                  if (store.progress.containsKey(package)) ...[
                    const SizedBox(height: 14),
                    LinearProgressIndicator(value: store.progress[package]),
                    TextButton(
                      onPressed: () => store.cancelDownload(package),
                      child: const Text('取消下载'),
                    ),
                  ],
                  const SizedBox(height: 24),
                  const Divider(),
                  const SizedBox(height: 20),
                  const Text(
                    '关于这个插件',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    d.description,
                    style: TextStyle(height: 1.65, color: cs.onSurfaceVariant),
                  ),
                  const SizedBox(height: 22),
                  const Text(
                    '支持的功能',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (capabilities.contains('search'))
                        _badge('作品搜索', icon: Icons.search_rounded),
                      if (capabilities.contains('discover'))
                        _badge('发现与浏览', icon: Icons.explore_outlined),
                      _badge('章节目录', icon: Icons.list_rounded),
                      _badge('在线阅读', icon: Icons.auto_stories_outlined),
                    ],
                  ),
                  if (!capabilities.contains('discover')) ...[
                    const SizedBox(height: 12),
                    Text(
                      '这个来源通过搜索找书，不提供发现列表。',
                      style: TextStyle(
                        fontSize: 12,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                  const SizedBox(height: 20),
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: const Text('版本与兼容信息'),
                    children: [
                      Align(
                        alignment: Alignment.centerLeft,
                        child: SelectableText(
                          '包名：$package\n接口：API ${d.json['api_version']}\n最低主程序：build ${d.minHostBuild}\n作者证书 SHA-256\n${market?.certificate ?? installed?.certificate}',
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.6,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                    ],
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _developer() {
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        StudioPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.code_rounded, size: 34, color: cs.primary),
              const SizedBox(height: 16),
              const Text(
                '把你的来源，带进书库。',
                style: TextStyle(
                  fontSize: 25,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -.7,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                '开放 SDK 与完整示例。用 Java 或 Kotlin 编写一次，让漫画和小说拥有独立更新的能力。',
                style: TextStyle(height: 1.6, color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: 20),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  FilledButton.icon(
                    onPressed: _resources,
                    icon: const Icon(Icons.download_rounded),
                    label: const Text('下载开发包'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _busy.contains('import') ? null : _import,
                    icon: const Icon(Icons.add_rounded),
                    label: const Text('导入 APK 测试'),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        for (final step in [
          ('01', '选择示例', '漫画 HTML、小说 JSON 与小说 HTML 模板都在开发包里。'),
          ('02', '编写来源', '实现搜索、发现、完整目录和章节内容，并准备自己的图标。'),
          ('03', '编译与签名', '使用独立包名和作者证书，后续升级保持证书不变。'),
          ('04', '测试与发布', '本地导入验证；发布签名 APK，更新你自己的仓库索引。'),
        ])
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 36,
                  height: 36,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: cs.primary.withValues(alpha: .1),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    step.$1,
                    style: TextStyle(
                      color: cs.primary,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        step.$2,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        step.$3,
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.5,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: const Text('查看开发接口'),
          children: [
            SelectableText(
              'search(query, page) → 作品列表\ndiscover(view, page) → 发现列表\nwork(work_id) → 详情与完整目录\nchapter(chapter_id) → 图片或完整正文',
              style: TextStyle(
                fontSize: 12,
                height: 1.8,
                color: cs.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
          ],
        ),
      ],
    );
  }

  Widget _empty(bool installed) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 36),
    child: Column(
      children: [
        Icon(
          installed ? Icons.widgets_outlined : Icons.search_off_rounded,
          size: 40,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
        const SizedBox(height: 14),
        Text(
          _query.isNotEmpty
              ? '没有找到匹配的插件'
              : installed
              ? '尚未安装插件'
              : '从你信任的仓库开始',
        ),
        const SizedBox(height: 6),
        Text(
          installed ? '从仓库安装，或导入本地 APK。' : '添加仓库后，按需选择漫画和小说插件',
          style: TextStyle(
            fontSize: 12,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: store,
    builder: (context, _) {
      final cs = Theme.of(context).colorScheme;
      final entries = store.available
          .where((p) => _matches(p.descriptor))
          .toList();
      final installed = store.installed
          .where((p) => _matches(p.descriptor))
          .toList();
      return Scaffold(
        appBar: AppBar(
          title: const Text('插件市场'),
          actions: [
            IconButton(
              tooltip: '管理插件仓库',
              onPressed: _repositories,
              icon: const Icon(Icons.inventory_2_outlined),
            ),
            IconButton(
              tooltip: '导入本地 APK',
              onPressed: _busy.contains('import') ? null : _import,
              icon: const Icon(Icons.add_box_outlined),
            ),
            IconButton(
              tooltip: '刷新插件',
              onPressed: store.checking
                  ? null
                  : () => _action('refresh', store.refresh),
              icon: store.checking
                  ? const SizedBox(
                      width: 19,
                      height: 19,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: RefreshIndicator(
              onRefresh: store.refresh,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(18, 12, 18, 32),
                children: [
                  Text(
                    'EXTENSIONS',
                    style: TextStyle(
                      fontSize: 10,
                      letterSpacing: 2.6,
                      fontWeight: FontWeight.w800,
                      color: cs.primary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    '为阅读添一份新可能',
                    style: TextStyle(
                      fontSize: 27,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -.8,
                    ),
                  ),
                  const SizedBox(height: 7),
                  Text(
                    '独立安装，按需启用。喜欢的来源，留在你的书库。',
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.5,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 22),
                  OutlinedButton.icon(
                    onPressed: _repositories,
                    icon: const Icon(Icons.inventory_2_outlined),
                    label: Text(
                      '管理仓库 · ${store.repositories.repositories.length} 个',
                    ),
                  ),
                  const SizedBox(height: 14),
                  SegmentedButton<int>(
                    segments: const [
                      ButtonSegment(value: 0, label: Text('市场')),
                      ButtonSegment(value: 1, label: Text('已安装')),
                      ButtonSegment(value: 2, label: Text('开发者')),
                    ],
                    selected: {_tab},
                    showSelectedIcon: false,
                    onSelectionChanged: (s) => setState(() => _tab = s.first),
                  ),
                  const SizedBox(height: 20),
                  if (_tab != 2) ...[
                    TextField(
                      onChanged: (s) => setState(() => _query = s),
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search_rounded),
                        hintText: '搜索插件或作者',
                        filled: true,
                        fillColor: cs.surfaceContainerLow,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(16),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        for (final type in ['全部', '漫画', '小说'])
                          ChoiceChip(
                            label: Text(type),
                            selected: _type == type,
                            onSelected: (_) => setState(() => _type = type),
                          ),
                      ],
                    ),
                    const SizedBox(height: 18),
                  ],
                  if (store.error != null) ...[
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: cs.errorContainer.withValues(alpha: .35),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Text(
                        store.error!,
                        style: TextStyle(fontSize: 12, color: cs.error),
                      ),
                    ),
                    const SizedBox(height: 14),
                  ],
                  if (_tab == 0) ...[
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            '发现插件',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        Text(
                          '${entries.length} 个',
                          style: TextStyle(
                            fontSize: 12,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    if (entries.isEmpty) _empty(false),
                    ...entries.map(_marketRow),
                  ] else if (_tab == 1) ...[
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            '我的插件',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        Text(
                          '${installed.length} 个',
                          style: TextStyle(
                            fontSize: 12,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    if (installed.isEmpty) _empty(true),
                    ...installed.map(_installedRow),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: _busy.contains('import') ? null : _import,
                      icon: const Icon(Icons.file_open_outlined),
                      label: const Text('导入本地 APK'),
                    ),
                  ] else
                    _developer(),
                  const SizedBox(height: 18),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}
