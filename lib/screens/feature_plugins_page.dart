import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_selector/file_selector.dart';

import '../models/feature_plugin.dart';
import '../services/feature_notes.dart';
import '../stores/feature_plugin_store.dart';

void featureMessage(BuildContext context, Object error) {
  if (!context.mounted) return;
  final message = error is StateError
      ? error.message.toString()
      : error is PlatformException && error.code == 'INSTALL_PERMISSION'
      ? '请允许来自 ArcShelf 的安装，然后重新选择安装包继续安装'
      : error is FormatException
      ? error.message
      : '操作未完成，请检查插件或重试';
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
}

Future<bool> _confirm(
  BuildContext context,
  String title,
  String text, {
  String accept = '继续',
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(child: SelectableText(text)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(accept),
          ),
        ],
      ),
    ) ==
    true;

Future<void> confirmFeatureInstall(
  BuildContext context,
  FeaturePlugin p,
) async {
  if (!await _confirm(
    context,
    '安装 ${p.name}',
    '${p.actions.length} 项功能 · ${p.versionName}\n作者 ${p.author}\n\n${p.descriptor['description'] ?? ''}\n\nAndroid 权限\n${p.androidPermissions.isEmpty ? '无额外权限' : p.androidPermissions.join('\n')}\n\n作者证书 SHA-256\n${p.certificate}\n\n仅从你信任的作者安装。安装后还需在功能扩展中确认作者，并分别授权动作。',
    accept: '打开系统安装器',
  ))
    return;
  await FeaturePluginStore.instance.install(p);
}

class FeaturePluginsPage extends StatefulWidget {
  const FeaturePluginsPage({
    super.key,
    this.invocation = const FeatureInvocation(),
  });
  final FeatureInvocation invocation;
  @override
  State<FeaturePluginsPage> createState() => _FeaturePluginsPageState();
}

