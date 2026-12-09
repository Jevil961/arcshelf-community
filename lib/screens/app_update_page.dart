import '../widgets/design_ui.dart';

import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';

import '../services/update_service.dart';
import '../stores/app_update_store.dart';
import '../widgets/studio_ui.dart';

class AppUpdateActions {
  const AppUpdateActions();

  Future<File> download(
    AppUpdateInfo info,
    CancelToken cancel,
    void Function(int, int) progress,
  ) => UpdateService.downloadAndVerify(
    info: info,
    cancelToken: cancel,
    onProgress: progress,
  );

  Future<void> install(File file, AppUpdateInfo info) async {
    if (!await info.verifyV2Signature()) throw StateError('更新签名校验失败');
    await UpdateService.verifyDownloadedApk(
      file,
      info.apkSha256,
      expectedSize: info.apkSize,
    );
    await UpdateService.installVerifiedApk(file);
  }

  Future<bool> canInstall() => UpdateService.canRequestPackageInstalls();
  Future<void> openPermission() =>
      UpdateService.openInstallPermissionSettings();
}

class AppUpdatePage extends StatefulWidget {
  const AppUpdatePage({super.key, this.actions = const AppUpdateActions()});
  final AppUpdateActions actions;

  @override
  State<AppUpdatePage> createState() => _AppUpdatePageState();
}

