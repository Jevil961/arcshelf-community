import '../widgets/design_ui.dart';

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../core/storage/storage_backend.dart';
import '../models/models.dart';
import '../models/backup_manifest.dart';
import '../services/local_bookshelf.dart';
import '../services/webdav_library.dart';
import '../services/webdav_sync.dart';
import '../widgets/studio_ui.dart';
import '../widgets/common.dart';

class WebDavPage extends StatefulWidget {
  const WebDavPage({super.key});
  @override
  State<WebDavPage> createState() => _WebDavPageState();
}

class _WebDavPageState extends State<WebDavPage> {
  final library = WebDavLibrary.instance;
  String? connection, error;
  String path = '', query = '';
  bool loading = false, opening = false;
  List<DavEntry> entries = [];
  WebDavClient? client;
  int generation = 0;
  @override
  void dispose() {
    client?.cancel.cancel();
    super.dispose();
  }

  Future<void> load(String id, String folder) async {
    final current = ++generation;
    client?.cancel.cancel();
    setState(() {
      connection = id;
      path = folder;
      loading = true;
      error = null;
      query = '';
    });
    try {
      final c = await library.client(id);
      client = c;
      final rows = await c.list(folder);
      if (mounted && current == generation)
        setState(
          () => entries = rows
              .where((e) => e.name != 'ArcShelf-Backup-v1')
              .toList(),
        );
    } catch (e) {
      if (mounted && current == generation) setState(() => error = davError(e));
    } finally {
      if (mounted && current == generation) setState(() => loading = false);
    }
  }

