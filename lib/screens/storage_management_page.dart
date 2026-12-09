import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/session.dart';
import '../services/browsing_cache_service.dart';
import '../stores/content_store.dart';
import '../stores/reader_store.dart';
import '../widgets/studio_ui.dart';

class StorageManagementPage extends StatefulWidget {
  const StorageManagementPage({super.key, this.service});
  final BrowsingCacheService? service;
  @override
  State<StorageManagementPage> createState() => _StorageManagementPageState();
}

class _StorageManagementPageState extends State<StorageManagementPage> {
  late final service =
      widget.service ??
      BrowsingCacheService(
        content: context.read<ContentStore>(),
        reader: context.read<ReaderStore>(),
      );
  BrowsingCacheUsage? _usage;
  String? _error, _result;
  bool _loading = true, _busy = false, _images = true, _pages = true;
  bool _dav = true;
  bool _market = true;
  @override
  void initState() {
    super.initState();
    _inspect();
  }

  Future<void> _inspect() async {
    try {
      final usage = await service.inspect();
      if (mounted) {
        setState(() {
          _usage = usage;
          _error = null;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _error = '暂时无法统计缓存，请重试');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _clear() async {
    if (_busy || (!_images && !_pages && !_dav && !_market)) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('清理所选缓存？'),
        content: const Text('清理后，浏览图片和页面资料会在需要时重新加载。离线图书、收藏、阅读进度及插件配置会保留。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('清理'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _busy = true;
      _error = _result = null;
    });
    try {
      final result = await service.clear(
        clearImages: _images,
        clearPages: _pages,
        clearWebDav: _dav,
        clearMarket: _market,
      );
      if (mounted) {
        setState(() {
          _result = result.completed.isEmpty
              ? null
              : '已清理${result.completed.join('、')}';
          _error = result.failed.isEmpty
              ? null
              : '${result.failed.join('、')}清理未完成，请重试';
        });
      }
      await _inspect();
      // Keep a partial cleanup failure visible after refreshing usage.
      if (mounted && result.failed.isNotEmpty) {
        setState(() => _error = '${result.failed.join('、')}清理未完成，请重试');
      }
    } catch (_) {
      if (mounted) setState(() => _error = '清理未完成，请重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _clearSearch() async {
    final session = context.read<AppSession>();
    final yes = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('清空搜索记录？'),
        content: const Text('不会删除阅读足迹、收藏或阅读进度'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    try {
      await session.clearSearchHistory();
      if (mounted) setState(() => _result = '搜索记录已清空');
    } catch (_) {
      if (mounted) setState(() => _error = '搜索记录清空失败，请重试');
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final historyCount = context.select(
      (AppSession session) => session.searchHistory.length,
    );
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('缓存管理'),
          actions: [
            IconButton(
              tooltip: '重新统计',
              onPressed: _busy ? null : _inspect,
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(22, 14, 22, 36),
              children: [
                const Text(
                  '给书库留些空间',
                  style: TextStyle(
                    fontSize: 29,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -.7,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  '按需清理浏览过程中留下的临时内容',
                  style: TextStyle(height: 1.7, color: cs.onSurfaceVariant),
                ),
                const SizedBox(height: 24),
                StudioPanel(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('已统计的磁盘缓存'),
                      const SizedBox(height: 10),
                      Text(
                        _loading ? '统计中' : cacheSizeLabel(_usage?.knownBytes),
                        style: const TextStyle(
                          fontSize: 34,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (_usage?.imageError != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(
                            _usage!.imageError!,
                            style: TextStyle(color: cs.error),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                StudioPanel(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Column(
                    children: [
                      CheckboxListTile(
                        value: _images,
                        onChanged: _busy
                            ? null
                            : (v) => setState(() => _images = v!),
                        title: const Text('图片缓存'),
                        subtitle: Text(
                          '封面与浏览图片 · ${cacheSizeLabel(_usage?.imageBytes)}',
                        ),
                      ),
                      const Divider(indent: 20, endIndent: 20),
                      CheckboxListTile(
                        value: _dav,
                        onChanged: _busy
                            ? null
                            : (v) => setState(() => _dav = v!),
                        title: const Text('WebDAV 临时缓存'),
                        subtitle: Text(
                          '网盘阅读与文档缩略缓存 · ${cacheSizeLabel(_usage?.webdavBytes)}',
                        ),
                      ),
                      CheckboxListTile(
                        value: _pages,
                        onChanged: _busy
                            ? null
                            : (v) => setState(() => _pages = v!),
                        title: const Text('浏览缓存'),
                        subtitle: Text('内存中的列表、搜索结果与临时正文'),
                      ),
                      const Divider(indent: 20, endIndent: 20),
                      CheckboxListTile(
                        value: _market,
                        onChanged: _busy
                            ? null
                            : (v) => setState(() => _market = v!),
                        title: const Text('插件市场缓存'),
                        subtitle: Text(
                          '插件介绍、市场资料与功能安装包 · ${cacheSizeLabel(_usage?.pageBytes)}',
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                FilledButton.icon(
                  onPressed: _busy || (!_images && !_pages && !_dav && !_market)
                      ? null
                      : _clear,
                  icon: _busy
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.cleaning_services_outlined),
                  label: Text(_busy ? '正在清理' : '清理所选缓存'),
                ),
                if (_result != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: Text(_result!),
                  ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(_error!, style: TextStyle(color: cs.error)),
                  ),
                const SizedBox(height: 16),
                Text(
                  '离线图书、收藏、书内阅读位置和插件配置保留。正在浏览或加载的内容可能重新产生少量缓存。',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.7,
                    color: cs.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 30),
                StudioPanel(
                  padding: EdgeInsets.zero,
                  child: ListTile(
                    leading: const Icon(Icons.search_rounded),
                    title: const Text('搜索记录'),
                    subtitle: Text('$historyCount 条'),
                    trailing: TextButton(
                      onPressed: _busy || historyCount == 0
                          ? null
                          : _clearSearch,
                      child: const Text('清空'),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