class _FeaturePluginsPageState extends State<FeaturePluginsPage> {
  final store = FeaturePluginStore.instance;
  String query = '';
  int tab = 0;
  bool busy = false;
  @override
  void initState() {
    super.initState();
    store.start();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await store.start();
      final requested = widget.invocation.action;
      if (!mounted || requested == null) return;
      final parts = requested.split('/');
      if (parts.length != 2) return;
      final plugin = store.find(parts.first);
      final action = plugin?.actions
          .where((a) => a.id == parts.last)
          .firstOrNull;
      if (plugin != null && action != null)
        await _guard(() => _action(plugin, action));
    });
  }

  Future<void> _guard(Future<void> Function() action) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await action();
    } catch (e) {
      if (mounted) featureMessage(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _ready(FeaturePlugin p) async {
    if (p.minHostBuild > store.clientBuild)
      throw StateError('请先升级 ArcShelf 再使用此插件');
    if (!store.trusted(p)) {
      if (!await _confirm(
        context,
        '确认插件作者',
        '${p.name} · ${p.author}\n\n证书 SHA-256\n${p.certificate}\n\nAPK SHA-256\n${p.sha256}\n\nAndroid 权限\n${p.androidPermissions.isEmpty ? '无额外权限' : p.androidPermissions.join('\n')}\n\n插件是独立 Android 应用，可能访问网络或申请系统权限。宿主的数据授权只控制主动交给它的内容，不代替 Android 权限管理。',
        accept: '信任此版本',
      ))
        return;
      await store.trust(p);
    }
    if (!store.enabled(p)) await store.setEnabled(p, true);
    if (p.stopped) await store.activate(p);
  }

  Future<void> _action(FeaturePlugin p, FeatureAction a) async {
    await _ready(p);
    final current = store.find(p.package);
    if (current == null || !store.usable(current) || !mounted) return;
    final action = current.actions.where((e) => e.id == a.id).firstOrNull;
    if (action == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => FeatureActionPage(
          plugin: current,
          action: action,
          invocation: widget.invocation,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: store,
    builder: (context, _) {
      final plugins = store.installed
          .where(
            (p) =>
                query.isEmpty ||
                '${p.name} ${p.author} ${p.actions.map((a) => a.title).join(' ')}'
                    .toLowerCase()
                    .contains(query.toLowerCase()),
          )
          .toList();
      return Scaffold(
        appBar: AppBar(
          title: const Text('功能扩展'),
          actions: [
            IconButton(
              tooltip: '安装功能 APK',
              onPressed: busy
                  ? null
                  : () => _guard(() async {
                      final p = await store.pick();
                      if (p != null && mounted)
                        await confirmFeatureInstall(context, p);
                    }),
              icon: const Icon(Icons.add_rounded),
            ),
            IconButton(
              tooltip: '刷新',
              onPressed: store.scanning ? null : store.scan,
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: SegmentedButton<int>(
                segments: const [
                  ButtonSegment(value: 0, label: Text('工具')),
                  ButtonSegment(value: 1, label: Text('任务')),
                  ButtonSegment(value: 2, label: Text('笔记')),
                ],
                selected: {tab},
                onSelectionChanged: (v) => setState(() => tab = v.single),
              ),
            ),
            if (store.scanning || busy) const LinearProgressIndicator(),
            if (store.error != null)
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(store.error!),
              ),
            if (widget.invocation.action != null &&
                !store.installed.any(
                  (p) => p.actions.any(
                    (a) => '${p.package}/${a.id}' == widget.invocation.action,
                  ),
                ))
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Text('此界面绑定的功能尚未安装或已移除。请选择对应的功能 APK；原有阅读功能仍可使用。'),
              ),
            Expanded(
              child: tab == 2
                  ? const FeatureNotesPanel()
                  : tab == 1
                  ? _tasks()
                  : Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: TextField(
                            decoration: const InputDecoration(
                              hintText: '搜索工具或作者',
                              prefixIcon: Icon(Icons.search),
                            ),
                            onChanged: (s) => setState(() => query = s),
                          ),
                        ),
                        Expanded(
                          child: plugins.isEmpty
                              ? Center(
                                  child: Padding(
                                    padding: const EdgeInsets.all(32),
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(
                                          Icons.extension_outlined,
                                          size: 48,
                                        ),
                                        const SizedBox(height: 16),
                                        Text(
                                          query.isEmpty
                                              ? '安装插件，扩展阅读的可能'
                                              : '没有匹配的工具',
                                          style: Theme.of(context)
                                              .textTheme
                                              .titleMedium,
                                        ),
                                        const SizedBox(height: 8),
                                        const Text(
                                          '笔记、文字工具、格式转换和朗读等功能由独立 APK 提供。书源插件仍在插件页面管理。',
                                          textAlign: TextAlign.center,
                                        ),
                                        const SizedBox(height: 18),
                                        FilledButton.tonalIcon(
                                          onPressed: busy
                                              ? null
                                              : () => _guard(() async {
                                                  final p = await store.pick();
                                                  if (p != null && mounted)
                                                    await confirmFeatureInstall(
                                                      context,
                                                      p,
                                                    );
                                                }),
                                          icon: const Icon(Icons.folder_open),
                                          label: const Text('选择功能 APK'),
                                        ),
                                      ],
                                    ),
                                  ),
                                )
                              : ListView.builder(
                                  padding: const EdgeInsets.all(16),
                                  itemCount: plugins.length,
                                  itemBuilder: (_, i) => _plugin(plugins[i]),
                                ),
                        ),
                      ],
                    ),
            ),
          ],
        ),
      );
    },
  );
  Widget _plugin(FeaturePlugin p) {
    final preferred = widget.invocation.action;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                p.icon == null
                    ? const Icon(Icons.extension_rounded, size: 32)
                    : Image.memory(p.icon!, width: 36, height: 36),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        p.name,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      Text(
                        '${p.author} · ${p.versionName} · ${p.actions.length} 项功能',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                PopupMenuButton<String>(
                  onSelected: (v) => _guard(() async {
                    if (v == 'toggle')
                      await store.setEnabled(p, !store.enabled(p));
                    if (v == 'revoke') await store.revoke(p);
                    if (v == 'uninstall' &&
                        mounted &&
                        await _confirm(
                          context,
                          '卸载 ${p.name}',
                          '已保存的笔记会继续保留。',
                          accept: '卸载',
                        ))
                      await store.uninstall(p);
                  }),
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: 'toggle',
                      child: Text(store.enabled(p) ? '停用插件' : '启用插件'),
                    ),
                    const PopupMenuItem(
                      value: 'revoke',
                      child: Text('撤销信任与授权'),
                    ),
                    const PopupMenuItem(value: 'uninstall', child: Text('卸载')),
                  ],
                ),
              ],
            ),
            if (!store.usable(p))
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  p.minHostBuild > store.clientBuild
                      ? '需要更新 ArcShelf 后使用'
                      : !store.enabled(p)
                      ? '已停用'
                      : !store.trusted(p)
                      ? '请确认当前版本的作者与权限'
                      : '首次使用需要激活',
                ),
              ),
            const SizedBox(height: 10),
            for (final a in p.actions.where(
              (a) =>
                  query.isEmpty ||
                  '${p.name} ${a.title} ${p.author}'.toLowerCase().contains(
                    query.toLowerCase(),
                  ),
            ))
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  preferred == '${p.package}/${a.id}'
                      ? Icons.star_rounded
                      : _categoryIcon(a.category),
                ),
                title: Text(a.title),
                subtitle: a.description.isEmpty
                    ? null
                    : Text(
                        a.description,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                trailing: const Icon(Icons.chevron_right),
                onTap: busy ? null : () => _guard(() => _action(p, a)),
              ),
          ],
        ),
      ),
    );
  }

  IconData _categoryIcon(String value) => switch (value) {
    'notes' => Icons.note_alt_outlined,
    'speech' => Icons.volume_up_outlined,
    'convert' => Icons.file_present_outlined,
    _ => Icons.text_fields_rounded,
  };
  Widget _tasks() => Column(
    children: [
      ListTile(
        title: Text('${store.tasks.where((e) => !e.terminal).length} 个进行中'),
        trailing: TextButton(
          onPressed: store.clearFinished,
          child: const Text('清除已结束'),
        ),
      ),
      Expanded(
        child: store.tasks.isEmpty
            ? const Center(child: Text('还没有运行任务'))
            : ListView.builder(
                itemCount: store.tasks.length,
                itemBuilder: (_, index) {
                  final t = store.tasks.reversed.elementAt(index);
                  return ListTile(
                    title: Text(t.action.title),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(t.message),
                        if (!t.terminal)
                          LinearProgressIndicator(
                            value: t.progress == 0 ? null : t.progress,
                          ),
                      ],
                    ),
                    trailing: !t.terminal
                        ? IconButton(
                            tooltip: '取消任务',
                            onPressed: () => store.cancel(t),
                            icon: const Icon(Icons.close),
                          )
                        : const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => FeatureTaskPage(task: t),
                      ),
                    ),
                  );
                },
              ),
      ),
    ],
  );
}

