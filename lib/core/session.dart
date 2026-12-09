import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'performance_tier.dart';

/// Local reading preferences and appearance. No account or private server.
class AppSession extends ChangeNotifier {
  AppSession();
  late final SharedPreferences _prefs;

  static const _kComicSource = 'pref_source_comic';
  static const _kNovelSource = 'pref_source_novel';
  static const _kReaderMode = 'pref_reader_mode';
  static const _kNovelReaderMode = 'pref_novel_reader_mode';
  static const _kPerfTier = 'pref_performance_tier';
  static const _kPowerSave = 'pref_power_save';
  static const _kDownloadWifiOnly = 'pref_download_wifi_only';
  static const _kDownloadMinBattery = 'pref_download_min_battery';
  static const _kDownloadMinFreeMb = 'pref_download_min_free_mb';
  static const _kSearchHistory = 'pref_search_history';
  static const _kReadTenths = 'pref_reading_time_tenths';
  static const _kReadDay = 'pref_reading_time_day';

  /// 客户端离线下载根目录；空 = 应用内默认路径
  static const _kDownloadPath = 'pref_download_path';

  ThemeMode _themeMode = ThemeMode.system;

  /// 用户选择的默认漫画来源
  String _preferredComicSource = '';

  /// 用户选择的默认小说来源
  String _preferredNovelSource = '';

  /// 漫画默认阅读模式：scroll | single | strip | strip_gap
  String _preferredReaderMode = 'scroll';

  /// 小说默认阅读模式：scroll | single
  String _preferredNovelReaderMode = 'scroll';

  /// 网络/源加载档位：saver | normal | super
  PerformanceTier _performanceTier = PerformanceTier.normal;

  /// 省电模式：更低缓存/预取、降低解码质量
  bool _powerSaveMode = false;
  bool _downloadWifiOnly = false;
  int _downloadMinBattery = 15;
  int _downloadMinFreeMb = 512;

  /// 搜索历史（最近关键词）
  List<String> _searchHistory = [];

  /// 今日阅读时长，单位 0.1 小时（6 分钟 = 1）
  int _readingTimeTenths = 0;

  /// 自定义下载目录（绝对路径）；空字符串表示使用应用内默认
  String _downloadPath = '';

  ThemeMode get themeMode => _themeMode;
  String get preferredComicSource => _preferredComicSource;
  String get preferredNovelSource => _preferredNovelSource;
  String get preferredReaderMode => _preferredReaderMode;
  String get preferredNovelReaderMode => _preferredNovelReaderMode;
  PerformanceTier get performanceTier => _performanceTier;
  bool get powerSaveMode => _powerSaveMode;
  bool get downloadWifiOnly => _downloadWifiOnly;
  int get downloadMinBattery => _downloadMinBattery;
  int get downloadMinFreeMb => _downloadMinFreeMb;
  List<String> get searchHistory => List.unmodifiable(_searchHistory);

  /// 今日阅读时长（小时，一位小数）
  double get readingHoursToday => _readingTimeTenths / 10.0;
  int get readingTimeTenths => _readingTimeTenths;

  /// 自定义下载根目录；空 = 默认应用内 `…/arcshelf_offline`
  String get downloadPath => _downloadPath;
  bool get hasCustomDownloadPath => _downloadPath.trim().isNotEmpty;

  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
    final themeIdx = _prefs.getInt('theme_mode') ?? 0;
    _themeMode = ThemeMode.values[themeIdx.clamp(0, 2)];

