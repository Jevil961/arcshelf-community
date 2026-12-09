import '../models/interface_theme.dart';

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/crawler/crawler_engine.dart';
import '../core/performance_tier.dart';
import '../core/session.dart';
import '../core/storage/storage_backend.dart';
import '../models/content.dart';
import '../stores/interface_style_store.dart';
import '../stores/reader_store.dart';
import '../stores/theme_extension_store.dart';
import '../widgets/studio_ui.dart';
import '../services/user_data_events.dart';
import '../models/app_design.dart';
import '../widgets/design_ui.dart';
import '../widgets/modern_surfaces.dart';

class SettingEntry {
  const SettingEntry(
    this.id,
    this.category,
    this.title,
    this.subtitle,
    this.icon, {
    this.route,
  });
  final String id, category, title, subtitle;
  final IconData icon;
  final String? route;
}

const settingEntries = [
  SettingEntry(
    'style',
    'appearance',
    '界面风格',
    '原版、iPhone、Google',
    Icons.dashboard_customize_outlined,
  ),
  SettingEntry(
    'mode',
    'appearance',
    '浅色与深色',
    '跟随系统或单独选择',
    Icons.contrast_rounded,
  ),
  SettingEntry(
    'themes',
    'appearance',
    '界面包与主题',
    '预览、导入和恢复默认',
    Icons.palette_outlined,
    route: '/plugins/themes',
  ),
  SettingEntry(
    'reader',
    'reader',
    '阅读默认设置',
    '字号、行距、翻页与章节衔接',
    Icons.menu_book_outlined,
  ),
  SettingEntry(
    'location',
    'downloads',
    '保存位置',
    '系统目录选择、授权与迁移',
    Icons.folder_open_outlined,
    route: '/storage/location',
  ),
  SettingEntry(
    'tasks',
    'downloads',
    '下载管理',
    '暂停、继续和失败重试',
    Icons.downloading_rounded,
    route: '/downloads',
  ),
  SettingEntry(
    'wifi',
    'downloads',
    '下载网络',
    '仅 Wi-Fi、电量和空间条件',
    Icons.wifi_outlined,
  ),
  SettingEntry(
    'cache',
    'downloads',
    '缓存管理',
    '图片、浏览、市场和 WebDAV 缓存',
    Icons.cleaning_services_outlined,
    route: '/storage',
  ),
  SettingEntry(
    'webdav',
    'webdav',
    'WebDAV 书库',
    '连接网盘并浏览图书',
    Icons.cloud_outlined,
    route: '/webdav',
  ),
  SettingEntry(
    'sync',
    'webdav',
    '同步与备份',
    '自动备份、版本恢复和进度冲突',
    Icons.sync_rounded,
    route: '/sync',
  ),
  SettingEntry(
    'plugins',
    'plugins',
    '插件与来源',
    'APK 插件、JSON 书源与图源',
    Icons.extension_outlined,
    route: '/plugins',
  ),
  SettingEntry(
    'sources',
    'plugins',
    '默认来源',
    '搜索筛选漫画与小说来源',
    Icons.route_outlined,
  ),
  SettingEntry(
    'features',
    'plugins',
    '功能扩展',
    '阅读工具、运行任务与本机笔记',
    Icons.extension_outlined,
    route: '/features',
  ),
  SettingEntry(
    'performance',
    'advanced',
    '性能与省电',
    '自动、省电、性能',
    Icons.speed_rounded,
  ),
  SettingEntry(
    'history',
    'advanced',
    '阅读足迹',
    '查看、删除或清空记录',
    Icons.history_rounded,
    route: '/bookshelf',
  ),
  SettingEntry(
    'updates',
    'about',
    '检查更新',
    'GitHub 可选更新和提醒设置',
    Icons.system_update_outlined,
    route: '/updates',
  ),
  SettingEntry(
    'help',
    'about',
    '使用说明',
    '本地导入、插件和数据保护',
    Icons.help_outline,
    route: '/help',
  ),
];
const settingCategories = <String, (String, String, IconData)>{
  'appearance': ('外观', '选择你的阅读空间', Icons.palette_outlined),
  'reader': ('阅读', '文字、图片和翻页习惯', Icons.menu_book_outlined),
  'downloads': ('下载与存储', '保存位置、任务和缓存', Icons.folder_open_outlined),
  'webdav': ('WebDAV 与同步', '网盘书库与完整备份', Icons.cloud_outlined),
  'plugins': ('插件与来源', '按需添加和管理', Icons.extension_outlined),
  'advanced': ('高级', '性能与记录管理', Icons.tune_rounded),
  'about': ('关于', '版本、更新与使用帮助', Icons.info_outline),
};

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, this.home = false, this.section});
  final bool home;
  final String? section;
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _search = TextEditingController();
  String _query = '';
  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  ListTile _entry(SettingEntry e) => ListTile(
    leading: Icon(e.icon),
    title: Text(e.title),
    subtitle: Text(e.subtitle),
    trailing: const Icon(Icons.chevron_right_rounded),
    onTap: () => context.push(e.route ?? '/settings/${e.category}'),
  );
  Widget _panel(List<Widget> children) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: AppDesign.of(context).original
        ? StudioPanel(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(children: children),
          )
        : DesignGroup(children: children),
  );
  @override
  Widget build(BuildContext context) {
    final session = context.watch<AppSession>();
    final section = widget.section;
    final title = settingCategories[section]?.$1 ?? '设置';
    final content = <Widget>[];
    if (section == null) {
      content.add(
        DesignSearchField(
          controller: _search,
          onChanged: (v) => setState(() => _query = v.trim().toLowerCase()),
          hint: '搜索设置',
        ),
      );
      content.add(const SizedBox(height: 20));
      if (_query.isNotEmpty) {
        final matches = settingEntries
            .where(
              (e) =>
                  '${e.title} ${e.subtitle} ${settingCategories[e.category]?.$1}'
                      .toLowerCase()
                      .contains(_query),
            )
            .toList();
        content.add(
          matches.isEmpty
              ? const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('没有找到相关设置'),
                )
              : _panel(matches.map(_entry).toList()),
        );
      } else if (!AppDesign.of(context).original) {
        final order = InterfaceTheme.of(context).pageOrder['settings'];
        final entries = order == null
            ? settingCategories.entries.toList()
            : [for (final id in order) MapEntry(id, settingCategories[id]!)];
        for (final group in [
          entries.take(2),
          entries.skip(2).take(3),
          entries.skip(5),
        ]) {
          content.add(
            _panel([
              for (final e in group)
                ListTile(
                  leading: _categoryIcon(e.value.$3, entries.indexOf(e)),
                  title: Text(
                    e.value.$1,
                    style: AppDesign.of(context).google
                        ? const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                          )
                        : null,
                  ),
                  subtitle: AppDesign.of(context).google
                      ? Text(e.value.$2)
                      : null,
                  trailing: const Icon(Icons.chevron_right_rounded, size: 20),
                  onTap: () => context.push('/settings/${e.key}'),
                ),
            ]),
          );
        }
      } else {
        for (final e in settingCategories.entries) {
          content.add(
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: StudioPanel(
                padding: EdgeInsets.zero,
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 2,
                  ),
                  leading: Icon(e.value.$3),
                  title: Text(e.value.$1),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => context.push('/settings/${e.key}'),
                ),
              ),
            ),
          );
        }
      }
    } else if (section == 'appearance') {
      content.add(
        const Text(
          '界面风格',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
        ),
      );
      content.add(const SizedBox(height: 14));
      content.add(
        AnimatedBuilder(
          animation: InterfaceStyleStore.instance,
          builder: (context, _) => LayoutBuilder(
            builder: (context, c) => Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final style in InterfaceStyle.values)
                  SizedBox(
                    width:
                        c.maxWidth < 260 ||
                            MediaQuery.textScalerOf(context).scale(14) > 20
                        ? c.maxWidth
                        : (c.maxWidth - 20) / 3,
                    child: _styleCard(style),
                  ),
              ],
            ),
          ),
        ),
      );
      content.add(const SizedBox(height: 24));
      content.add(
        _panel([
          for (final mode in ThemeMode.values)
            ListTile(
              leading: Icon(switch (mode) {
                ThemeMode.system => Icons.brightness_auto_outlined,
                ThemeMode.light => Icons.light_mode_outlined,
                ThemeMode.dark => Icons.dark_mode_outlined,
              }),
              title: Text(switch (mode) {
                ThemeMode.system => '跟随系统',
                ThemeMode.light => '浅色',
                ThemeMode.dark => '深色',
              }),
              trailing: session.themeMode == mode
                  ? const Icon(Icons.check_circle)
                  : null,
              onTap: () => session.setThemeMode(mode),
            ),
        ]),
      );
      content.add(
        _panel([
          _entry(settingEntries.firstWhere((e) => e.id == 'themes')),
          ListTile(
            title: const Text('恢复默认外观'),
            leading: const Icon(Icons.restart_alt),
            onTap: () async {
              await InterfaceStyleStore.instance.select(
                InterfaceStyle.immersive,
              );
              await ThemeExtensionStore.instance.activate(null);
            },
          ),
        ]),
      );
    } else if (section == 'reader') {
      content.add(const ReaderDefaultsEditor());
    } else if (section == 'downloads') {
      content.add(
        AnimatedBuilder(
          animation: StorageLocations.instance,
          builder: (context, _) => _panel([
            ListTile(
              leading: const Icon(Icons.folder_open_outlined),
              title: const Text('保存位置'),
              subtitle: Text(StorageLocations.instance.current.name),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => context.push('/storage/location'),
            ),
            _entry(settingEntries.firstWhere((e) => e.id == 'tasks')),
            _entry(settingEntries.firstWhere((e) => e.id == 'cache')),
          ]),
        ),
      );
      content.add(
        _panel([
          DesignSwitchTile(
            secondary: const Icon(Icons.wifi_outlined),
            title: const Text('仅 Wi-Fi 下载'),
            subtitle: const Text('蜂窝网络下等待手动继续'),
            value: session.downloadWifiOnly,
            onChanged: session.setDownloadWifiOnly,
          ),
          _choice(
            '最低启动电量',
            session.downloadMinBattery,
            [0, 10, 15, 20, 30],
            (n) => n == 0 ? '不限' : '$n%',
            session.setDownloadMinBattery,
          ),
          _choice(
            '最低可用空间',
            session.downloadMinFreeMb,
            [256, 512, 1024, 2048],
            (n) => n >= 1024 ? '${n ~/ 1024} GB' : '$n MB',
            session.setDownloadMinFreeMb,
          ),
        ]),
      );
    } else if (section == 'plugins') {
      content.add(
        _panel([
          _entry(settingEntries.firstWhere((e) => e.id == 'plugins')),
          ListTile(
            leading: const Icon(Icons.menu_book_outlined),
            title: const Text('默认漫画来源'),
            subtitle: Text(_sourceName(session.preferredComicSource)),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _pickSource(ContentType.comic),
          ),
          ListTile(
            leading: const Icon(Icons.auto_stories_outlined),
            title: const Text('默认小说来源'),
            subtitle: Text(_sourceName(session.preferredNovelSource)),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _pickSource(ContentType.novel),
          ),
        ]),
      );
    } else if (section == 'advanced') {
      content.add(
        _panel([
          for (final tier in PerformanceTier.values)
            ListTile(
              title: Text(switch (tier) {
                PerformanceTier.normal => '自动',
                PerformanceTier.saver => '省电',
                PerformanceTier.superMode => '性能',
              }),
              subtitle: Text(tier.subtitle),
              trailing: session.performanceTier == tier
                  ? const Icon(Icons.check_circle)
                  : null,
              onTap: () => session.setPerformanceTier(tier),
            ),
          DesignSwitchTile(
            title: const Text('进一步减少预取'),
            subtitle: const Text('降低缓存和图片解码开销'),
            value: session.powerSaveMode,
            onChanged: session.setPowerSaveMode,
          ),
        ]),
      );
      content.add(
        _panel([_entry(settingEntries.firstWhere((e) => e.id == 'history'))]),
      );
    } else if (section == 'about') {
      content.add(
        _panel([
          FutureBuilder<PackageInfo>(
            future: PackageInfo.fromPlatform(),
            builder: (context, s) => ListTile(
              leading: const Icon(Icons.auto_stories_rounded),
              title: const Text('ArcShelf 社区版'),
              subtitle: Text(
                s.hasData
                    ? '${s.data!.version} (${s.data!.buildNumber})'
                    : '本地阅读与自选插件',
              ),
            ),
          ),
          ...settingEntries.where((e) => e.category == 'about').map(_entry),
          ListTile(
            leading: const Icon(Icons.policy_outlined),
            title: const Text('开源许可'),
            subtitle: const Text('PolyForm Noncommercial 1.0.0'),
            onTap: () =>
                showLicensePage(context: context, applicationName: 'ArcShelf'),
          ),
        ]),
      );
    } else {
      content.add(
        _panel(
          settingEntries
              .where((e) => e.category == section)
              .map(_entry)
              .toList(),
        ),
      );
    }
    if (!AppDesign.of(context).original)
      return Scaffold(
        body: CustomScrollView(
          slivers: [
            DesignSliverHeader(
              title: title,
              leading: widget.home ? null : const BackButton(),
            ),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                16,
                8,
                16,
                widget.home && AppDesign.of(context).apple ? 120 : 32,
              ),
              sliver: SliverList.list(children: content),
            ),
          ],
        ),
      );
    return Scaffold(
      appBar: widget.home ? null : AppBar(title: Text(title)),
      body: SafeArea(
        top: widget.home,
        bottom: false,
        child: ListView(
          padding: EdgeInsets.fromLTRB(22, widget.home ? 16 : 12, 22, 32),
          children: [
            if (widget.home) const StudioPageHeader(title: '设置'),
            ...content,
          ],
        ),
      ),
    );
  }

  Widget _categoryIcon(IconData icon, int index) {
    const colors = [
      Colors.purple,
      Colors.orange,
      Colors.blue,
      Colors.teal,
      Colors.indigo,
      Colors.grey,
      Colors.blueGrey,
    ];
    final apple = AppDesign.of(context).apple;
    final color = colors[index % colors.length];
    if (!apple)
      return ExpressiveBadge(
        icon: icon,
        size: 44,
        color: color.withValues(alpha: .15),
      );
    return Container(
      width: apple ? 30 : 44,
      height: apple ? 30 : 44,
      decoration: BoxDecoration(
        color: apple ? color : color.withValues(alpha: .13),
        borderRadius: BorderRadius.circular(apple ? 7 : 14),
      ),
      child: Icon(
        icon,
        color: apple ? Colors.white : color,
        size: apple ? 20 : 24,
      ),
    );
  }

  Widget _styleCard(InterfaceStyle style) {
    final active = ThemeExtensionStore.instance.active?.theme.template;
    final selected =
        (active == 'iphone'
            ? InterfaceStyle.minimal
            : active == 'google'
            ? InterfaceStyle.soft
            : InterfaceStyleStore.instance.style) ==
        style;
    final cs = Theme.of(context).colorScheme;
    return Semantics(
      selected: selected,
      button: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: () async {
          if (ThemeExtensionStore.instance.active?.theme.template != null)
            await ThemeExtensionStore.instance.activate(null);
          await InterfaceStyleStore.instance.select(style);
        },
        child: AnimatedContainer(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 180),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: selected ? cs.primaryContainer : cs.surfaceContainerLow,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: selected
                  ? cs.primary
                  : cs.outlineVariant.withValues(alpha: .35),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(style.icon, color: cs.primary),
              const SizedBox(height: 12),
              _stylePreview(style, cs),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      style.label,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                  if (selected) const Icon(Icons.check_circle, size: 18),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _stylePreview(InterfaceStyle style, ColorScheme cs) {
    Widget line(double width) => Container(
      width: width,
      height: 3,
      color: cs.onSurface.withValues(alpha: .25),
    );
    Widget cover() => Container(
      decoration: BoxDecoration(
        color: cs.primary.withValues(alpha: .35),
        borderRadius: BorderRadius.circular(3),
      ),
    );
    return SizedBox(
      height: 112,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: ColoredBox(
          color: cs.surface,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (style == InterfaceStyle.immersive) ...[
                  Expanded(
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(7),
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [cs.primaryContainer, cs.tertiaryContainer],
                        ),
                      ),
                      child: const Center(
                        child: Icon(Icons.auto_stories_outlined, size: 28),
                      ),
                    ),
                  ),
                  const SizedBox(height: 5),
                  line(32),
                  const SizedBox(height: 5),
                  Center(
                    child: Container(
                      width: 52,
                      height: 13,
                      decoration: BoxDecoration(
                        color: cs.primaryContainer,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(Icons.more_horiz, size: 12),
                    ),
                  ),
                ] else if (style == InterfaceStyle.minimal) ...[
                  line(34),
                  const SizedBox(height: 7),
                  Expanded(
                    child: Row(
                      children: [
                        Expanded(child: cover()),
                        const SizedBox(width: 5),
                        Expanded(child: cover()),
                      ],
                    ),
                  ),
                  const SizedBox(height: 7),
                  Row(
                    children: [
                      Expanded(
                        child: Container(
                          height: 16,
                          decoration: BoxDecoration(
                            color: cs.surfaceContainerHigh,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: const Icon(Icons.more_horiz, size: 14),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(Icons.search, size: 13, color: cs.primary),
                    ],
                  ),
                ] else ...[
                  line(34),
                  const SizedBox(height: 6),
                  Container(
                    height: 10,
                    decoration: BoxDecoration(
                      color: cs.primaryContainer,
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  for (var i = 0; i < 2; i++)
                    Expanded(
                      child: Container(
                        margin: const EdgeInsets.only(top: 4),
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          color: cs.surfaceContainerHigh,
                          borderRadius: BorderRadius.circular(i == 0 ? 10 : 4),
                        ),
                        child: Row(
                          children: [
                            SizedBox(width: 15, child: cover()),
                            const SizedBox(width: 4),
                            Expanded(child: line(20)),
                          ],
                        ),
                      ),
                    ),
                  const SizedBox(height: 5),
                  Container(
                    height: 12,
                    decoration: BoxDecoration(
                      color: cs.primaryContainer,
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _choice(
    String title,
    int selected,
    List<int> options,
    String Function(int) label,
    Future<void> Function(int) save,
  ) => ListTile(
    title: Text(title),
    trailing: DropdownButton<int>(
      value: options.contains(selected) ? selected : options.first,
      underline: const SizedBox.shrink(),
      items: options
          .map((v) => DropdownMenuItem(value: v, child: Text(label(v))))
          .toList(),
      onChanged: (v) {
        if (v != null) save(v);
      },
    ),
  );
  String _sourceName(String id) => id.isEmpty
      ? '自动选择'
      : CrawlerEngine.instance.sourceInfo(id)?.name ?? '未连接的来源';
  Future<void> _pickSource(ContentType type) async {
    final session = context.read<AppSession>();
    final sources = CrawlerEngine.instance
        .listSourceInfos(
          contentType: type == ContentType.comic ? 'comic' : 'novel',
        )
        .where((s) => s.ready)
        .toList();
    final selected = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (sheet) => _SourcePicker(sources: sources),
    );
    if (selected == null) return;
    if (type == ContentType.comic)
      await session.setPreferredComicSource(selected);
    else
      await session.setPreferredNovelSource(selected);
  }
}

class _SourcePicker extends StatefulWidget {
  const _SourcePicker({required this.sources});
  final List<SourceInfo> sources;
  @override
  State<_SourcePicker> createState() => _SourcePickerState();
}

class _SourcePickerState extends State<_SourcePicker> {
  String query = '';
  @override
  Widget build(BuildContext context) {
    final rows = widget.sources
        .where((s) => s.name.toLowerCase().contains(query))
        .toList();
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * .7,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: TextField(
              autofocus: true,
              onChanged: (v) => setState(() => query = v.toLowerCase()),
              decoration: const InputDecoration(
                hintText: '搜索来源',
                prefixIcon: Icon(Icons.search),
              ),
            ),
          ),
          ListTile(
            title: const Text('自动选择可用来源'),
            onTap: () => Navigator.pop(context, ''),
          ),
          Expanded(
            child: ListView.builder(
              itemCount: rows.length,
              itemBuilder: (context, i) => ListTile(
                title: Text(rows[i].name),
                onTap: () => Navigator.pop(context, rows[i].id),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class ReaderDefaultsEditor extends StatefulWidget {
  const ReaderDefaultsEditor({super.key});
  @override
  State<ReaderDefaultsEditor> createState() => _ReaderDefaultsEditorState();
}

class _ReaderDefaultsEditorState extends State<ReaderDefaultsEditor> {
  ReaderSettings? value;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final raw = (await SharedPreferences.getInstance()).getString(
      'reader_settings',
    );
    if (mounted)
      setState(
        () => value = raw == null
            ? const ReaderSettings()
            : ReaderSettings.fromMap(
                Map<String, dynamic>.from(jsonDecode(raw) as Map),
              ),
      );
  }

  Future<void> change(ReaderSettings next) async {
    await (await SharedPreferences.getInstance()).setString(
      'reader_settings',
      jsonEncode(next.toMap()),
    );
    UserDataEvents.changed();
    if (mounted) setState(() => value = next);
  }

  @override
  Widget build(BuildContext context) {
    final s = value;
    if (s == null) return const Center(child: CircularProgressIndicator());
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        StudioPanel(
          child: Text(
            '窗外的风轻轻翻过书页，故事在这里继续。\n\n下一次打开图书，也从你喜欢的样子开始。',
            style: TextStyle(
              fontSize: s.novelFontSize,
              height: s.novelLineHeight,
            ),
          ),
        ),
        const SizedBox(height: 20),
        Text('字号 ${s.novelFontSize.round()}'),
        Slider(
          value: s.novelFontSize,
          min: 14,
          max: 22,
          divisions: 8,
          onChanged: (v) => change(s.copyWith(novelFontSize: v)),
        ),
        Text('行距 ${s.novelLineHeight.toStringAsFixed(2)}'),
        Slider(
          value: s.novelLineHeight,
          min: 1.5,
          max: 2.2,
          divisions: 14,
          onChanged: (v) => change(s.copyWith(novelLineHeight: v)),
        ),
        StudioPanel(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              DesignSwitchTile(
                title: const Text('段落首行缩进'),
                value: s.novelIndent,
                onChanged: (v) => change(s.copyWith(novelIndent: v)),
              ),
              DesignSwitchTile(
                title: const Text('音量键翻页'),
                value: s.volumeKeyTurnPage,
                onChanged: (v) => change(s.copyWith(volumeKeyTurnPage: v)),
              ),
              ListTile(
                title: const Text('章节衔接'),
                subtitle: Wrap(
                  spacing: 6,
                  children: [
                    for (final mode in ChapterAdvanceMode.values)
                      ChoiceChip(
                        label: Text(switch (mode) {
                          ChapterAdvanceMode.manual => '手动',
                          ChapterAdvanceMode.automatic => '自动切章',
                          ChapterAdvanceMode.continuous => '连续阅读',
                        }),
                        selected: s.chapterAdvanceMode == mode,
                        onSelected: (_) =>
                            change(s.copyWith(chapterAdvanceMode: mode)),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        const Text('这些是全局默认值，可在阅读页为单本书另行调整。'),
        TextButton(
          onPressed: () => change(const ReaderSettings()),
          child: const Text('恢复阅读默认值'),
        ),
      ],
    );
  }
}