class FeatureActionPage extends StatefulWidget {
  const FeatureActionPage({
    super.key,
    required this.plugin,
    required this.action,
    required this.invocation,
  });
  final FeaturePlugin plugin;
  final FeatureAction action;
  final FeatureInvocation invocation;
  @override
  State<FeatureActionPage> createState() => _FeatureActionPageState();
}

class _FeatureActionPageState extends State<FeatureActionPage> {
  FeatureInput? input;
  late final text = TextEditingController(text: widget.invocation.text);
  final fields = <String, TextEditingController>{};
  final values = <String, dynamic>{};
  bool busy = false;
  @override
  void initState() {
    super.initState();
    for (final f in widget.action.fields) {
      if (f.type == 'boolean') {
        values[f.id] = false;
      } else if (f.type == 'enum') {
        values[f.id] = f.options.first;
      } else {
        fields[f.id] = TextEditingController();
      }
    }
  }

  @override
  void dispose() {
    text.dispose();
    for (final c in fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.action.title)),
    body: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text(widget.action.description),
        const SizedBox(height: 16),
        if (widget.invocation.context['title'] is String)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.menu_book_outlined),
            title: Text(widget.invocation.context['title'] as String),
            subtitle: Text(
              widget.invocation.context['chapter_title']?.toString() ?? '当前作品',
            ),
          ),
        if (widget.action.permissions.contains('selection.read'))
          TextField(
            controller: text,
            minLines: 5,
            maxLines: 12,
            decoration: const InputDecoration(
              labelText: '交给插件的文字',
              hintText: '粘贴文字，或从阅读器打开此工具',
              alignLabelWithHint: true,
            ),
          ),
        if (widget.action.permissions.contains('files.read'))
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.insert_drive_file_outlined),
            title: Text(input?.name ?? '选择本次使用的文件'),
            subtitle: const Text('最多 1 MB · 仅向此插件临时开放这个文件'),
            trailing: const Icon(Icons.folder_open),
            onTap: busy
                ? null
                : () async {
                    try {
                      final file = await openFile();
                      if (file == null) return;
                      if (await file.length() > 1024 * 1024)
                        throw StateError('文件超过 1 MB，请选择较小的文件');
                      final selected = FeatureInput(
                        file.name,
                        file.mimeType ?? 'application/octet-stream',
                        await file.readAsBytes(),
                      );
                      if (mounted) setState(() => input = selected);
                    } catch (e) {
                      if (context.mounted) featureMessage(context, e);
                    }
                  },
          ),
        const SizedBox(height: 12),
        for (final f in widget.action.fields)
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: f.type == 'boolean'
                ? SwitchListTile(
                    title: Text(f.label),
                    value: values[f.id] == true,
                    onChanged: (v) => setState(() => values[f.id] = v),
                  )
                : f.type == 'enum'
                ? DropdownButtonFormField<String>(
                    initialValue: values[f.id] as String,
                    decoration: InputDecoration(labelText: f.label),
                    items: f.options
                        .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                        .toList(),
                    onChanged: (v) => values[f.id] = v,
                  )
                : TextField(
                    controller: fields[f.id],
                    maxLines: f.type == 'multiline' ? 4 : 1,
                    keyboardType: f.type == 'number'
                        ? const TextInputType.numberWithOptions(decimal: true)
                        : TextInputType.text,
                    decoration: InputDecoration(
                      labelText: '${f.label}${f.required ? '（必填）' : ''}',
                    ),
                  ),
          ),
        Text(
          widget.action.permissions.isEmpty
              ? '此动作无需读取宿主数据'
              : widget.action.permissions
                    .map((e) => featurePermissions[e]!)
                    .join('\n'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 20),
        FilledButton.icon(
          onPressed: busy ? null : _run,
          icon: const Icon(Icons.play_arrow_rounded),
          label: const Text('运行'),
        ),
      ],
    ),
  );
  Future<void> _run() async {
    setState(() => busy = true);
    try {
      final store = FeaturePluginStore.instance;
      if (!store.granted(widget.plugin, widget.action)) {
        if (!await _confirm(
          context,
          '允许此动作访问数据',
          '${widget.plugin.name} · ${widget.action.title}\n\n${widget.action.permissions.map((e) => featurePermissions[e]!).join('\n')}\n\n仅发送本页提供的文字和已声明的作品信息。不发送账号、密码、Cookie、整库文件或目录授权。更新插件后需重新确认。',
          accept: '允许此版本',
        ))
          return;
        await store.grant(widget.plugin, widget.action);
      }
      for (final f in widget.action.fields) {
        if (fields.containsKey(f.id))
          values[f.id] = f.type == 'number'
              ? num.tryParse(fields[f.id]!.text)
              : fields[f.id]!.text;
      }
      final task = store.submit(widget.plugin, widget.action, values, {
        ...widget.invocation.context,
        'text': text.text,
      }, input: input);
      if (mounted)
        await Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => FeatureTaskPage(task: task)),
        );
    } catch (e) {
      if (mounted) featureMessage(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }
}

