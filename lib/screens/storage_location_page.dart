import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/storage/offline_store.dart';
import '../core/storage/storage_backend.dart';
import '../services/webdav_library.dart';
import '../services/device_conditions.dart';
import '../stores/download_store.dart';
import '../stores/library_store.dart';
import '../widgets/studio_ui.dart';

Future<bool> ensureDownloadLocation(BuildContext context) async {
  if ((await SharedPreferences.getInstance()).getBool(
        'download_location_confirmed_v1',
      ) ==
      true)
    return true;
  if (!context.mounted) return false;
  final result = await showModalBottomSheet<bool>(
    context: context,
    useSafeArea: true,
    showDragHandle: true,
    builder: (sheet) => Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            '下载保存在哪里',
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 12),
          Text(StorageLocations.instance.current.name),
          const SizedBox(height: 18),
          FilledButton(
            onPressed: () => Navigator.pop(sheet, true),
            child: const Text('使用这个位置'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(sheet, false),
            child: const Text('选择其他文件夹'),
          ),
        ],
      ),
    ),
  );
  if (result == true) {
    await StorageLocations.instance.select(StorageLocations.instance.current);
    return true;
  }
  if (result == false && context.mounted) {
    await context.push('/storage/location');
    return (await SharedPreferences.getInstance()).getBool(
          'download_location_confirmed_v1',
        ) ==
        true;
  }
  return false;
}

class StorageLocationPage extends StatefulWidget {
  const StorageLocationPage({super.key});
  @override
  State<StorageLocationPage> createState() => _StorageLocationPageState();
}

class _StorageLocationPageState extends State<StorageLocationPage> {
  bool busy = false, cancelled = false;
  String? status, error;
  Future<void> select(StorageLocation location) async {
    if (busy) return;
    final move = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text('使用${location.name}'),
        content: const Text('迁移现有图书会先复制并校验。只用于新下载时，旧位置的图书仍可阅读。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('仅用于新下载'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('迁移现有内容'),
          ),
        ],
      ),
    );
    if (move == null || !mounted) return;
    setState(() {
      busy = true;
      cancelled = false;
      error = null;
      status = '准备存储位置';
    });
    final manager = StorageLocations.instance;
    manager.busy = true;
    try {
      final downloads = context.read<DownloadStore>();
      for (final task in downloads.activeTasks.toList()) {
        await downloads.pause(task.id);
      }
      if (downloads.runningCount > 0) throw StateError('正在暂停下载，请稍后再更换目录');
      final store = OfflineStore.instance;
      await store.pinLegacyPaths();
      if (move) {
        final works = await store.listWorks();
        for (var i = 0; i < works.length; i++) {
          if (cancelled) throw StateError('已取消迁移，已完成的迁移和原图书均保留');
          final w = works[i];
          await store.relocateWork(
            w.source,
            w.workId,
            location,
            cancelled: () => cancelled,
            progress: (v) {
              if (mounted)
                setState(
                  () => status = '${i + 1}/${works.length} · ${w.title}\n$v',
                );
            },
          );
        }
      }
      await manager.select(location);
      await store.applyRootPath(
        location.documentTree
            ? await OfflineStore.defaultRootPath()
            : location.root,
      );
      await LibraryStore.instance.refresh();
      if (mounted) setState(() => status = '保存位置已更新');
    } catch (e) {
      if (mounted) setState(() => error = davError(e));
    } finally {
      manager.busy = false;
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('保存位置')),
    body: AnimatedBuilder(
      animation: StorageLocations.instance,
      builder: (context, _) => ListView(
        padding: const EdgeInsets.all(22),
        children: [
          const Text('选择文件夹即可授权，无需填写路径', style: TextStyle(fontSize: 16)),
          const SizedBox(height: 18),
          StudioPanel(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                for (final l in StorageLocations.instance.locations)
                  ListTile(
                    leading: Icon(
                      l.documentTree
                          ? Icons.folder_shared_outlined
                          : Icons.phone_android_outlined,
                    ),
                    title: Text(l.name),
                    subtitle: FutureBuilder<bool>(
                      future: StorageLocations.instance.available(l),
                      builder: (context, state) => Text(
                        state.data == false
                            ? '位置不可用，请重新连接或授权'
                            : l.documentTree
                            ? '系统授权文件夹'
                            : '应用专属目录',
                      ),
                    ),
                    trailing: l.id == StorageLocations.instance.currentId
                        ? const Icon(Icons.check_circle)
                        : const Icon(Icons.chevron_right),
                    onTap: busy ? null : () => select(l),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          FutureBuilder<DeviceConditionsSnapshot>(
            future: DeviceConditions.current(
              path: StorageLocations.instance.current.documentTree
                  ? ''
                  : StorageLocations.instance.current.root,
            ),
            builder: (context, state) => Text(
              state.data == null || state.data!.availableBytes < 0
                  ? '可用空间由存储服务提供方管理'
                  : '${StorageLocations.instance.current.documentTree ? '设备暂存空间' : '可用空间'} ${(state.data!.availableBytes / 1073741824).toStringAsFixed(1)} GB',
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.tonalIcon(
            onPressed: busy
                ? null
                : () async {
                    try {
                      final l = await StorageLocations.instance.pick();
                      if (l != null) await select(l);
                    } catch (e) {
                      if (mounted) setState(() => error = davError(e));
                    }
                  },
            icon: const Icon(Icons.create_new_folder_outlined),
            label: const Text('选择系统文件夹'),
          ),
          if (busy) ...[
            const SizedBox(height: 20),
            const LinearProgressIndicator(),
            TextButton(
              onPressed: () => setState(() => cancelled = true),
              child: const Text('取消迁移'),
            ),
          ],
          if (status != null)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Text(status!),
            ),
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Text(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          const SizedBox(height: 20),
          const Text('更换保存位置不会更改作品或阅读进度。系统限制无法选择的根目录，请在其他位置新建 ArcShelf 文件夹。'),
        ],
      ),
    ),
  );
}
