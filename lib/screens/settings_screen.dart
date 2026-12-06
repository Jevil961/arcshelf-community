import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';

import '../core/crawler/crawler_engine.dart';
import '../core/performance_tier.dart';
import '../core/session.dart';
import '../models/content.dart';
import '../core/storage/offline_store.dart';
import '../services/update_service.dart';
import '../widgets/studio_ui.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _saving = false;
  String _versionLabel = '…';
  String _resolvedDownloadPath = '';

  @override
  void initState() {
    super.initState();
    _loadMeta();
  }

  Future<void> _loadMeta() async {
    try {
      final info = await PackageInfo.fromPlatform();
      _versionLabel = '${info.version}+${info.buildNumber}';
    } catch (_) {
      _versionLabel = '社区版';
    }
    await _refreshDownloadPathLabel();
    if (mounted) setState(() {});
  }

  Future<void> _refreshDownloadPathLabel() async {
    final session = context.read<AppSession>();
    if (session.hasCustomDownloadPath) {
      _resolvedDownloadPath = session.downloadPath;
    } else {
      _resolvedDownloadPath = await OfflineStore.defaultRootPath();
    }
  }

  @override
  void dispose() {
    super.dispose();
  }

  Future<void> _saveSources({String? comic, String? novel}) async {
    setState(() => _saving = true);
    try {
      final session = context.read<AppSession>();
      if (comic != null) await session.setPreferredComicSource(comic);
      if (novel != null) await session.setPreferredNovelSource(novel);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// Optional signed community updates.
  Future<void> _checkUpdateManually() async {
    final session = context.read<AppSession>();
    BuildContext? loadingContext;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        loadingContext = ctx;
        return const PopScope(
          canPop: false,
          child: Center(
            child: Card(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircularProgressIndicator(),
                    SizedBox(height: 12),
                    Text('正在检查更新…'),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
    final result = await UpdateService.checkDetailed(session);
    if (!mounted) return;
    final dialogContext = loadingContext;
    if (dialogContext != null && dialogContext.mounted) {
      Navigator.of(dialogContext).pop();
    }

    final messenger = ScaffoldMessenger.of(context);
    if (result.info == null) {
      final msg = switch (result.fail) {
        UpdateCheckFailReason.alreadyLatest => '已是最新版本（$_versionLabel）',
        UpdateCheckFailReason.network => '网络失败：${result.detail}',
        UpdateCheckFailReason.badSignature => '版本签名无效（密钥不一致或被劫持）',
        UpdateCheckFailReason.untrustedCert => '安装包签名不受信任',
        UpdateCheckFailReason.certUnavailable => '无法读取签名证书，已跳过',
        UpdateCheckFailReason.noDownload => '服务器未配置下载地址',
        UpdateCheckFailReason.badPayload => '服务器版本数据异常',
        UpdateCheckFailReason.none => '暂无可用更新',
      };
      messenger.showSnackBar(SnackBar(content: Text(msg)));
      return;
    }

    final info = result.info!;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('发现新版本 ${info.versionName}'),
        content: SingleChildScrollView(
          child: Text(
            info.changelog.isEmpty ? '新版本已通过签名验证，可前往下载。' : info.changelog,
            style: const TextStyle(height: 1.6, fontSize: 15),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('稍后'),
          ),
          FilledButton(
            onPressed: () async {
              await UpdateService.openDownload(info.downloadUrl);
            },
            child: const Text('下载更新'),
          ),
        ],
      ),
    );
  }

  List<SourceInfo> get _comicSources =>
      CrawlerEngine.instance.listSourceInfos(contentType: 'comic');
  List<SourceInfo> get _novelSources =>
      CrawlerEngine.instance.listSourceInfos(contentType: 'novel');

  String _sourceLabel(String id, List<SourceInfo> list) {
    if (id.isEmpty) return '自动选择';
    for (final s in list) {
      if (s.id == id || s.internalId == id) return s.name;
    }
    return '线路已更新，点此重选';
  }

  @override
  Widget build(BuildContext context) {
    final session = context.watch<AppSession>();

    return Scaffold(
      appBar: AppBar(title: const Text('阅读与外观')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 36),
        children: [
          const StudioSectionTitle(
            title: '让阅读更合心意',
            subtitle: '从纸张般的浅色，到安静的石墨夜色',
          ),
          const SizedBox(height: 18),
          StudioPanel(
            padding: const EdgeInsets.all(8),
            child: Row(
              children: [
                for (final item in const [
                  (ThemeMode.system, Icons.brightness_auto_outlined, '跟随系统'),
                  (ThemeMode.light, Icons.light_mode_outlined, '纸白'),
                  (ThemeMode.dark, Icons.dark_mode_outlined, '石墨'),
                ])
                  Expanded(
                    child: _themeOption(session, item.$1, item.$2, item.$3),
                  ),
              ],
            ),
          ),
          _group('线路习惯', [
            ListTile(
              leading: const Icon(Icons.extension_outlined),
              title: const Text('漫画与小说插件'),
              subtitle: const Text('启用、置顶、测试连接与单独更新'),
              trailing: const Icon(Icons.chevron_right, size: 20),
              onTap: () => context.push('/plugins'),
            ),
            const Divider(height: 1, indent: 56),
            ListTile(
              leading: const Icon(Icons.menu_book_outlined),
              title: const Text('默认漫画线路'),
              subtitle: Text(
                _sourceLabel(session.preferredComicSource, _comicSources),
                style: const TextStyle(fontSize: 12),
              ),
              trailing: const Icon(Icons.chevron_right, size: 20),
              onTap: _saving
                  ? null
                  : () => _pickSource(
                      title: '默认漫画线路',
                      sources: _comicSources,
                      current: session.preferredComicSource,
                      onPick: (id) => _saveSources(comic: id),
                    ),
            ),
            const Divider(height: 1, indent: 56),
            ListTile(
              leading: const Icon(Icons.auto_stories_outlined),
              title: const Text('默认小说线路'),
              subtitle: Text(
                _sourceLabel(session.preferredNovelSource, _novelSources),
                style: const TextStyle(fontSize: 12),
              ),
              trailing: const Icon(Icons.chevron_right, size: 20),
              onTap: _saving
                  ? null
                  : () => _pickSource(
                      title: '默认小说线路',
                      sources: _novelSources,
                      current: session.preferredNovelSource,
                      onPick: (id) => _saveSources(novel: id),
                    ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Text(
                '打开发现页时自动选中对应线路；在发现页切换线路也会记为习惯。',
                style: TextStyle(
                  fontSize: 11.5,
                  color: Theme.of(context).colorScheme.onSurface
                      .withValues(alpha: 0.5),
                ),
              ),
            ),
          ]),
          _group('性能与省电', [
            ListTile(
              leading: const Icon(Icons.speed_outlined),
              title: const Text('加载档位'),
              subtitle: Text(
                session.performanceTier.subtitle,
                style: const TextStyle(fontSize: 12),
              ),
              trailing: _dropdown(
                value: session.performanceTier.id,
                items: const [
                  ('saver', '节省'),
                  ('normal', '普通'),
                  ('super', '超级'),
                ],
                onChanged: (v) async {
                  await session.setPerformanceTier(PerformanceTierX.fromId(v));
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          '已切换为「${PerformanceTierX.fromId(v).label}」',
                        ),
                      ),
                    );
                  }
                },
              ),
            ),
            const Divider(height: 1, indent: 56),
            SwitchListTile(
              secondary: const Icon(Icons.battery_saver_outlined),
              title: const Text('省电模式'),
              subtitle: const Text(
                '降低缓存与预取、图片更省电（与加载档位同时生效）',
                style: TextStyle(fontSize: 12),
              ),
              value: session.powerSaveMode,
              onChanged: (v) async {
                await session.setPowerSaveMode(v);
              },
            ),
            const Divider(height: 1, indent: 56),
            SwitchListTile(
              secondary: const Icon(Icons.wifi_outlined),
              title: const Text('仅 Wi-Fi 开始/继续下载'),
              subtitle: const Text(
                '蜂窝网络下保留进度并等待手动继续',
                style: TextStyle(fontSize: 12),
              ),
              value: session.downloadWifiOnly,
              onChanged: session.setDownloadWifiOnly,
            ),
            const Divider(height: 1, indent: 56),
            ListTile(
              leading: const Icon(Icons.battery_3_bar_outlined),
              title: const Text('最低启动电量'),
              subtitle: const Text('充电时不受此限制', style: TextStyle(fontSize: 12)),
              trailing: _dropdown(
                value: session.downloadMinBattery.toString(),
                items: const [
                  ('0', '不限制'),
                  ('10', '10%'),
                  ('15', '15%'),
                  ('20', '20%'),
                  ('30', '30%'),
                ],
                onChanged: (value) =>
                    session.setDownloadMinBattery(int.parse(value)),
              ),
            ),
            const Divider(height: 1, indent: 56),
            ListTile(
              leading: const Icon(Icons.sd_storage_outlined),
              title: const Text('最低可用空间'),
              subtitle: const Text(
                '开始和恢复任务前检查',
                style: TextStyle(fontSize: 12),
              ),
              trailing: _dropdown(
                value: session.downloadMinFreeMb.toString(),
                items: const [
                  ('256', '256 MB'),
                  ('512', '512 MB'),
                  ('1024', '1 GB'),
                  ('2048', '2 GB'),
                ],
                onChanged: (value) =>
                    session.setDownloadMinFreeMb(int.parse(value)),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Text(
                '节省：弱网省流量 · 普通：平衡 · 超级：尽量放宽缓存/预取',
                style: TextStyle(
                  fontSize: 11.5,
                  color: Theme.of(context).colorScheme.onSurface
                      .withValues(alpha: 0.5),
                ),
              ),
            ),
          ]),
          _group('阅读器设置', [
            const ListTile(
              leading: Icon(Icons.tune_rounded),
              title: Text('为每次阅读调到舒服'),
              subtitle: Text(
                '打开图书后，在阅读页调整字号、翻页方向、图片宽度与章节衔接。设置会保存在本机。',
                style: TextStyle(fontSize: 14, height: 1.6),
              ),
            ),
          ]),
          _group('记录与缓存', [
            ListTile(
              leading: const Icon(Icons.history_rounded),
              title: const Text('阅读足迹'),
              subtitle: const Text('查看、逐条删除或清空'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => context.go('/bookshelf'),
            ),
            ListTile(
              leading: const Icon(Icons.cleaning_services_outlined),
              title: const Text('缓存管理'),
              subtitle: const Text('图片、浏览页面与插件市场缓存'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => context.push('/storage'),
            ),
          ]),
          _group('下载与离线', [
            ListTile(
              leading: const Icon(Icons.folder_outlined),
              title: const Text('下载路径'),
              subtitle: Text(
                _resolvedDownloadPath.isEmpty ? '加载中…' : _resolvedDownloadPath,
                style: const TextStyle(fontSize: 11.5, height: 1.3),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: const Icon(Icons.chevron_right, size: 20),
              onTap: _saving ? null : _pickDownloadPath,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Text(
                '章节仅保存在本机，下载后可在「下载 → 离线作品」中阅读。'
                '更换路径后，新下载写入新目录；旧目录内容不会自动迁移。',
                style: TextStyle(
                  fontSize: 11.5,
                  color: Theme.of(context).colorScheme.onSurface
                      .withValues(alpha: 0.5),
                ),
              ),
            ),
          ]),
          _group('关于', [
            ListTile(
              leading: const Icon(Icons.info_outline),
              title: const Text('版本'),
              trailing: Text(
                _versionLabel,
                style: const TextStyle(fontSize: 13),
              ),
            ),
            const Divider(height: 1, indent: 56),
            ListTile(
              leading: const Icon(Icons.system_update_outlined),
              title: const Text('检查更新'),
              subtitle: const Text(
                '查看新版本与更新说明',
                style: TextStyle(fontSize: 12),
              ),
              trailing: const Icon(Icons.chevron_right, size: 20),
              onTap: _checkUpdateManually,
            ),
          ]),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  void _pickSource({
    required String title,
    required List<SourceInfo> sources,
    required String current,
    required ValueChanged<String> onPick,
  }) {
    final maxH = MediaQuery.sizeOf(context).height * 0.55;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (ctx) {
        return AnimatedPadding(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
          child: SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxH),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                    child: Text(
                      title,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      physics: const BouncingScrollPhysics(
                        parent: AlwaysScrollableScrollPhysics(),
                      ),
                      children: [
                        ListTile(
                          title: const Text('自动选择可用来源'),
                          trailing: current.isEmpty
                              ? Icon(
                                  Icons.check,
                                  color: Theme.of(context).colorScheme.primary,
                                )
                              : null,
                          onTap: () {
                            Navigator.pop(ctx);
                            onPick('');
                          },
                        ),
                        for (final s in sources.where((source) => source.ready))
                          ListTile(
                            title: Text(s.name),
                            trailing: current == s.id
                                ? Icon(
                                    Icons.check,
                                    color: Theme.of(context)
                                        .colorScheme
                                        .primary,
                                  )
                                : null,
                            onTap: () {
                              Navigator.pop(ctx);
                              onPick(s.id);
                            },
                          ),
                        const SizedBox(height: 16),
                      ],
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

  Widget _group(String title, List<Widget> children) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(2, 28, 2, 12),
          child: Text(
            title,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: Theme.of(context).colorScheme.onSurface
                  .withValues(alpha: 0.9),
            ),
          ),
        ),
        StudioPanel(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: Column(children: children),
          ),
        ),
      ],
    );
  }

  Widget _dropdown({
    required String value,
    required List<(String, String)> items,
    required ValueChanged<String> onChanged,
  }) {
    final safe = items.any((e) => e.$1 == value) ? value : items.first.$1;
    return SizedBox(
      width: MediaQuery.sizeOf(context).width < 370 ? 106 : 124,
      child: DropdownButton<String>(
        isExpanded: true,
        value: safe,
        underline: const SizedBox.shrink(),
        style: TextStyle(
          fontSize: 13,
          color: Theme.of(context).colorScheme.onSurface,
        ),
        items: [
          for (final e in items)
            DropdownMenuItem(value: e.$1, child: Text(e.$2)),
        ],
        onChanged: _saving ? null : (v) => v == null ? null : onChanged(v),
      ),
    );
  }

  Widget _themeOption(
    AppSession session,
    ThemeMode mode,
    IconData icon,
    String label,
  ) {
    final selected = session.themeMode == mode;
    final cs = Theme.of(context).colorScheme;
    return Semantics(
      selected: selected,
      button: true,
      child: InkWell(
        onTap: () => session.setThemeMode(mode),
        borderRadius: BorderRadius.circular(18),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(vertical: 17, horizontal: 4),
          decoration: BoxDecoration(
            color: selected
                ? cs.primary.withValues(alpha: .12)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Column(
            children: [
              Icon(
                icon,
                size: 24,
                color: selected ? cs.primary : cs.onSurfaceVariant,
              ),
              const SizedBox(height: 8),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
                  color: selected ? cs.primary : cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _pickDownloadPath() async {
    final session = context.read<AppSession>();
    final defaultPath = await OfflineStore.defaultRootPath();
    final externalPath = await OfflineStore.externalAppRootPath();
    if (!mounted) return;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const ListTile(
                  title: Text(
                    '选择下载路径',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: Text(
                    '下载内容仅本机可读；请在「下载 → 离线作品」中打开。',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
                ListTile(
                  leading: Icon(
                    !session.hasCustomDownloadPath
                        ? Icons.radio_button_checked
                        : Icons.radio_button_off,
                    color: Theme.of(ctx).colorScheme.primary,
                  ),
                  title: const Text('应用内存储（推荐）'),
                  subtitle: Text(
                    defaultPath,
                    style: const TextStyle(fontSize: 11),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () async {
                    Navigator.pop(ctx);
                    await _applyDownloadPath('');
                  },
                ),
                if (externalPath != null)
                  ListTile(
                    leading: Icon(
                      session.downloadPath == externalPath
                          ? Icons.radio_button_checked
                          : Icons.radio_button_off,
                      color: Theme.of(ctx).colorScheme.primary,
                    ),
                    title: const Text('外部应用目录'),
                    subtitle: Text(
                      externalPath,
                      style: const TextStyle(fontSize: 11),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () async {
                      Navigator.pop(ctx);
                      await _applyDownloadPath(externalPath);
                    },
                  ),
                ListTile(
                  leading: const Icon(Icons.edit_outlined),
                  title: const Text('自定义路径…'),
                  subtitle: const Text(
                    '高级：手动填写绝对路径',
                    style: TextStyle(fontSize: 12),
                  ),
                  onTap: () async {
                    Navigator.pop(ctx);
                    await _editCustomDownloadPath(
                      session.hasCustomDownloadPath
                          ? session.downloadPath
                          : defaultPath,
                    );
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.copy_outlined),
                  title: const Text('复制当前路径'),
                  onTap: () async {
                    final messenger = ScaffoldMessenger.of(context);
                    final path = session.hasCustomDownloadPath
                        ? session.downloadPath
                        : defaultPath;
                    await Clipboard.setData(ClipboardData(text: path));
                    if (ctx.mounted) {
                      Navigator.pop(ctx);
                      messenger.showSnackBar(
                        const SnackBar(content: Text('路径已复制')),
                      );
                    }
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _editCustomDownloadPath(String initial) async {
    final ctrl = TextEditingController(text: initial);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('自定义下载路径'),
        content: TextField(
          controller: ctrl,
          decoration: const InputDecoration(
            hintText: '/storage/emulated/0/…',
            helperText: '需为 APP 可写目录；系统公共 Download 在部分机型会受限',
          ),
          maxLines: 3,
          style: const TextStyle(fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('确定'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await _applyDownloadPath(ctrl.text.trim());
    }
    ctrl.dispose();
  }

  Future<void> _applyDownloadPath(String path) async {
    setState(() => _saving = true);
    try {
      final session = context.read<AppSession>();
      final cleaned = path.trim();
      // applyRootPath 会创建目录；失败即路径不可用
      await OfflineStore.instance.applyRootPath(
        cleaned.isEmpty ? null : cleaned,
      );
      await session.setDownloadPath(cleaned);
      await _refreshDownloadPathLabel();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('下载路径已更新，新下载可在「下载 → 离线作品」中阅读')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('路径无效或不可写: $e')));
      }
    }
    if (mounted) setState(() => _saving = false);
  }
}
