import 'interface_page_preview.dart';

import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../core/theme.dart';
import '../models/theme_extension.dart';
import '../models/ui_package.dart';
import '../stores/interface_style_store.dart';
import '../stores/theme_extension_store.dart';

class ThemeExtensionsPage extends StatefulWidget {
  const ThemeExtensionsPage({super.key, this.store});
  final ThemeExtensionStore? store;
  @override
  State<ThemeExtensionsPage> createState() => _ThemeExtensionsPageState();
}

class _ThemeExtensionsPageState extends State<ThemeExtensionsPage> {
  late final store = widget.store ?? ThemeExtensionStore.instance;
  bool _busy = false;
  @override
  void initState() {
    super.initState();
    store.start();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e is FormatException ? e.message : '操作未完成，请重试'),
          ),
        );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _import(String text) async {
    final theme = await store.previewDocument(text);
    final uiPackage = theme.template != null;
    final updating = store.find(theme.id) != null;
    if (!mounted) return;
    final yes = await showThemeExtensionPreview(
      context,
      theme,
      actionLabel: uiPackage ? (updating ? '更新界面包' : '安装并应用') : '安装主题',
    );
    if (yes == true) {
      await store.install(text);
      if (uiPackage && !updating) await store.activate(theme.id);
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              uiPackage ? '界面包已${updating ? '更新' : '应用'}' : '主题已安装，点击启用即可应用',
            ),
          ),
        );
    }
  }

  Future<void> _file() => _run(() async {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(
          label: 'ArcShelf 界面包与主题',
          extensions: ['zip', 'json', 'arcshelf-ui'],
          mimeTypes: [
            'application/json',
            'application/zip',
            'application/octet-stream',
          ],
        ),
      ],
    );
    if (file == null) return;
    if (await file.length() > UiPackage.maxBytes) {
      throw const FormatException('界面包不能超过 512 KiB');
    }
    final bytes = await file.readAsBytes();
    if (file.name.toLowerCase().endsWith('.arcshelf-ui') ||
        (bytes.length > 1 && bytes[0] == 0x50 && bytes[1] == 0x4b)) {
      final theme = await store.previewPackage(bytes);
      final updating = store.find(theme.id) != null;
      if (!mounted) return;
      final yes = await showThemeExtensionPreview(
        context,
        theme,
        actionLabel: updating ? '更新界面包' : '安装并应用',
      );
      if (yes == true) {
        await store.installPackage(bytes);
        if (!updating) await store.activate(theme.id);
        if (mounted)
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('界面包已${updating ? '更新' : '应用'}')),
          );
      }
    } else {
      await _import(utf8.decode(bytes));
    }
  });

  Future<void> _export(UiPackage package) => _run(() async {
    final bytes = package.encode();
    if (Platform.isAndroid) {
      final result = await const MethodChannel('arcshelf/document_storage')
          .invokeMethod<String>('saveUiPackage', {
            'name': '${package.id}.zip',
            'bytes': bytes,
          });
      if (result == null) return;
    } else {
      final location = await getSaveLocation(
        suggestedName: '${package.id}.zip',
      );
      if (location == null) return;
      await XFile.fromData(
        bytes,
        mimeType: 'application/zip',
      ).saveTo(location.path);
    }
    if (mounted)
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('界面包已导出，解压后可编辑 manifest.json')),
      );
  });

  Future<void> _paste() async {
    final input = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('粘贴主题'),
        content: SizedBox(
          width: 440,
          child: TextField(
            controller: input,
            minLines: 5,
            maxLines: 10,
            maxLength: AppearanceTheme.maxBytes,
            decoration: const InputDecoration(hintText: '粘贴作者提供的主题 JSON'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, input.text),
            child: const Text('预览'),
          ),
        ],
      ),
    );
    // The route's closing animation may still reference the editing controller.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    input.dispose();
    if (text != null && mounted) await _run(() => _import(text));
  }

  Future<void> _remove(InstalledTheme record) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text('移除 ${record.theme.name}？'),
        content: const Text('正在使用的主题会恢复默认外观，图书与阅读进度会保留'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('移除'),
          ),
        ],
      ),
    );
    if (yes == true) await _run(() => store.remove(record.theme.id));
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: store,
    builder: (context, _) {
      final cs = Theme.of(context).colorScheme;
      return Scaffold(
        appBar: AppBar(title: const Text('界面包与主题')),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
              children: [
                Text(
                  '换一种阅读空间',
                  style: Theme.of(context).textTheme.headlineLarge,
                ),
                const SizedBox(height: 12),
                Text(
                  '从 iPhone 或 Google 模板开始，导入界面包，即时更新排版与组件外观。',
                  style: TextStyle(color: cs.onSurfaceVariant, height: 1.7),
                ),
                const SizedBox(height: 22),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.palette_outlined, color: cs.primary),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                store.active?.theme.name ?? 'ArcShelf 默认外观',
                                style: const TextStyle(
                                  fontSize: 19,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        const Text('明暗模式沿用设置中的选择。小说阅读器可单独选择扩展配色。'),
                        if (store.active != null) ...[
                          const SizedBox(height: 12),
                          TextButton(
                            onPressed: _busy
                                ? null
                                : () => _run(() => store.activate(null)),
                            child: const Text('恢复默认外观'),
                          ),
                        ],
                        if (store.canUndo)
                          TextButton.icon(
                            onPressed: _busy ? null : () => _run(store.undo),
                            icon: const Icon(Icons.undo),
                            label: const Text('撤销上次更改'),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    FilledButton.icon(
                      onPressed: _busy ? null : _file,
                      icon: const Icon(Icons.file_open_outlined),
                      label: const Text('导入文件'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _busy ? null : _paste,
                      icon: const Icon(Icons.content_paste_rounded),
                      label: const Text('粘贴主题'),
                    ),
                    TextButton.icon(
                      onPressed: () => context.push('/plugins/apk'),
                      icon: const Icon(Icons.explore_outlined),
                      label: const Text('发现更多主题'),
                    ),
                  ],
                ),
                if (_busy)
                  const Padding(
                    padding: EdgeInsets.only(top: 16),
                    child: LinearProgressIndicator(),
                  ),
                if (store.error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: Text(
                      store.error!,
                      style: TextStyle(color: cs.error),
                    ),
                  ),
                const SizedBox(height: 30),
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: const Text('制作界面包'),
                  subtitle: const Text('导出模板 ZIP，编辑后压缩导入，无需改名'),
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final id in ['iphone', 'google'])
                          OutlinedButton.icon(
                            onPressed: _busy
                                ? null
                                : () => _export(UiPackage.starter(id)),
                            icon: const Icon(Icons.file_download_outlined),
                            label: Text(
                              '导出 ${id == 'iphone' ? 'iPhone' : 'Google'} 模板',
                            ),
                          ),
                      ],
                    ),
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: Text(
                        '支持父模板继承与多图层覆盖。更新父模板时，子模板保留自己的修改；缺少依赖或布局无效时保留当前界面。',
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                Text('我的主题', style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 14),
                if (store.records.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 28),
                    child: Column(
                      children: [
                        Icon(
                          Icons.color_lens_outlined,
                          size: 48,
                          color: cs.onSurfaceVariant,
                        ),
                        const SizedBox(height: 16),
                        const Text('还没有添加主题'),
                        const SizedBox(height: 8),
                        const Text('从文件导入，或在插件市场发现独立作者的作品'),
                      ],
                    ),
                  ),
                for (final record in store.records)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 14),
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.all(18),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                for (final color in [
                                  record.theme.light.background,
                                  record.theme.light.seed,
                                  record.theme.dark.background,
                                ])
                                  Padding(
                                    padding: const EdgeInsets.only(right: 7),
                                    child: Container(
                                      width: 30,
                                      height: 30,
                                      decoration: BoxDecoration(
                                        color: color,
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: cs.outlineVariant,
                                        ),
                                      ),
                                    ),
                                  ),
                                const Spacer(),
                                if (store.active?.theme.id == record.theme.id)
                                  Chip(
                                    label: const Text('使用中'),
                                    avatar: Icon(
                                      Icons.check_rounded,
                                      size: 16,
                                      color: cs.primary,
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 14),
                            Text(
                              record.theme.name,
                              style: const TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              '${record.theme.author} · v${record.theme.versionName}',
                              style: TextStyle(color: cs.onSurfaceVariant),
                            ),
                            if (record.package != null)
                              Text(
                                record.package!.parent == null
                                    ? '基础模板：${record.theme.template == 'iphone' ? 'iPhone' : 'Google'}'
                                    : '继承：${record.package!.parent}',
                                style: TextStyle(color: cs.onSurfaceVariant),
                              ),
                            const SizedBox(height: 12),
                            Text(record.theme.description),
                            const SizedBox(height: 14),
                            Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              children: [
                                FilledButton.tonal(
                                  onPressed:
                                      _busy ||
                                          store.active?.theme.id ==
                                              record.theme.id
                                      ? null
                                      : () => _run(
                                          () => store.activate(record.theme.id),
                                        ),
                                  child: const Text('启用'),
                                ),
                                TextButton(
                                  onPressed: () => showThemeExtensionPreview(
                                    context,
                                    record.theme,
                                  ),
                                  child: const Text('预览'),
                                ),
                                TextButton(
                                  onPressed: _busy
                                      ? null
                                      : () => _remove(record),
                                  child: const Text('移除'),
                                ),
                                if (record.package != null)
                                  TextButton(
                                    onPressed: _busy
                                        ? null
                                        : () => _export(record.package!),
                                    child: const Text('导出界面包'),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                const SizedBox(height: 10),
                Text(
                  '更新主题时重新导入作者的新版本，或前往插件市场更新。主题不改变字号、翻页方式和阅读位置。',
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

Future<bool?> showThemeExtensionPreview(
  BuildContext context,
  AppearanceTheme theme, {
  String? actionLabel,
}) => showModalBottomSheet<bool>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (sheet) =>
      ThemeExtensionPreview(theme: theme, actionLabel: actionLabel),
);

/// This scoped Theme never changes the app's active theme before confirmation.
class ThemeExtensionPreview extends StatefulWidget {
  const ThemeExtensionPreview({
    super.key,
    required this.theme,
    this.actionLabel,
  });
  final AppearanceTheme theme;
  final String? actionLabel;
  @override
  State<ThemeExtensionPreview> createState() => _ThemeExtensionPreviewState();
}

class _ThemeExtensionPreviewState extends State<ThemeExtensionPreview> {
  Brightness _brightness = Brightness.light;
  @override
  Widget build(BuildContext context) {
    final theme = widget.theme, reader = widget.theme.readerFor(_brightness);
    return Theme(
      data: ArcShelfTheme.styled(
        InterfaceStyleStore.instance.style,
        _brightness,
        theme,
      ),
      child: Builder(
        builder: (preview) => Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .9,
          ),
          color: Theme.of(preview).colorScheme.surface,
          child: ListView(
            shrinkWrap: true,
            padding: EdgeInsets.fromLTRB(
              24,
              24,
              24,
              24 + MediaQuery.viewPaddingOf(context).bottom,
            ),
            children: [
              Text(
                theme.name,
                style: Theme.of(preview).textTheme.headlineMedium,
              ),
              const SizedBox(height: 6),
              Text(
                '${theme.author} · v${theme.versionName} · ${theme.license}',
              ),
              const SizedBox(height: 18),
              SegmentedButton<Brightness>(
                segments: const [
                  ButtonSegment(
                    value: Brightness.light,
                    icon: Icon(Icons.light_mode_outlined),
                    label: Text('浅色'),
                  ),
                  ButtonSegment(
                    value: Brightness.dark,
                    icon: Icon(Icons.dark_mode_outlined),
                    label: Text('深色'),
                  ),
                ],
                selected: {_brightness},
                onSelectionChanged: (value) =>
                    setState(() => _brightness = value.first),
              ),
              const SizedBox(height: 20),
              if (theme.interface != null) ...[
                OutlinedButton.icon(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => InterfacePagePreview(
                        theme: theme,
                        brightness: _brightness,
                      ),
                    ),
                  ),
                  icon: const Icon(Icons.dashboard_customize_outlined),
                  label: const Text('查看整页布局'),
                ),
                const SizedBox(height: 14),
              ],
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '留一点时间，读喜欢的书',
                        style: Theme.of(preview).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 10),
                      const Text('收藏故事，也收藏每一次安静的阅读。'),
                      const SizedBox(height: 16),
                      FilledButton.icon(
                        onPressed: () {},
                        icon: const Icon(Icons.play_arrow_rounded),
                        label: const Text('继续阅读'),
                      ),
                      const SizedBox(height: 8),
                      const Chip(label: Text('阅读时光')),
                    ],
                  ),
                ),
              ),
              if (reader != null) ...[
                const SizedBox(height: 18),
                Container(
                  padding: const EdgeInsets.all(22),
                  decoration: BoxDecoration(
                    color: reader.background,
                    borderRadius: BorderRadius.circular(22),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '第一章  山间来信',
                        style: TextStyle(
                          color: reader.title,
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        '　　清晨的风穿过窗边，书页轻轻翻动。远处的山色逐渐明亮，新的一天从这里开始。',
                        style: TextStyle(
                          color: reader.text,
                          fontSize: 17,
                          height: 1.85,
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        '阅读配色预览',
                        style: TextStyle(color: reader.secondary, fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 18),
              Text(theme.description),
              const SizedBox(height: 20),
              if (widget.actionLabel != null)
                FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: Text(widget.actionLabel!),
                ),
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('关闭预览'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
