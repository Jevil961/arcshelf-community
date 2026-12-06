import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/update_service.dart';

/// One shared check for the startup notice and manual update page. Network
/// failures never gate books, plugins or reading positions.
class AppUpdateStore extends ChangeNotifier {
  AppUpdateStore({required this.checker, DateTime Function()? clock})
    : _clock = clock ?? DateTime.now {
    ready = _loadPreference();
  }

  static const reminderPreference = 'app_update_reminders_enabled_v1';
  final Future<UpdateCheckResult> Function() checker;
  final DateTime Function() _clock;
  late final Future<void> ready;
  bool _remindersEnabled = true;
  bool _disposed = false;
  Future<UpdateCheckResult>? _pending;
  Future<void> _preferenceTail = Future.value();
  int? _dismissedBuild;
  DateTime? _attemptedAt;
  UpdateCheckResult? result;
  AppUpdateInfo? available;
  DateTime? checkedAt;

  bool get checking => _pending != null;
  bool get remindersEnabled => _remindersEnabled;
  AppUpdateInfo? get notice =>
      _remindersEnabled && available?.versionCode != _dismissedBuild
      ? available
      : null;

  Future<void> _loadPreference() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _remindersEnabled = prefs.getBool(reminderPreference) ?? true;
    } catch (_) {
      // If a saved preference cannot be read, do not risk unwanted notices.
      _remindersEnabled = false;
    }
    _changed();
  }

  Future<void> setRemindersEnabled(bool enabled) {
    final operation = _preferenceTail.then((_) async {
      await ready;
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setBool(reminderPreference, enabled)) {
        throw StateError('无法保存更新提醒设置');
      }
      _remindersEnabled = enabled;
      if (enabled) _dismissedBuild = null;
      _changed();
    });
    _preferenceTail = operation.catchError((Object _) {});
    return operation;
  }

  void dismissNotice() {
    _dismissedBuild = available?.versionCode;
    _changed();
  }

  Future<UpdateCheckResult?> check({bool automatic = false}) async {
    await ready;
    if (_disposed || (automatic && !_remindersEnabled)) return null;
    if (_pending != null) return _pending;
    final now = _clock();
    final interval = result?.metadataVerified == true
        ? const Duration(hours: 6)
        : const Duration(minutes: 15);
    if (automatic &&
        _attemptedAt != null &&
        now.difference(_attemptedAt!) < interval) {
      return result;
    }
    _attemptedAt = now;
    final operation = _runCheck();
    _pending = operation;
    _changed();
    try {
      result = await operation;
    } catch (_) {
      result = const UpdateCheckResult(fail: UpdateCheckFailReason.network);
    } finally {
      _pending = null;
      checkedAt = _clock();
      // Only authenticated, enabled release data can become a notice.
      available =
          result?.metadataVerified == true && result?.info?.enabled == true
          ? result!.info
          : null;
      _changed();
    }
    return result;
  }

  Future<UpdateCheckResult> _runCheck() async {
    try {
      return await checker();
    } catch (_) {
      return const UpdateCheckResult(fail: UpdateCheckFailReason.network);
    }
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