Future<void> exportFeatureFile(
  String name,
  String mime,
  Uint8List bytes,
) async {
  await const MethodChannel('arcshelf/document_storage').invokeMethod<dynamic>(
    'saveFeatureFile',
    {'name': name, 'mime': mime, 'bytes': bytes},
  );
}

class FeatureTaskPage extends StatelessWidget {
  const FeatureTaskPage({super.key, required this.task});
  final FeatureTask task;
  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: FeaturePluginStore.instance,
    builder: (context, _) {
      final result = task.result;
      return Scaffold(
        appBar: AppBar(title: Text(task.action.title)),
        body: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(task.message, style: Theme.of(context).textTheme.titleMedium),
            if (!task.terminal) ...[
              const SizedBox(height: 16),
              LinearProgressIndicator(
                value: task.progress == 0 ? null : task.progress,
              ),
              TextButton(
                onPressed: () => FeaturePluginStore.instance.cancel(task),
                child: const Text('取消任务'),
              ),
            ],
            if (result != null) ...[
              const SizedBox(height: 16),
              Text(
                result.title,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              if (result.note != null)
                const ListTile(
                  leading: Icon(Icons.check_circle_outline),
                  title: Text('已保存到本机笔记'),
                ),
              if (result.text.isNotEmpty) ...[
                const SizedBox(height: 12),
                SelectableText(result.text),
                TextButton.icon(
                  icon: const Icon(Icons.copy_outlined),
                  label: const Text('复制结果'),
                  onPressed: () =>
                      Clipboard.setData(ClipboardData(text: result.text)),
                ),
              ],
              for (final item in result.items)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: SelectableText(item),
                ),
              if (result.attachment != null)
                FilledButton.tonalIcon(
                  icon: const Icon(Icons.save_alt),
                  label: Text('保存 ${result.attachment!['name']}'),
                  onPressed: () async {
                    try {
                      await exportFeatureFile(
                        result.attachment!['name'] as String,
                        result.attachment!['mime'] as String,
                        base64Decode(result.attachment!['base64'] as String),
                      );
                    } catch (e) {
                      if (context.mounted) featureMessage(context, e);
                    }
                  },
                ),
            ],
          ],
        ),
      );
    },
  );
}