  Future<void> edit([WebDavConnection? value]) async {
    final changed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => _DavConnectionEditor(value: value)),
    );
    if (changed == true && mounted) setState(() {});
  }

  Future<void> remove(WebDavConnection value) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('移除此连接？'),
        content: const Text('本机连接密码将被删除，已下载图书、阅读进度和网盘原件保留。'),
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
    if (ok != true) return;
    try {
      if (WebDavSync.instance.connectionId == value.id)
        await WebDavSync.instance.configure(null);
      await library.removeConnection(value.id);
      if (mounted) setState(() {});
    } catch (e) {
      if (mounted) setState(() => error = davError(e));
    }
  }

  Future<void> open(DavEntry entry) async {
    if (opening || connection == null) return;
    setState(() {
      opening = true;
      error = null;
    });
    try {
      final work = await library.addBook(connection!, entry);
      await LocalBookshelf.save(work.toJson());
      if (mounted)
        context.push(
          '/work/${Uri.encodeComponent(work.source)}/${Uri.encodeComponent(work.workId)}',
        );
    } catch (e) {
      if (mounted) setState(() => error = davError(e));
    } finally {
      if (mounted) setState(() => opening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = entries
        .where((e) => e.name.toLowerCase().contains(query.toLowerCase()))
        .toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('WebDAV 书库'),
        leading: connection == null
            ? null
            : IconButton(
                tooltip: '上一级',
                icon: const Icon(Icons.arrow_back),
                onPressed: () {
                  if (path.isEmpty) {
                    setState(() => connection = null);
                  } else {
                    load(
                      connection!,
                      path.contains('/')
                          ? path.substring(0, path.lastIndexOf('/'))
                          : '',
                    );
                  }
                },
              ),
        actions: [
          IconButton(
            tooltip: connection == null ? '添加连接' : '刷新',
            onPressed: opening
                ? null
                : () => connection == null ? edit() : load(connection!, path),
            icon: Icon(connection == null ? Icons.add : Icons.refresh),
          ),
        ],
      ),
      body: Column(
        children: [
          if (connection != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 8, 22, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        TextButton(
                          onPressed: () => load(connection!, ''),
                          child: Text(
                            library.connections
                                .firstWhere((c) => c.id == connection)
                                .name,
                          ),
                        ),
                        for (
                          var i = 0;
                          i < path.split('/').where((s) => s.isNotEmpty).length;
                          i++
                        )
                          TextButton(
                            onPressed: () => load(
                              connection!,
                              path.split('/').take(i + 1).join('/'),
                            ),
                            child: Text('/ ${path.split('/')[i]}'),
                          ),
                      ],
                    ),
                  ),
                  TextField(
                    onChanged: (v) => setState(() => query = v),
                    decoration: const InputDecoration(
                      hintText: '搜索当前目录',
                      prefixIcon: Icon(Icons.search),
                    ),
                  ),
                  if (path.isNotEmpty)
                    TextButton.icon(
                      onPressed: opening
                          ? null
                          : () => open(
                              DavEntry(
                                path: path,
                                name: path.split('/').last,
                                directory: true,
                              ),
                            ),
                      icon: const Icon(Icons.library_add_outlined),
                      label: const Text('将此文件夹作为一本书添加'),
                    ),
                ],
              ),
            ),
          if (loading || opening) const LinearProgressIndicator(),
          if (opening)
            Padding(
              padding: const EdgeInsets.all(12),
              child: ValueListenableBuilder<(int, int)?>(
                valueListenable: library.transfer,
                builder: (context, value, _) => Text(
                  value == null
                      ? '正在读取图书与目录，首次打开需要缓存文件'
                      : '正在缓存 ${(value.$1 / 1048576).toStringAsFixed(1)} MB${value.$2 > 0 ? ' / ${(value.$2 / 1048576).toStringAsFixed(1)} MB' : ''}',
                ),
              ),
            ),
          if (error != null)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          Expanded(
            child: connection == null
                ? ListView(
                    padding: const EdgeInsets.all(22),
                    children: [
                      const StudioSectionTitle(
                        title: '你的网盘 也是书库',
                        subtitle: '连接后按需浏览，原始文件保持不变',
                      ),
                      const SizedBox(height: 20),
                      if (library.connections.isEmpty)
                        FilledButton.icon(
                          onPressed: () => edit(),
                          icon: const Icon(Icons.add),
                          label: const Text('添加 WebDAV 连接'),
                        ),
                      for (final c in library.connections)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: StudioPanel(
                            padding: EdgeInsets.zero,
                            child: ListTile(
                              leading: const Icon(Icons.cloud_outlined),
                              title: Text(c.name),
                              subtitle: Text(c.base.host),
                              trailing: PopupMenuButton<String>(
                                tooltip: '管理连接',
                                onSelected: (v) =>
                                    v == 'edit' ? edit(c) : remove(c),
                                itemBuilder: (_) => const [
                                  PopupMenuItem(
                                    value: 'edit',
                                    child: Text('编辑连接'),
                                  ),
                                  PopupMenuItem(
                                    value: 'remove',
                                    child: Text('移除连接'),
                                  ),
                                ],
                              ),
                              onTap: () => load(c.id, ''),
                            ),
                          ),
                        ),
                    ],
                  )
                : rows.isEmpty && !loading
                ? Center(child: Text(error == null ? '此目录没有文件' : '请检查连接后刷新'))
                : ListView.builder(
                    itemCount: rows.length,
                    itemBuilder: (context, i) {
                      final e = rows[i];
                      final supported =
                          e.directory ||
                          const [
                            '.txt',
                            '.epub',
                            '.cbz',
                            '.zip',
                          ].any((s) => e.name.toLowerCase().endsWith(s));
                      return ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 22,
                          vertical: 4,
                        ),
                        leading: Icon(
                          e.directory
                              ? Icons.folder_outlined
                              : Icons.description_outlined,
                        ),
                        title: Text(
                          e.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          e.directory
                              ? '文件夹'
                              : supported
                              ? '${(e.size / 1048576).toStringAsFixed(1)} MB'
                              : '暂不支持的格式',
                        ),
                        trailing: e.directory
                            ? const Icon(Icons.chevron_right)
                            : supported
                            ? const Icon(Icons.open_in_new)
                            : null,
                        onTap: opening
                            ? null
                            : e.directory
                            ? () => load(connection!, e.path)
                            : supported
                            ? () => open(e)
                            : null,
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _DavConnectionEditor extends StatefulWidget {
  const _DavConnectionEditor({this.value});
  final WebDavConnection? value;
  @override
  State<_DavConnectionEditor> createState() => _DavConnectionEditorState();
}

class _DavConnectionEditorState extends State<_DavConnectionEditor> {
  final name = TextEditingController(),
      address = TextEditingController(),
      username = TextEditingController(),
      password = TextEditingController();
  late final String id = widget.value?.id ?? storageId();
  bool busy = false, hidden = true;
  String? result;
  @override
  void initState() {
    super.initState();
    name.text = widget.value?.name ?? '';
    address.text = widget.value?.address ?? '';
    username.text = widget.value?.username ?? '';
  }

  @override
  void dispose() {
    for (final c in [name, address, username, password]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> submit(bool test) async {
    FocusScope.of(context).unfocus();
    setState(() {
      busy = true;
      result = null;
    });
    try {
      if (name.text.trim().isEmpty) throw const FormatException('请填写连接名称');
      final c = WebDavConnection(
        id: id,
        name: name.text.trim(),
        address: address.text.trim(),
        username: username.text,
      );
      c.base;
      final secret = password.text.isNotEmpty
          ? password.text
          : await WebDavLibrary.secure.read(key: 'dav_$id');
      if (secret == null) throw const FormatException('请填写网盘应用密码');
      if (test) {
        await WebDavClient(c, secret).list('');
        if (mounted) setState(() => result = '连接成功，可读取目录');
      } else {
        await WebDavLibrary.instance.add(
          c,
          password.text.isEmpty ? null : password.text,
        );
        if (mounted) Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) setState(() => result = davError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.value == null ? '添加连接' : '编辑连接')),
    body: ListView(
      padding: const EdgeInsets.all(22),
      children: [
        TextField(
          controller: name,
          textInputAction: TextInputAction.next,
          decoration: const InputDecoration(
            labelText: '连接名称',
            hintText: '我的书库',
          ),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: address,
          keyboardType: TextInputType.url,
          autocorrect: false,
          decoration: const InputDecoration(
            labelText: 'HTTPS WebDAV 目录地址',
            hintText: 'https://example.com/dav/books/',
          ),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: username,
          autocorrect: false,
          decoration: const InputDecoration(labelText: '用户名'),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: password,
          obscureText: hidden,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            labelText: widget.value == null ? '应用密码' : '应用密码（留空保留）',
            suffixIcon: IconButton(
              onPressed: () => setState(() => hidden = !hidden),
              icon: Icon(
                hidden
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
              ),
            ),
          ),
        ),
        const SizedBox(height: 22),
        if (result != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Text(result!),
          ),
        if (busy) const LinearProgressIndicator(),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: busy ? null : () => submit(false),
          child: const Text('保存连接'),
        ),
        TextButton(
          onPressed: busy ? null : () => submit(true),
          child: const Text('测试连接'),
        ),
        const SizedBox(height: 12),
        const Text('密码保存在设备安全存储中。新设备恢复连接资料后，需要重新输入密码。'),
      ],
    ),
  );
}

class WebDavSyncPage extends StatefulWidget {
  const WebDavSyncPage({super.key});
  @override
  State<WebDavSyncPage> createState() => _WebDavSyncPageState();
}

class _WebDavSyncPageState extends State<WebDavSyncPage> {
  final sync = WebDavSync.instance;
  String query = '';
  Future<void> run(Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(davError(e))));
    }
  }

  Future<void> conflicts() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (sheet) => AnimatedBuilder(
        animation: sync,
        builder: (context, _) => SizedBox(
          height: MediaQuery.sizeOf(context).height * .7,
          child: ListView(
            padding: const EdgeInsets.all(22),
            children: [
              const Text(
                '选择要继续的阅读位置',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 16),
              for (final entry in sync.conflicts.entries) ...[
                for (final option in entry.value)
                  ListTile(
                    leading: const Icon(Icons.bookmark_outline),
                    title: Text(_progressLabel(option)),
                    subtitle: Text(
                      '设备 ${option.clock.keys.map((s) => s.substring(0, 6)).join(' / ')}',
                    ),
                    onTap: () => run(() => sync.resolve(entry.key, option)),
                  ),
                const Divider(),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Future<void> plugins() => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (sheet) => SizedBox(
      height: MediaQuery.sizeOf(sheet).height * .7,
      child: ListView(
        padding: const EdgeInsets.all(22),
        children: [
          const Text(
            '备份的插件清单',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 12),
          const Text('请在插件页面从原仓库重新安装或导入。安装包、连接凭据和信任决定不会自动恢复。'),
          for (final item in sync.pluginReferences.values)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                item['kind'] == 'apk'
                    ? Icons.extension_outlined
                    : Icons.data_object,
              ),
              title: Text('${item['name'] ?? item['package']}'),
              subtitle: Text(
                item['kind'] == 'apk'
                    ? 'APK ${item['version'] ?? ''}'
                    : '${item['origin'] ?? '重新导入 JSON'}',
              ),
            ),
          FilledButton.tonal(
            onPressed: () {
              Navigator.pop(sheet);
              context.push('/plugins');
            },
            child: const Text('管理插件'),
          ),
        ],
      ),
    ),
  );

  String _progressLabel(SyncRecord option) {
    if (option.value is! String) return '此位置已删除';
    final j = jsonDecode(option.value as String) as Map;
    return '章节 ${j['chapter_id']} · 第 ${(j['page_index'] as int? ?? 0) + 1} 页';
  }

  Future<void> history() async {
    final rows = sync.snapshots.values.toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (sheet) => SizedBox(
        height: MediaQuery.sizeOf(sheet).height * .75,
        child: ListView.builder(
          padding: const EdgeInsets.all(16),
          itemCount: rows.length + 1,
          itemBuilder: (context, i) {
            if (i == 0)
              return const Padding(
                padding: EdgeInsets.all(12),
                child: Text(
                  '历史版本 · 保留最近 30 份',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
                ),
              );
            final snapshot = rows[i - 1];
            return ListTile(
              title: Text(
                snapshot.createdAt.toLocal().toString().split('.').first,
              ),
              subtitle: Text(
                '${snapshot.books.length} 部图书 · ${snapshot.records.length} 项记录',
              ),
              trailing: const Icon(Icons.restore),
              onTap: () async {
                final ok = await showDialog<bool>(
                  context: sheet,
                  builder: (dialog) => AlertDialog(
                    title: const Text('恢复这个版本的管理数据？'),
                    content: Text(
                      '包含 ${snapshot.records.length} 项收藏、进度和设置。图书文件按需恢复；正在阅读时不能执行。',
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(dialog, false),
                        child: const Text('取消'),
                      ),
                      FilledButton(
                        onPressed: () => Navigator.pop(dialog, true),
                        child: const Text('恢复'),
                      ),
                    ],
                  ),
                );
                if (ok == true) await run(() => sync.restoreSnapshot(snapshot));
              },
            );
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('同步与备份'),
      actions: [
        IconButton(
          tooltip: '历史版本',
          onPressed: sync.busy ? null : history,
          icon: const Icon(Icons.history),
        ),
      ],
    ),
    body: AnimatedBuilder(
      animation: Listenable.merge([sync, WebDavLibrary.instance]),
      builder: (context, _) {
        final books = sync.cloudBooks.values
            .where(
              (b) => (b['work'] as Map)['title']
                  .toString()
                  .toLowerCase()
                  .contains(query.toLowerCase()),
            )
            .toList();
        return CustomScrollView(
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.all(22),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    StudioPanel(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(Icons.cloud_done_outlined, size: 32),
                          const SizedBox(height: 12),
                          Text(
                            sync.status,
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          if (sync.lastSuccess != null)
                            Text(
                              '上次成功 ${sync.lastSuccess!.toLocal().toString().split('.').first}',
                            ),
                          if (sync.busy) ...[
                            const SizedBox(height: 12),
                            const LinearProgressIndicator(),
                          ],
                          if (sync.error != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 12),
                              child: Text(
                                sync.error!,
                                style: TextStyle(
                                  color: Theme.of(context).colorScheme.error,
                                ),
                              ),
                            ),
                          if (sync.warning != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 12),
                              child: Text(sync.warning!),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 18),
                    DropdownButtonFormField<String>(
                      initialValue:
                          WebDavLibrary.instance.connections.any(
                            (c) => c.id == sync.connectionId,
                          )
                          ? sync.connectionId
                          : null,
                      decoration: const InputDecoration(labelText: '备份目的地'),
                      items: [
                        for (final c in WebDavLibrary.instance.connections)
                          DropdownMenuItem(value: c.id, child: Text(c.name)),
                      ],
                      onChanged: sync.busy
                          ? null
                          : (v) => run(() => sync.configure(v)),
                    ),
                    if (WebDavLibrary.instance.connections.isEmpty)
                      TextButton(
                        onPressed: () => context.push('/webdav'),
                        child: const Text('先添加 WebDAV 连接'),
                      ),
                    DesignSwitchTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('自动同步与完整备份'),
                      subtitle: const Text('包含全部本地图书；新设备按需恢复正文'),
                      value: sync.connectionId != null && sync.automatic,
                      onChanged: sync.busy
                          ? null
                          : (v) => run(
                              () => sync.configure(
                                sync.connectionId ??
                                    WebDavLibrary
                                        .instance
                                        .connections
                                        .firstOrNull
                                        ?.id,
                                automatic: v,
                              ),
                            ),
                    ),
                    DesignSwitchTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('图书备份仅 Wi-Fi'),
                      value: sync.wifiOnly,
                      onChanged: sync.busy
                          ? null
                          : (v) => run(
                              () => sync.configure(
                                sync.connectionId,
                                onlyWifi: v,
                              ),
                            ),
                    ),
                    const Text('备份通过 HTTPS 传输，不另加密。连接密码、APK 安装包和信任授权不会上传。'),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: sync.connectionId == null
                          ? null
                          : sync.busy
                          ? sync.pause
                          : () => run(() => sync.synchronize()),
                      icon: Icon(sync.busy ? Icons.pause : Icons.sync),
                      label: Text(sync.busy ? '暂停任务' : '立即同步'),
                    ),
                    if (sync.conflicts.isNotEmpty)
                      TextButton.icon(
                        onPressed: conflicts,
                        icon: const Icon(Icons.merge_type),
                        label: Text('${sync.conflicts.length} 个阅读位置待选择'),
                      ),
                    if (sync.pluginReferences.isNotEmpty)
                      TextButton.icon(
                        onPressed: plugins,
                        icon: const Icon(Icons.extension_outlined),
                        label: Text('恢复插件 · ${sync.pluginReferences.length} 项'),
                      ),
                    const SizedBox(height: 24),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '备份图书 ${books.length}',
                            style: const TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: sync.busy || books.isEmpty
                              ? null
                              : () => run(sync.restoreAll),
                          child: const Text('恢复全部'),
                        ),
                      ],
                    ),
                    TextField(
                      onChanged: (v) => setState(() => query = v),
                      decoration: const InputDecoration(
                        hintText: '搜索备份图书',
                        prefixIcon: Icon(Icons.search),
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                ),
              ),
            ),
            SliverList.builder(
              itemCount: books.length,
              itemBuilder: (context, i) {
                final b = books[i];
                final w = Work.fromJson(
                  Map<String, dynamic>.from(b['work'] as Map),
                );
                return ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 22,
                    vertical: 6,
                  ),
                  leading: b['cover'] is Map
                      ? ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: SizedBox(
                            width: 40,
                            height: 56,
                            child: ProtectedImage(
                              ticketOrUrl:
                                  'file://${sync.blobRef(Map<String, dynamic>.from(b['cover'] as Map))}',
                              fit: BoxFit.cover,
                            ),
                          ),
                        )
                      : Icon(
                          w.contentType == ContentType.novel
                              ? Icons.menu_book_outlined
                              : Icons.auto_stories_outlined,
                        ),
                  title: Text(w.title),
                  subtitle: Text(
                    '${(b['chapters'] as List).length} 章 · 正文按需恢复',
                  ),
                  trailing: IconButton(
                    tooltip: '恢复图书',
                    icon: const Icon(Icons.download_outlined),
                    onPressed: sync.busy
                        ? null
                        : () => run(() => sync.restoreBook(b)),
                  ),
                  onTap: () => context.push(
                    '/work/${Uri.encodeComponent(w.source)}/${Uri.encodeComponent(w.workId)}',
                  ),
                );
              },
            ),
            const SliverToBoxAdapter(child: SizedBox(height: 24)),
          ],
        );
      },
    ),
  );
}