    _preferredComicSource = _prefs.getString(_kComicSource) ?? '';
    _preferredNovelSource = _prefs.getString(_kNovelSource) ?? '';
    _preferredReaderMode = _prefs.getString(_kReaderMode) ?? 'scroll';
    _preferredNovelReaderMode = _prefs.getString(_kNovelReaderMode) ?? 'scroll';
    _performanceTier = PerformanceTierX.fromId(_prefs.getString(_kPerfTier));
    _powerSaveMode = _prefs.getBool(_kPowerSave) ?? false;
    _downloadWifiOnly = _prefs.getBool(_kDownloadWifiOnly) ?? false;
    _downloadMinBattery = (_prefs.getInt(_kDownloadMinBattery) ?? 15).clamp(
      0,
      80,
    );
    _downloadMinFreeMb = (_prefs.getInt(_kDownloadMinFreeMb) ?? 512).clamp(
      128,
      8192,
    );
    _searchHistory = _prefs.getStringList(_kSearchHistory) ?? [];
    _downloadPath = (_prefs.getString(_kDownloadPath) ?? '').trim();
    _loadReadingTimeToday();
    PerformanceConfig.setTier(_performanceTier);
    if (_powerSaveMode) {
      PerformanceConfig.applyPowerSaveOverlay(true);
    }
  }

  /// 设置客户端下载目录。传空字符串恢复应用内默认。
  Future<void> reloadSyncedPreferences() async {
    await _prefs.reload();
    _themeMode =
        ThemeMode.values[(_prefs.getInt('theme_mode') ?? 0).clamp(0, 2)];
    _downloadWifiOnly = _prefs.getBool(_kDownloadWifiOnly) ?? false;
    _downloadMinBattery = (_prefs.getInt(_kDownloadMinBattery) ?? 15).clamp(
      0,
      80,
    );
    _downloadMinFreeMb = (_prefs.getInt(_kDownloadMinFreeMb) ?? 512).clamp(
      128,
      8192,
    );
    _performanceTier = PerformanceTierX.fromId(_prefs.getString(_kPerfTier));
    PerformanceConfig.setTier(_performanceTier);
    _preferredComicSource = _prefs.getString(_kComicSource) ?? '';
    _preferredNovelSource = _prefs.getString(_kNovelSource) ?? '';
    _preferredReaderMode = _prefs.getString(_kReaderMode) ?? 'scroll';
    _preferredNovelReaderMode = _prefs.getString(_kNovelReaderMode) ?? 'scroll';
    notifyListeners();
  }

  /// Legacy path preference retained only for migration.
  Future<void> setDownloadPath(String path) async {
    final cleaned = path.trim().replaceAll(RegExp(r'[/\\]+$'), '');
    if (cleaned == _downloadPath) return;
    _downloadPath = cleaned;
    await _prefs.setString(_kDownloadPath, cleaned);
    notifyListeners();
  }

  void _loadReadingTimeToday() {
    final today = _dayKey(DateTime.now());
    final savedDay = _prefs.getString(_kReadDay) ?? '';
    if (savedDay != today) {
      _readingTimeTenths = 0;
      _prefs.setString(_kReadDay, today);
      _prefs.setInt(_kReadTenths, 0);
    } else {
      _readingTimeTenths = _prefs.getInt(_kReadTenths) ?? 0;
    }
  }

  static String _dayKey(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  /// 累加阅读时长（秒）；满 6 分钟计 0.1 小时
  Future<void> addReadingSeconds(int seconds) async {
    if (seconds <= 0) return;
    _loadReadingTimeToday();
    // 用累计秒的整数除法：每 360 秒 = 0.1 小时
    final prev = _prefs.getInt('pref_reading_seconds_bucket') ?? 0;
    final total = prev + seconds;
    final tenthsGain = total ~/ 360;
    final remain = total % 360;
    await _prefs.setInt('pref_reading_seconds_bucket', remain);
    if (tenthsGain > 0) {
      _readingTimeTenths += tenthsGain;
      await _prefs.setInt(_kReadTenths, _readingTimeTenths);
      await _prefs.setString(_kReadDay, _dayKey(DateTime.now()));
      notifyListeners();
    }
  }

  Future<void> setPowerSaveMode(bool on) async {
    if (_powerSaveMode == on) return;
    _powerSaveMode = on;
    await _prefs.setBool(_kPowerSave, on);
    PerformanceConfig.applyPowerSaveOverlay(on);
    // 省电时自动切到节省档位参数叠加
    PerformanceConfig.setTier(_performanceTier);
    if (on) PerformanceConfig.applyPowerSaveOverlay(true);
    notifyListeners();
  }

  Future<void> setDownloadWifiOnly(bool on) async {
    if (_downloadWifiOnly == on) return;
    _downloadWifiOnly = on;
    await _prefs.setBool(_kDownloadWifiOnly, on);
    notifyListeners();
  }

  Future<void> setDownloadMinBattery(int percent) async {
    final safe = percent.clamp(0, 80);
    if (_downloadMinBattery == safe) return;
    _downloadMinBattery = safe;
    await _prefs.setInt(_kDownloadMinBattery, safe);
    notifyListeners();
  }

  Future<void> setDownloadMinFreeMb(int megabytes) async {
    final safe = megabytes.clamp(128, 8192);
    if (_downloadMinFreeMb == safe) return;
    _downloadMinFreeMb = safe;
    await _prefs.setInt(_kDownloadMinFreeMb, safe);
    notifyListeners();
  }

  Future<void> addSearchHistory(String q) async {
    final t = q.trim();
    if (t.isEmpty) return;
    _searchHistory.removeWhere((e) => e == t);
    _searchHistory.insert(0, t);
    if (_searchHistory.length > 20) {
      _searchHistory = _searchHistory.take(20).toList();
    }
    await _prefs.setStringList(_kSearchHistory, _searchHistory);
    notifyListeners();
  }

  Future<void> removeSearchHistory(String q) async {
    _searchHistory.removeWhere((e) => e == q);
    await _prefs.setStringList(_kSearchHistory, _searchHistory);
    notifyListeners();
  }

  Future<void> clearSearchHistory() async {
    final previous = _searchHistory;
    if (!await _prefs.setStringList(_kSearchHistory, [])) {
      _searchHistory = previous;
      throw StateError('搜索记录未能清空');
    }
    _searchHistory = [];
    notifyListeners();
  }

  Future<void> setPreferredComicSource(String id) async {
    _preferredComicSource = id;
    await _prefs.setString(_kComicSource, id);
    notifyListeners();
  }

  Future<void> setPreferredNovelSource(String id) async {
    _preferredNovelSource = id;
    await _prefs.setString(_kNovelSource, id);
    notifyListeners();
  }

  Future<void> setPreferredReaderMode(String mode) async {
    _preferredReaderMode = mode;
    await _prefs.setString(_kReaderMode, mode);
    notifyListeners();
  }

  Future<void> setPreferredNovelReaderMode(String mode) async {
    _preferredNovelReaderMode = mode;
    await _prefs.setString(_kNovelReaderMode, mode);
    notifyListeners();
  }

  Future<void> setPerformanceTier(PerformanceTier tier) async {
    if (tier == _performanceTier) return;
    _performanceTier = tier;
    await _prefs.setString(_kPerfTier, tier.id);
    PerformanceConfig.setTier(tier);
    notifyListeners();
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    _themeMode = mode;
    await _prefs.setInt('theme_mode', mode.index);
    notifyListeners();
  }
}
