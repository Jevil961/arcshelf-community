import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

@immutable
class BackgroundDownloadState {
  const BackgroundDownloadState({
    required this.taskId,
    required this.title,
    required this.detail,
    required this.progress,
    required this.activeCount,
    this.indeterminate = false,
  });

  final String taskId;
  final String title;
  final String detail;
  final int progress;
  final int activeCount;
  final bool indeterminate;

  Map<String, Object> toChannelArguments() => <String, Object>{
    'taskId': taskId,
    'title': title,
    'detail': detail,
    'progress': progress.clamp(0, 100),
    'activeCount': activeCount < 1 ? 1 : activeCount,
    'indeterminate': indeterminate,
  };
}

/// Android foreground-service bridge for screen-off downloads.
///
/// Network and storage work remains in [DownloadExecutor]. This bridge only
/// keeps that process eligible to run, holds the native foreground notification
/// and forwards notification cancellation back to the existing executor.
class BackgroundDownloadService {
  BackgroundDownloadService._();

  static final BackgroundDownloadService instance =
      BackgroundDownloadService._();
  static const MethodChannel _channel = MethodChannel(
    'arcshelf/background_download',
  );
  static const Duration _minimumUpdateInterval = Duration(milliseconds: 500);

  void Function(String taskId)? _onCancelRequested;
  Future<void> Function(String taskId)? _onPauseRequested;
  Future<void> Function(String taskId)? _onResumeRequested;
  Timer? _pendingTimer;
  BackgroundDownloadState? _pendingState;
  DateTime? _lastSentAt;
  bool _initialized = false;

  bool get _supported => !kIsWeb && Platform.isAndroid;

  Future<void> initialize({
    required void Function(String taskId) onCancelRequested,
    Future<void> Function(String taskId)? onPauseRequested,
    Future<void> Function(String taskId)? onResumeRequested,
  }) async {
    _onCancelRequested = onCancelRequested;
    _onPauseRequested = onPauseRequested;
    _onResumeRequested = onResumeRequested;
    if (!_supported || _initialized) return;
    _initialized = true;
    _channel.setMethodCallHandler((call) async {
      final arguments = call.arguments;
      final taskId = arguments is Map
          ? arguments['taskId']?.toString() ?? ''
          : arguments?.toString() ?? '';
      if (taskId.isEmpty) return;
      switch (call.method) {
        case 'cancelDownload':
          _onCancelRequested?.call(taskId);
          return;
        case 'pauseDownload':
          await _onPauseRequested?.call(taskId);
          return;
        case 'resumeDownload':
          await _onResumeRequested?.call(taskId);
          return;
      }
    });
  }

  /// Requests Android 13+ notification permission while the user is still
  /// interacting with the download sheet. A denial does not cancel downloads;
  /// Android still runs the foreground service but hides it from the drawer.
  Future<bool> prepare() async {
    if (!_supported) return true;
    try {
      return await _channel.invokeMethod<bool>('prepare') ?? false;
    } on PlatformException catch (e) {
      if (kDebugMode) debugPrint('[background-download] prepare: $e');
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  void update(BackgroundDownloadState state, {bool immediate = false}) {
    if (!_supported) return;
    final now = DateTime.now();
    final elapsed = _lastSentAt == null ? null : now.difference(_lastSentAt!);
    if (immediate || elapsed == null || elapsed >= _minimumUpdateInterval) {
      _pendingTimer?.cancel();
      _pendingTimer = null;
      _pendingState = null;
      _send(state);
      return;
    }
    _pendingState = state;
    _pendingTimer ??= Timer(_minimumUpdateInterval - elapsed, () {
      _pendingTimer = null;
      final pending = _pendingState;
      _pendingState = null;
      if (pending != null) _send(pending);
    });
  }

  void _send(BackgroundDownloadState state) {
    _lastSentAt = DateTime.now();
    unawaited(
      _channel
          .invokeMethod<bool>('startOrUpdate', state.toChannelArguments())
          .catchError((Object e) {
            if (kDebugMode) debugPrint('[background-download] update: $e');
            return false;
          }),
    );
  }

  Future<void> finish({
    required String title,
    required String detail,
    required bool success,
    String taskId = '',
    bool paused = false,
  }) async {
    _pendingTimer?.cancel();
    _pendingTimer = null;
    _pendingState = null;
    _lastSentAt = null;
    if (!_supported) return;
    try {
      await _channel.invokeMethod<bool>('stop', <String, Object>{
        'title': title,
        'detail': detail,
        'success': success,
        'taskId': taskId,
        'paused': paused,
      });
    } on PlatformException catch (e) {
      if (kDebugMode) debugPrint('[background-download] stop: $e');
    } on MissingPluginException {
      // Unit tests and non-standard embedders have no Android channel.
    }
  }
}