class FeatureNotesPanel extends StatefulWidget {
  const FeatureNotesPanel({super.key});
  @override
  State<FeatureNotesPanel> createState() => _FeatureNotesPanelState();
}

class _FeatureNotesPanelState extends State<FeatureNotesPanel> {
  final notes = <Map<String, Object?>>[];
  bool loading = false, more = true;
  String query = '', error = '';
  int generation = 0;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool reset = false}) async {
    if (!mounted) return;
    if (reset) {
      generation++;
      notes.clear();
      more = true;
    }
    if (loading && !reset) return;
    final current = generation;
    setState(() {
      loading = true;
      error = '';
    });
    try {
      final next = await FeatureNotes.instance.list(
        offset: notes.length,
        query: query,
      );
      if (!mounted || current != generation) return;
      setState(() {
        notes.addAll(next);
        more = next.length == 50;
      });
    } catch (_) {
      if (mounted && current == generation)
        setState(() => error = '笔记读取失败，请重试');
    } finally {
      if (mounted && current == generation) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: TextField(
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.search),
            hintText: '搜索本机笔记',
          ),
          onSubmitted: (v) {
            query = v;
            _load(reset: true);
          },
        ),
      ),
      Expanded(
        child: ListView.builder(
          padding: const EdgeInsets.all(12),
          itemCount: notes.length + 1,
          itemBuilder: (_, index) {
            if (index == notes.length)
              return Padding(
                padding: const EdgeInsets.all(16),
                child: loading
                    ? const Center(child: CircularProgressIndicator())
                    : TextButton(
                        onPressed: () => _load(reset: error.isNotEmpty),
                        child: Text(
                          error.isNotEmpty
                              ? error
                              : notes.isEmpty
                              ? '还没有笔记'
                              : more
                              ? '加载更多'
                              : '已显示全部',
                        ),
                      ),
              );
            final n = notes[index];
            return ListTile(
              leading: const Icon(Icons.note_outlined),
              title: Text(n['title'] as String),
              subtitle: Text(
                n['text'] as String,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              onTap: () => showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                builder: (sheet) => SafeArea(
                  child: DraggableScrollableSheet(
                    expand: false,
                    initialChildSize: .7,
                    builder: (_, controller) => ListView(
                      controller: controller,
                      padding: const EdgeInsets.all(20),
                      children: [
                        Text(
                          n['title'] as String,
                          style: Theme.of(sheet).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 14),
                        SelectableText(n['text'] as String),
                        const SizedBox(height: 16),
                        Wrap(
                          spacing: 12,
                          children: [
                            TextButton.icon(
                              icon: const Icon(Icons.copy),
                              label: const Text('复制'),
                              onPressed: () => Clipboard.setData(
                                ClipboardData(text: n['text'] as String),
                              ),
                            ),
                            TextButton.icon(
                              icon: const Icon(Icons.save_alt),
                              label: const Text('导出'),
                              onPressed: () async {
                                try {
                                  await exportFeatureFile(
                                    'ArcShelf-note-${n['id']}.md',
                                    'text/markdown',
                                    Uint8List.fromList(
                                      utf8.encode(
                                        '# ${n['title']}\n\n${n['text']}',
                                      ),
                                    ),
                                  );
                                } catch (e) {
                                  if (sheet.mounted) featureMessage(sheet, e);
                                }
                              },
                            ),
                            TextButton.icon(
                              icon: const Icon(Icons.delete_outline),
                              label: const Text('删除'),
                              onPressed: () async {
                                if (!await _confirm(
                                  sheet,
                                  '删除笔记',
                                  '此操作仅删除这条本机笔记。',
                                  accept: '删除',
                                ))
                                  return;
                                try {
                                  await FeatureNotes.instance.delete(
                                    n['id'] as int,
                                  );
                                  if (sheet.mounted) Navigator.pop(sheet);
                                  await _load(reset: true);
                                } catch (e) {
                                  if (sheet.mounted) featureMessage(sheet, e);
                                }
                              },
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    ],
  );
}