class _AppUpdatePageState extends State<AppUpdatePage> {
  String _version = '社区版';
  String? _message;
  CancelToken? _cancel;
  File? _file;
  AppUpdateInfo? _downloadedInfo;
  bool _installing = false;
  bool _permissionNeeded = false;
  bool _savingPreference = false;
  int _received = 0;
  DateTime? _progressAt;
  int _total = 0;
  bool get _busy => _cancel != null || _installing;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(context.read<AppUpdateStore>().check());
    });
    unawaited(_loadVersion());
  }

  Future<void> _loadVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (mounted) {
        setState(() => _version = '${info.version}+${info.buildNumber}');
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _cancel?.cancel('离开更新页');
    super.dispose();
  }

  Future<void> _download(AppUpdateInfo info) async {
    if (_busy) return;
    final cancel = CancelToken();
    setState(() {
      _cancel = cancel;
      _file = null;
      _downloadedInfo = null;
      _message = null;
      _permissionNeeded = false;
      _received = 0;
      _progressAt = null;
      _total = info.apkSize;
    });
    try {
      final file = await widget.actions.download(info, cancel, (
        received,
        total,
      ) {
        final now = DateTime.now();
        if (mounted &&
            !cancel.isCancelled &&
            (_progressAt == null ||
                received == total ||
                now.difference(_progressAt!) >=
                    const Duration(milliseconds: 100))) {
          _progressAt = now;
          setState(() {
            _received = received;
            _total = total;
          });
        }
      });
      if (!mounted || cancel.isCancelled) return;
      setState(() {
        _file = file;
        _downloadedInfo = info;
        _cancel = null;
      });
      await _install();
    } catch (error) {
      if (!mounted) return;
      setState(
        () => _message = cancel.isCancelled
            ? '已取消下载'
            : error is StateError
            ? '下载校验未通过，请重新检查更新后重试'
            : '暂时无法下载，请检查网络后重试',
      );
    } finally {
      if (mounted) setState(() => _cancel = null);
    }
  }

  Future<void> _install() async {
    final file = _file;
    final info = _downloadedInfo;
    if (_busy || file == null || info == null) return;
    setState(() {
      _installing = true;
      _message = null;
    });
    try {
      if (!await widget.actions.canInstall()) {
        if (mounted) {
          setState(() {
            _permissionNeeded = true;
            _message = '安装包已校验。请允许安装应用，返回后点击安装更新。';
          });
        }
        return;
      }
      if (!mounted) return;
      await widget.actions.install(file, info);
      if (mounted) {
        setState(() {
          _permissionNeeded = false;
          _message = '已打开系统安装器。若取消安装，可再次点击安装更新。';
        });
      }
    } catch (error) {
      if (!mounted) return;
      final needsPermission =
          error is PlatformException &&
          '${error.message}'.contains('NEED_INSTALL_PERMISSION');
      setState(() {
        _permissionNeeded = needsPermission;
        if (error is StateError || error is FileSystemException) _file = null;
        _message = needsPermission
            ? '请允许安装应用，返回后点击安装更新'
            : '无法完成安装，请重试；系统取消安装不会影响现有数据';
      });
    } finally {
      if (mounted) setState(() => _installing = false);
    }
  }

  Future<void> _saveReminders(AppUpdateStore store, bool enabled) async {
    setState(() => _savingPreference = true);
    try {
      await store.setRemindersEnabled(enabled);
    } catch (_) {
      if (mounted) setState(() => _message = '提醒设置未能保存，请重试');
    } finally {
      if (mounted) setState(() => _savingPreference = false);
    }
  }

  String _status(AppUpdateStore store) {
    if (store.checking) return '正在连接 GitHub';
    if (store.available != null) return '发现新版本 ${store.available!.versionName}';
    return switch (store.result?.fail) {
      UpdateCheckFailReason.alreadyLatest => '已是最新版本',
      UpdateCheckFailReason.badSignature => '更新信息未通过签名校验',
      UpdateCheckFailReason.untrustedCert => '当前安装包的签名不受此更新通道信任',
      UpdateCheckFailReason.certUnavailable => '暂时无法读取安装签名，请稍后重试',
      UpdateCheckFailReason.noDownload => '暂无适合当前设备的安装包',
      UpdateCheckFailReason.badPayload => '更新信息暂时不可用',
      _ => '暂时无法连接 GitHub，可稍后重试',
    };
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<AppUpdateStore>();
    final info = _downloadedInfo ?? store.available;
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('应用更新')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 36),
        children: [
          StudioPanel(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.system_update_rounded, size: 40, color: cs.primary),
                const SizedBox(height: 22),
                Text(
                  _status(store),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 10),
                Text(
                  '当前版本 $_version',
                  style: TextStyle(color: cs.onSurfaceVariant),
                ),
                const SizedBox(height: 6),
                const Text('GitHub 官方发行版 · 自由选择是否更新'),
                if (store.checking) ...[
                  const SizedBox(height: 18),
                  const LinearProgressIndicator(),
                ],
                const SizedBox(height: 16),
                OutlinedButton.icon(
                  onPressed: store.checking || _busy
                      ? null
                      : () => store.check(),
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('检查更新'),
                ),
              ],
            ),
          ),
          if (info != null) ...[
            const SizedBox(height: 20),
            StudioPanel(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '版本 ${info.versionName}',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  if (info.apkSize > 0) Text('安装包 ${_size(info.apkSize)}'),
                  const SizedBox(height: 16),
                  Text(
                    info.changelog.isEmpty ? '体验与稳定性改进' : info.changelog,
                    style: const TextStyle(height: 1.65),
                  ),
                  const SizedBox(height: 20),
                  if (_cancel != null) ...[
                    LinearProgressIndicator(
                      value: _total > 0
                          ? (_received / _total).clamp(0, 1)
                          : null,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      '已下载 ${_size(_received)}${_total > 0 ? ' / ${_size(_total)}' : ''}',
                    ),
                    TextButton(
                      onPressed: () => _cancel?.cancel('用户取消'),
                      child: const Text('取消下载'),
                    ),
                  ] else
                    FilledButton.icon(
                      onPressed: _busy
                          ? null
                          : () => _file == null ? _download(info) : _install(),
                      icon: Icon(
                        _file == null
                            ? Icons.download_rounded
                            : Icons.install_mobile_rounded,
                      ),
                      label: Text(
                        _installing
                            ? '正在校验安装包'
                            : _file == null
                            ? '下载并安装'
                            : '安装更新',
                      ),
                    ),
                  if (_permissionNeeded)
                    OutlinedButton(
                      onPressed: _busy
                          ? null
                          : () async {
                              try {
                                await widget.actions.openPermission();
                              } catch (_) {
                                if (mounted) {
                                  setState(
                                    () => _message = '无法打开安装权限设置，请在系统设置中允许',
                                  );
                                }
                              }
                            },
                      child: const Text('允许安装应用'),
                    ),
                  const SizedBox(height: 10),
                  Text(
                    '直接从 GitHub 下载，校验完整性后交由系统确认安装。更新保留图书、收藏与阅读位置。',
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.5,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (_message != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 18),
              child: Text(
                _message!,
                style: TextStyle(color: cs.primary, height: 1.5),
              ),
            ),
          const SizedBox(height: 20),
          StudioPanel(
            padding: EdgeInsets.zero,
            child: DesignSwitchTile(
              title: const Text('新版本提醒'),
              subtitle: const Text('关闭后不再自动检查或提示，仍可在这里手动检查更新'),
              value: store.remindersEnabled,
              onChanged: _savingPreference
                  ? null
                  : (v) => _saveReminders(store, v),
            ),
          ),
        ],
      ),
    );
  }

  static String _size(int bytes) =>
      '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}
