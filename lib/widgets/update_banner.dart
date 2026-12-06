import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/session.dart';
import '../services/update_service.dart';

class UpdateBanner extends StatefulWidget {
  const UpdateBanner({super.key, required this.child, this.updateChecker});
  final Widget child;
  final Future<UpdateCheckResult> Function(AppSession)? updateChecker;
  @override
  State<UpdateBanner> createState() => _UpdateBannerState();
}

class _UpdateBannerState extends State<UpdateBanner> {
  AppUpdateInfo? update;
  bool downloading = false;
  double? progress;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  Future<void> _check() async {
    try {
      final result =
          await (widget.updateChecker ?? UpdateService.checkDetailed)(
            context.read<AppSession>(),
          );
      if (mounted && result.metadataVerified && result.info != null) {
        setState(() => update = result.info);
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      if (update != null)
        SafeArea(
          bottom: false,
          child: Material(
            child: ListTile(
              title: Text('发现新版本 ${update!.versionName}'),
              subtitle: downloading
                  ? LinearProgressIndicator(value: progress)
                  : const Text('更新不影响已有图书与阅读进度'),
              trailing: IconButton(
                tooltip: '稍后更新',
                onPressed: downloading
                    ? null
                    : () => setState(() => update = null),
                icon: const Icon(Icons.close_rounded),
              ),
              onTap: downloading
                  ? null
                  : () async {
                      setState(() => downloading = true);
                      try {
                        final file = await UpdateService.downloadAndVerify(
                          info: update!,
                          onProgress: (received, total) {
                            if (mounted) {
                              setState(
                                () => progress = total > 0
                                    ? received / total
                                    : null,
                              );
                            }
                          },
                        );
                        await UpdateService.installVerifiedApk(file);
                      } catch (_) {
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('更新未完成，请稍后重试或前往设置下载')),
                          );
                        }
                      } finally {
                        if (mounted) setState(() => downloading = false);
                      }
                    },
            ),
          ),
        ),
      Expanded(child: widget.child),
    ],
  );
}
