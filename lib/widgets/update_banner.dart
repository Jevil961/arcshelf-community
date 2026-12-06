import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../stores/app_update_store.dart';

class UpdateBanner extends StatefulWidget {
  const UpdateBanner({super.key, required this.child, required this.onOpen});
  final Widget child;
  final VoidCallback onOpen;

  @override
  State<UpdateBanner> createState() => _UpdateBannerState();
}

class _UpdateBannerState extends State<UpdateBanner>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  void _check() {
    if (mounted) {
      unawaited(context.read<AppUpdateStore>().check(automatic: true));
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _check();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<AppUpdateStore>();
    final update = store.notice;
    return Column(
      children: [
        if (update != null)
          SafeArea(
            bottom: false,
            child: Material(
              color: Theme.of(context).colorScheme.surfaceContainerHigh,
              child: ListTile(
                leading: const Icon(Icons.system_update_rounded),
                title: Text('发现新版本 ${update.versionName}'),
                subtitle: const Text('来自 GitHub · 点此查看，可稍后更新'),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: '稍后更新',
                      onPressed: store.dismissNotice,
                      icon: const Icon(Icons.close_rounded),
                    ),
                    PopupMenuButton<String>(
                      tooltip: '更新提醒选项',
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: 'disable', child: Text('不再提醒')),
                      ],
                      onSelected: (_) async {
                        try {
                          await store.setRemindersEnabled(false);
                        } catch (_) {
                          // The update page can retry saving the preference.
                          if (mounted) widget.onOpen();
                        }
                      },
                    ),
                  ],
                ),
                onTap: widget.onOpen,
              ),
            ),
          ),
        Expanded(child: widget.child),
      ],
    );
  }
}
