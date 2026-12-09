import '../services/local_bookshelf.dart';

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show Color, Brightness;
import 'package:shared_preferences/shared_preferences.dart';

import '../core/crawler/crawler_engine.dart';
import '../core/storage/offline_store.dart';
import '../models/models.dart';
import '../services/reading_progress_cache.dart';
import 'theme_extension_store.dart';
import '../services/user_data_events.dart';

typedef ChapterPayloadLoader = Future<ChapterPayload> Function(
  String source,
  String workId,
  String chapterId,
);

/// 阅读设置
class ReaderSettings {
  const ReaderSettings({
    this.mode = ReaderMode.defaultScroll,
    this.orientation = ReaderOrientation.auto,
    this.reverseTapArea = false,
    this.volumeKeyTurnPage = true,
    this.chapterAdvanceMode = ChapterAdvanceMode.automatic,
    this.sidePadding = 0,
    this.edgeCrop = 0,
    this.doublePageSplit = false,
    this.stripGap = 0,
    this.novelFontSize = 17,
    this.novelLineHeight = 1.85,
    this.novelTheme = NovelTheme.sepia,
    this.novelIndent = true,
  });

  /// 阅读模式
  final ReaderMode mode;

  /// 屏幕方向
  final ReaderOrientation orientation;

  /// 反转点按区域（单页模式下左/右翻页方向互换）
  final bool reverseTapArea;

  /// 音量键翻页：开启后音量键用于翻页（不调系统音量）
  final bool volumeKeyTurnPage;

  /// 章末行为：手动、自动切章或跨章节连续阅读。
  final ChapterAdvanceMode chapterAdvanceMode;

  bool get autoNextChapter => chapterAdvanceMode != ChapterAdvanceMode.manual;
  bool get continuousChapters =>
      chapterAdvanceMode == ChapterAdvanceMode.continuous;

  /// 侧边留白 (0-40 px)
  final double sidePadding;

  /// 边缘裁剪 (0-10 %)
  final double edgeCrop;

  /// 双页拆分
  final bool doublePageSplit;

  /// 条漫模式页间间隙 (0-24 px)
  final double stripGap;

  /// 小说字号 (14-22)
  final double novelFontSize;

  /// 小说行距 (1.5-2.2)
  final double novelLineHeight;

  /// 小说阅读背景主题
  final NovelTheme novelTheme;

  /// 段落首行缩进 2 字符
  final bool novelIndent;

  ReaderSettings copyWith({
    ReaderMode? mode,
    ReaderOrientation? orientation,
    bool? reverseTapArea,
    bool? volumeKeyTurnPage,
    ChapterAdvanceMode? chapterAdvanceMode,
    double? sidePadding,
    double? edgeCrop,
    bool? doublePageSplit,
    double? stripGap,
    double? novelFontSize,
    double? novelLineHeight,
    NovelTheme? novelTheme,
    bool? novelIndent,
  }) => ReaderSettings(
    mode: mode ?? this.mode,
    orientation: orientation ?? this.orientation,
    reverseTapArea: reverseTapArea ?? this.reverseTapArea,
    volumeKeyTurnPage: volumeKeyTurnPage ?? this.volumeKeyTurnPage,
    chapterAdvanceMode: chapterAdvanceMode ?? this.chapterAdvanceMode,
    sidePadding: sidePadding ?? this.sidePadding,
    edgeCrop: edgeCrop ?? this.edgeCrop,
    doublePageSplit: doublePageSplit ?? this.doublePageSplit,
    stripGap: stripGap ?? this.stripGap,
    novelFontSize: novelFontSize ?? this.novelFontSize,
    novelLineHeight: novelLineHeight ?? this.novelLineHeight,
    novelTheme: novelTheme ?? this.novelTheme,
    novelIndent: novelIndent ?? this.novelIndent,
  );

  Map<String, dynamic> toMap() => {
    'mode': mode.index,
    'orientation': orientation.index,
    'reverse_tap': reverseTapArea ? 1 : 0,
    'volume_key': volumeKeyTurnPage ? 1 : 0,
    'chapter_advance_mode': chapterAdvanceMode.index,
    // 保留一版旧字段，便于旧客户端/降级安装读取。
    'auto_next_chapter': autoNextChapter ? 1 : 0,
    'side_padding': sidePadding,
    'edge_crop': edgeCrop,
    'double_page': doublePageSplit ? 1 : 0,
    'strip_gap': stripGap,
    'novel_font_size': novelFontSize,
    'novel_line_height': novelLineHeight,
    'novel_theme': novelTheme.index,
    'novel_indent': novelIndent ? 1 : 0,
  };

  factory ReaderSettings.fromMap(Map<String, dynamic> m) => ReaderSettings(
    mode: ReaderSettings._modeAt(_intValue(m['mode'], 0)),
    orientation: ReaderSettings._orientationAt(_intValue(m['orientation'], 0)),
    reverseTapArea: _boolValue(m['reverse_tap'], false),
    // 缺省 true：旧版本无此字段时保持可用
    volumeKeyTurnPage: _boolValue(m['volume_key'], true),
    chapterAdvanceMode: ReaderSettings._chapterAdvanceModeFromMap(m),
    sidePadding: _boundedDouble(m['side_padding'], 0, 0, 40),
    edgeCrop: _boundedDouble(m['edge_crop'], 0, 0, 10),
    doublePageSplit: _boolValue(m['double_page'], false),
    stripGap: _boundedDouble(m['strip_gap'], 0, 0, 24),
    novelFontSize: _boundedDouble(m['novel_font_size'], 17, 14, 22),
    novelLineHeight: _boundedDouble(m['novel_line_height'], 1.85, 1.5, 2.2),
    novelTheme:
        NovelTheme.values[_boundedIndex(
          m['novel_theme'],
          NovelTheme.sepia.index,
          NovelTheme.values.length,
        )],
    novelIndent: _boolValue(m['novel_indent'], true),
  );

  static int _intValue(Object? value, int fallback) {
    if (value is int) return value;
    if (value is num && value.isFinite) return value.toInt();
    return int.tryParse(value?.toString().trim() ?? '') ?? fallback;
  }

  static bool _boolValue(Object? value, bool fallback) {
    if (value is bool) return value;
    if (value is num && value.isFinite) return value != 0;
    switch (value?.toString().trim().toLowerCase()) {
      case 'true':
      case 'yes':
      case '1':
        return true;
      case 'false':
      case 'no':
      case '0':
        return false;
      default:
        return fallback;
    }
  }

  static double _boundedDouble(
    Object? value,
    double fallback,
    double minimum,
    double maximum,
  ) {
    final parsed = value is num
        ? value.toDouble()
        : double.tryParse(value?.toString().trim() ?? '');
    if (parsed == null || !parsed.isFinite) return fallback;
    if (parsed < minimum) return minimum;
    if (parsed > maximum) return maximum;
    return parsed;
  }

  static int _boundedIndex(Object? value, int fallback, int length) {
    final parsed = _intValue(value, fallback);
    if (parsed < 0) return 0;
    if (parsed >= length) return length - 1;
    return parsed;
  }

  static ReaderMode _modeAt(int i) =>
      ReaderMode.values[i.clamp(0, ReaderMode.values.length - 1)];
  static ReaderOrientation _orientationAt(int i) =>
      ReaderOrientation.values[i.clamp(0, ReaderOrientation.values.length - 1)];

  static ChapterAdvanceMode _chapterAdvanceModeFromMap(
    Map<String, dynamic> map,
  ) {
    final raw = map['chapter_advance_mode'];
    if (raw != null) {
      final index = _intValue(raw, -1);
      if (index >= 0) {
        return ChapterAdvanceMode.values[_boundedIndex(
          index,
          0,
          ChapterAdvanceMode.values.length,
        )];
      }
    }
    // 2.1.11 及更早只有自动下一章布尔值；缺省保持自动切章。
    return !_boolValue(map['auto_next_chapter'], true)
        ? ChapterAdvanceMode.manual
        : ChapterAdvanceMode.automatic;
  }
}

/// 小说阅读背景主题
enum NovelTheme {
  /// 纸张白
  white,

  /// 护眼黄（默认）
  sepia,

  /// 护眼绿
  green,

  /// 夜间
  dark,

  /// 用户安装的主题配色；始终追加，保持旧设置下标不变。
  extension,
}

/// 小说主题色板
class NovelThemePalette {
  const NovelThemePalette({
    required this.background,
    required this.text,
    required this.title,
    required this.secondary,
  });

  final Color background;
  final Color text;
  final Color title;
  final Color secondary;

  static const _white = NovelThemePalette(
    background: Color(0xFFFAFAFA),
    text: Color(0xFF2B2B2B),
    title: Color(0xFF1A1A1A),
    secondary: Color(0xFF888888),
  );
  static const _sepia = NovelThemePalette(
    background: Color(0xFFF5EFDD),
    text: Color(0xFF5A4A2A),
    title: Color(0xFF3D3220),
    secondary: Color(0xFF8A7A5A),
  );
  static const _green = NovelThemePalette(
    background: Color(0xFFC7EDCC),
    text: Color(0xFF2C3E2C),
    title: Color(0xFF1F2D1F),
    secondary: Color(0xFF5A6E5A),
  );
  static const _dark = NovelThemePalette(
    background: Color(0xFF1A1A1A),
    text: Color(0xFFB0B0B0),
    title: Color(0xFFE0E0E0),
    secondary: Color(0xFF808080),
  );

  static NovelThemePalette of(
    NovelTheme t, {
    Brightness brightness = Brightness.light,
  }) {
    switch (t) {
      case NovelTheme.white:
        return _white;
      case NovelTheme.sepia:
        return _sepia;
      case NovelTheme.green:
        return _green;
      case NovelTheme.dark:
        return _dark;
      case NovelTheme.extension:
        final palette = ThemeExtensionStore.instance.active?.theme.readerFor(
          brightness,
        );
        return palette == null
            ? _sepia
            : NovelThemePalette(
                background: palette.background,
                text: palette.text,
                title: palette.title,
                secondary: palette.secondary,
              );
    }
  }
}

/// 阅读模式
enum ReaderMode {
  /// 默认：竖向滚动，图片居中适配
  defaultScroll,

  /// 单页式：一次一张图，水平翻页
  singlePage,

  /// 条漫：连续竖向拼接，无缝
  strip,

  /// 条漫（带缝隙）：连续竖向拼接，有页间空隙
  stripGap,
}

enum ChapterAdvanceMode { manual, automatic, continuous }

/// 屏幕方向
enum ReaderOrientation { auto, portrait, landscape }

/// 章节排序
enum ChapterSort {
  /// 正序（源站原始顺序）
  asc,

  /// 倒序（最新章节在前）
  desc,
}

/// 条漫连续流中的一个章节。章节内容可以提前追加，但只有当它真正进入
/// 视口后才会成为当前阅读章节并写入阅读进度。
class ContinuousChapterSegment {
  const ContinuousChapterSegment({
    required this.chapterIndex,
    required this.chapter,
    required this.payload,
  });

  final int chapterIndex;
  final ChapterRef chapter;
  final ChapterPayload payload;
}

/// 阅读器状态：离线优先 → 本地爬虫
///
/// 两级回退：
/// 1. 离线存储（已下载的章节直接读本地）
/// 2. 本地爬虫（在线阅读，APP 直连源站）
/// Reading positions and recent works are stored on this device.
class ReaderStore extends ChangeNotifier {
  ReaderStore({this._chapterPayloadLoader});

  final ChapterPayloadLoader? _chapterPayloadLoader;

  static const _kPrefsKey = 'reader_settings';

  SharedPreferences? _prefs;
  bool _prefsLoaded = false;

  Work? _work;
  SourceInfo? _sourceInfo;
  int _currentIndex = 0;
  ChapterPayload? _payload;
  bool _loading = false;
  String? _error;
  int _page = 0;
  double _chapterProgress = 0.0;
  bool _toolbarVisible = true;
  bool _novelMode = false;
  bool _offlineMode = false;
  String? _workDetailError;
  int _chapterLoadGeneration = 0;
  int _initGeneration = 0;
  int _prefetchGeneration = 0;
  int _continuousLoadGeneration = 0;
  int _chapterNavigationGeneration = 0;
  bool _chapterTransitioning = false;
  String? _chapterTransitionError;
  bool _continuousLoadingNext = false;
  bool _continuousLoadingPrevious = false;
  String? _continuousLoadError;
  List<ContinuousChapterSegment> _continuousSegments = const [];
  Timer? _progressDebounce;
  ReadingProgress? _pendingProgress;
  static Future<void> _progressWrites = Future<void>.value();
  ReadingProgress? _persistedProgress;
  Future<void> _continuousProgressChain = Future<void>.value();

  // 阅读设置
  ReaderSettings _settings = const ReaderSettings();
  String? _settingsWorkKey;
  bool _workSettings = false;
  bool get workSettingsEnabled => _workSettings;
  Future<void> _settingsWrites = Future<void>.value();
  ChapterSort _chapterSort = ChapterSort.asc;

  /// 待恢复的本机页码；UI 消费一次后清零
  int _resumePageIndex = 0;
  bool _hasResumePage = false;

  Work? get work => _work;
  int get currentIndex => _currentIndex;
  ChapterPayload? get payload => _payload;
  bool get loading => _loading;
  String? get error => _error;
  int get page => _page;
  double get chapterProgress => _chapterProgress;
  bool get toolbarVisible => _toolbarVisible;
  bool get novelMode => _novelMode;
  bool get offlineMode => _offlineMode;
  String? get workDetailError => _workDetailError;
  SourceInfo? get sourceInfo => _sourceInfo;
  ReaderSettings get settings => _settings;
  bool get chapterTransitioning => _chapterTransitioning;
  String? get chapterTransitionError => _chapterTransitionError;
  int get chapterLoadRevision => _chapterLoadGeneration;
  List<ContinuousChapterSegment> get continuousSegments => _continuousSegments;
  bool get continuousLoadingNext => _continuousLoadingNext;
  bool get continuousLoadingPrevious => _continuousLoadingPrevious;
  String? get continuousLoadError => _continuousLoadError;
  bool get continuousFlowEnabled =>
      _settings.continuousChapters &&
      _settings.mode != ReaderMode.singlePage &&
      _payload != null;
  ChapterSort get chapterSort => _chapterSort;

  /// 是否有待恢复的页码
  bool get hasResumePage => _hasResumePage;

  /// 待恢复的页码（单页模式 jumpToPage，滚动模式按比例跳转）
  int get resumePageIndex => _resumePageIndex;

  /// UI 消费恢复点后调用，清空标记
  void clearResumePage() {
    _hasResumePage = false;
    _resumePageIndex = 0;
  }

  /// 当前章节列表（按排序顺序）
  List<ChapterRef> get chapters {
    final list = _work?.chapters ?? const <ChapterRef>[];
    if (_chapterSort == ChapterSort.desc) {
      return list.reversed.toList(growable: false);
    }
    return list;
  }

  ChapterRef? get currentChapter => chapters.isEmpty
      ? null
      : chapters[_currentIndex.clamp(0, chapters.length - 1)];

  /// 进入阅读器
  Future<void> init({
    required String source,
    required String workId,
    required String chapterId,
    Work? work,
    SourceInfo? sourceInfo,
  }) async {
    final initGeneration = ++_initGeneration;
    // ReaderStore is shared by every reader route. Invalidate requests from a
    // route that was popped before its asynchronous bootstrap completed.
    _chapterNavigationGeneration++;
    _chapterLoadGeneration++;
    _prefetchGeneration++;
    _continuousLoadGeneration++;
    _chapterTransitioning = false;
    // ReaderStore is shared across routes. Persist the previous route before
    // replacing its work/chapter context.
    await flushProgress();
    if (initGeneration != _initGeneration) return;
    _pendingProgress = null;
    _work = work;
    _sourceInfo = sourceInfo;
    if (work != null) {
      final idx = work.chapters.indexWhere((c) => c.id == chapterId);
      _currentIndex = idx >= 0 ? idx : 0;
      notifyListeners();
    }

    // 0. 加载持久化阅读设置
    await _settingsWrites;
    if (initGeneration != _initGeneration) return;
    _settingsWorkKey = ReadingProgressCache.storageKey(
      source,
      workId,
    ).replaceFirst('reading_progress_v2_', 'reader_work_settings_v1_');
    _prefsLoaded = false;
    await _loadSettings();
    if (initGeneration != _initGeneration) return;
    // 0.1 若用户设了默认漫画模式（条漫等），且本地尚未改过，应用习惯
    // （_loadSettings 之后：若 mode 仍为默认滚动且 prefs 里无 mode 键，会被习惯覆盖）
    await _applyPreferredModeIfNeeded();
    if (initGeneration != _initGeneration) return;

    // 1. 尝试离线
    await OfflineStore.instance.init();
    if (initGeneration != _initGeneration) return;
    final offlineWork = await OfflineStore.instance.getWork(source, workId);
    if (initGeneration != _initGeneration) return;
    if (offlineWork != null) {
      _work ??= offlineWork;
      _offlineMode = true;
      await _fetchResumePage(
        source,
        workId,
        chapterId,
        initGeneration: initGeneration,
      );
      if (initGeneration != _initGeneration) return;
      final offlineChapters = await OfflineStore.instance.listChapters(
        source,
        workId,
      );
      if (initGeneration != _initGeneration) return;
      if (offlineChapters.isNotEmpty && _work!.chapters.isEmpty) {
        _work = _work!.copyWith(
          chapters: offlineChapters,
          chapterCount: offlineChapters.length,
        );
        final idx = _work!.chapters.indexWhere((c) => c.id == chapterId);
        _currentIndex = idx >= 0 ? idx : 0;
        notifyListeners();
      }
      await loadChapter(
        source: source,
        workId: workId,
        chapterId: chapterId,
        sourceInfo: sourceInfo,
      );
      return;
    }

    // 2. 用户安装的内容插件
    _offlineMode = false;
    // 直接读取本机进度，不等待网络。
    await _fetchResumePage(
      source,
      workId,
      chapterId,
      initGeneration: initGeneration,
    );
    if (initGeneration != _initGeneration) return;

    if (_work == null || _work!.chapters.isEmpty) {
      await _fetchWorkDetail(
        source,
        workId,
        sourceInfo,
        initGeneration: initGeneration,
      );
      if (initGeneration != _initGeneration) return;
    }

    await loadChapter(
      source: source,
      workId: workId,
      chapterId: chapterId,
      sourceInfo: sourceInfo,
    );
  }

  Future<void> _fetchWorkDetail(
    String source,
    String workId,
    SourceInfo? sourceInfo, {
    int? initGeneration,
  }) async {
    final provider = CrawlerEngine.instance.providerFor(source);
    if (provider == null) {
      _workDetailError = '该线路暂无本地爬虫实现';
      return;
    }
    try {
      final data = await provider.getWork(workId);
      if (initGeneration != null && initGeneration != _initGeneration) return;
      _work = Work.fromJson(data);
      notifyListeners();
    } catch (e) {
      _workDetailError = e.toString();
    }
  }

  Future<void> loadChapter({
    required String source,
    required String workId,
    required String chapterId,
    SourceInfo? sourceInfo,
  }) async {
    _chapterNavigationGeneration++;
    _chapterTransitioning = false;
    _chapterTransitionError = null;
    final generation = ++_chapterLoadGeneration;
    _prefetchGeneration++;
    _prefetchFuture = null;
    _prefetchRequestedChapterId = null;
    _prefetchRequestedWorkId = null;
    _prefetchedPayload = null;
    _prefetchedChapterId = null;
    _prefetchedWorkId = null;
    _continuousLoadGeneration++;
    _continuousLoadingNext = false;
    _continuousLoadingPrevious = false;
    _continuousLoadError = null;
    _continuousSegments = const [];
    _loading = true;
    _error = null;
    _page = 0;
    _chapterProgress = 0.0;
    if (sourceInfo != null) _sourceInfo = sourceInfo;
    notifyListeners();

    try {
      // 1. 离线读取
      if (_offlineMode) {
        final work = _work!;
        final isComic = work.contentType == ContentType.comic;
        if (isComic) {
          final images = await OfflineStore.instance.getComicChapterImages(
            source,
            workId,
            chapterId,
          );
          if (generation != _chapterLoadGeneration) return;
          if (images != null) {
            _payload = ChapterPayload(
              source: source,
              chapterId: chapterId,
              contentType: ContentType.comic,
              assets: images
                  .asMap()
                  .entries
                  .map((e) => ChapterAsset(url: 'file://${e.value}'))
                  .toList(),
            );
            _novelMode = false;
            _validateChapterPayload(_payload!, chapterId);
            await _ensureModeValidForContent();
            if (generation != _chapterLoadGeneration) return;
            await _activateProgress(source, workId, chapterId);
            if (generation != _chapterLoadGeneration) return;
            _loading = false;
            if (_work != null) {
              final idx = _work!.chapters.indexWhere((c) => c.id == chapterId);
              if (idx >= 0) _currentIndex = idx;
            }
            _refreshContinuousRoot();
            notifyListeners();
            return;
          }
        } else {
          final text = await OfflineStore.instance.getNovelChapterText(
            source,
            workId,
            chapterId,
          );
          if (generation != _chapterLoadGeneration) return;
          if (text != null) {
            _payload = ChapterPayload(
              source: source,
              chapterId: chapterId,
              contentType: ContentType.novel,
              text: text,
            );
            _novelMode = true;
            _validateChapterPayload(_payload!, chapterId);
            await _ensureModeValidForContent();
            if (generation != _chapterLoadGeneration) return;
            await _activateProgress(source, workId, chapterId);
            if (generation != _chapterLoadGeneration) return;
            _loading = false;
            if (_work != null) {
              final idx = _work!.chapters.indexWhere((c) => c.id == chapterId);
              if (idx >= 0) _currentIndex = idx;
            }
            _refreshContinuousRoot();
            notifyListeners();
            return;
          }
        }
      }

      // 2. 本地爬虫
      final prefetched = consumePrefetched(chapterId);
      if (prefetched != null) {
        _payload = prefetched;
      } else if (_chapterPayloadLoader != null) {
        _payload = await _chapterPayloadLoader(source, workId, chapterId);
        if (generation != _chapterLoadGeneration) return;
      } else {
        final provider = CrawlerEngine.instance.providerFor(source);
        if (provider == null) {
          throw Exception('该线路暂无本地爬虫实现');
        }
        final data = await provider.getChapter(chapterId);
        if (generation != _chapterLoadGeneration) return;
        _payload = ChapterPayload.fromJson(data);
      }
      _validateChapterPayload(_payload!, chapterId);
      _novelMode = _payload!.contentType == ContentType.novel;
      await _ensureModeValidForContent();
      if (generation != _chapterLoadGeneration) return;
      await _activateProgress(source, workId, chapterId);
      if (generation != _chapterLoadGeneration) return;
      _loading = false;
      if (_work != null) {
        final idx = _work!.chapters.indexWhere((c) => c.id == chapterId);
        if (idx >= 0) _currentIndex = idx;
      }
      _refreshContinuousRoot();
      notifyListeners();
      preloadNextChapter();
    } catch (e) {
      if (generation != _chapterLoadGeneration) return;
      _error = e.toString();
      _loading = false;
      notifyListeners();
    }
  }

  void _refreshContinuousRoot() {
    _continuousLoadGeneration++;
    _continuousLoadingNext = false;
    _continuousLoadingPrevious = false;
    _continuousLoadError = null;
    final payload = _payload;
    final chapter = currentChapter;
    if (!continuousFlowEnabled || payload == null || chapter == null) {
      _continuousSegments = const [];
      return;
    }
    _continuousSegments = List.unmodifiable([
      ContinuousChapterSegment(
        chapterIndex: _currentIndex,
        chapter: chapter,
        payload: payload,
      ),
    ]);
  }

  Future<void> _activateProgress(
    String source,
    String workId,
    String chapterId, {
    int? initialPage,
  }) async {
    _progressDebounce?.cancel();
    final resumePage = initialPage ?? (_hasResumePage ? _resumePageIndex : 0);
    _page = resumePage;
    final progress = ReadingProgress(
      source: source,
      workId: workId,
      chapterId: chapterId,
      pageIndex: resumePage,
      updatedAt: DateTime.now(),
    );
    _pendingProgress = progress;
    await _writeLocalProgress(progress);
  }

  Future<void> _writeLocalProgress(ReadingProgress progress) {
    final work = _work;
    final metadata = <String, dynamic>{
      'source': progress.source,
      'work_id': progress.workId,
      'title': work?.title ?? '',
      'cover': work?.cover ?? '',
      'author': work?.author ?? '',
      'status': work?.status ?? '',
      'last_read_at': (progress.updatedAt ?? DateTime.now()).toIso8601String(),
      'last_chapter':
          work?.chapters
              .where((c) => c.id == progress.chapterId)
              .map((c) => c.title)
              .firstOrNull ??
          '',
    };
    Future<void> persist() async {
      if (identical(progress, _persistedProgress)) return;
      final current = await ReadingProgressCache.read(
        progress.source,
        progress.workId,
      );
      if (current?.updatedAt != null &&
          progress.updatedAt != null &&
          current!.updatedAt!.isAfter(progress.updatedAt!)) {
        return;
      }
      await ReadingProgressCache.write(progress);
      await LocalBookshelf.save(metadata, recent: true, touch: false);
      _persistedProgress = progress;
    }

    // Native and extension readers share one ordered persistence queue.
    _progressWrites = _progressWrites.then<void>(
      (_) => persist(),
      onError: (Object _, StackTrace __) => persist(),
    );
    return _progressWrites;
  }

  Future<void> flushProgress() async {
    _progressDebounce?.cancel();
    _progressDebounce = null;
    final progress = _pendingProgress;
    if (progress != null) await _writeLocalProgress(progress);
  }

  void _scheduleProgressFlush() {
    _progressDebounce?.cancel();
    _progressDebounce = Timer(
      const Duration(milliseconds: 800),
      () => unawaited(flushProgress()),
    );
  }

  Future<bool> goChapter(int index) async {
    if (_loading || _chapterTransitioning) return false;
    final list = chapters;
    if (index < 0 || index >= list.length || _work == null) return false;
    final work = _work!;
    final chapter = list[index];
    final navigationGeneration = ++_chapterNavigationGeneration;
    final previousIndex = _currentIndex;
    final previousPayload = _payload;
    final previousError = _error;
    final previousPage = _page;
    final previousProgress = _chapterProgress;
    final previousNovelMode = _novelMode;
    final previousSettings = _settings;
    final previousResumePage = _resumePageIndex;
    final previousHasResumePage = _hasResumePage;
    final previousPendingProgress = _pendingProgress;
    final previousContinuousSegments = _continuousSegments;
    final previousContinuousError = _continuousLoadError;
    var stateCommitted = false;
    _chapterTransitioning = true;
    _chapterTransitionError = null;
    notifyListeners();
    try {
      await flushProgress();
      if (!_offlineMode && index == _currentIndex + 1) {
        await preloadNextChapter();
      }
      final nextPayload = await _fetchChapterPayload(work, chapter);
      if (navigationGeneration != _chapterNavigationGeneration ||
          !identical(_work, work) ||
          index >= chapters.length ||
          chapters[index].id != chapter.id) {
        return false;
      }
      if (nextPayload == null) {
        throw StateError('目标章节内容为空');
      }
      _validateChapterPayload(
        nextPayload,
        chapter.id,
        expectedContentType: previousPayload?.contentType,
      );
      // The old chapter remains interactive while the target is fetched.
      // Flush once more so movement during that request is not lost.
      await flushProgress();

      _chapterLoadGeneration++;
      _prefetchGeneration++;
      _prefetchFuture = null;
      _prefetchRequestedChapterId = null;
      _prefetchRequestedWorkId = null;
      _prefetchedPayload = null;
      _prefetchedChapterId = null;
      _prefetchedWorkId = null;
      _continuousLoadGeneration++;
      _continuousLoadingNext = false;
      _continuousLoadingPrevious = false;
      _continuousLoadError = null;
      _continuousSegments = const [];
      stateCommitted = true;
      _currentIndex = index;
      _payload = nextPayload;
      _error = null;
      _page = 0;
      _chapterProgress = 0;
      _novelMode = nextPayload.contentType == ContentType.novel;
      clearResumePage();
      await _ensureModeValidForContent();
      if (navigationGeneration != _chapterNavigationGeneration ||
          !identical(_work, work)) {
        return false;
      }
      await _activateProgress(work.source, work.workId, chapter.id);
      if (navigationGeneration != _chapterNavigationGeneration ||
          !identical(_work, work)) {
        return false;
      }
      _refreshContinuousRoot();
      notifyListeners();
      unawaited(preloadNextChapter());
      return true;
    } catch (error) {
      if (navigationGeneration == _chapterNavigationGeneration) {
        if (stateCommitted && identical(_work, work)) {
          _currentIndex = previousIndex;
          _payload = previousPayload;
          _error = previousError;
          _page = previousPage;
          _chapterProgress = previousProgress;
          _novelMode = previousNovelMode;
          _settings = previousSettings;
          _resumePageIndex = previousResumePage;
          _hasResumePage = previousHasResumePage;
          _pendingProgress = previousPendingProgress;
          _continuousSegments = previousContinuousSegments;
          _continuousLoadingNext = false;
          _continuousLoadingPrevious = false;
          _continuousLoadError = previousContinuousError;
        }
        _chapterTransitionError = _chapterTransitionErrorMessage(error);
      }
      return false;
    } finally {
      if (navigationGeneration == _chapterNavigationGeneration) {
        _chapterTransitioning = false;
        notifyListeners();
      }
    }
  }

  String? takeChapterTransitionError() {
    final error = _chapterTransitionError;
    _chapterTransitionError = null;
    return error;
  }

  static String _chapterTransitionErrorMessage(Object error) {
    if (error is StateError) return error.message.toString();
    final message = error.toString().trim();
    return message.isEmpty ? '目标章节加载失败' : message;
  }

  static void _validateChapterPayload(
    ChapterPayload payload,
    String expectedChapterId, {
    ContentType? expectedContentType,
  }) {
    if (payload.chapterId != expectedChapterId) {
      throw StateError('目标章节标识不匹配');
    }
    final hasContent = payload.contentType == ContentType.novel
        ? payload.paragraphs.isNotEmpty
        : payload.assets.any((asset) => asset.url.trim().isNotEmpty);
    if (!hasContent) throw StateError('目标章节内容为空');
    if (expectedContentType != null &&
        payload.contentType != expectedContentType) {
      throw StateError('目标章节内容类型不匹配');
    }
  }

  Future<bool> next() async {
    if (currentIndex < chapters.length - 1) {
      return goChapter(currentIndex + 1);
    }
    return false;
  }

  Future<bool> prev() async {
    if (currentIndex > 0) {
      return goChapter(currentIndex - 1);
    }
    return false;
  }

  /// 自动切章入口：调用方必须携带触发时看到的章节 ID，旧页面/旧计时器
  /// 即使晚到也不能推动新章节再次前进。
  Future<bool> autoNext(String expectedChapterId) async {
    if (!_settings.autoNextChapter ||
        _loading ||
        _chapterTransitioning ||
        payload?.chapterId != expectedChapterId ||
        currentChapter?.id != expectedChapterId) {
      return false;
    }
    return next();
  }

  /// 在现有滚动列表尾部预先拼接下一章。它不改变当前章节，也不会触发整页
  /// loading；只有视口真正跨过章节标题后才提交新的阅读进度。
  Future<void> loadNextContinuousChapter() async {
    final work = _work;
    if (!continuousFlowEnabled ||
        work == null ||
        _continuousLoadingNext ||
        _continuousLoadingPrevious ||
        _continuousSegments.isEmpty) {
      return;
    }
    final last = _continuousSegments.last;
    final nextIndex = last.chapterIndex + 1;
    final list = chapters;
    if (nextIndex >= list.length) return;
    final chapter = list[nextIndex];
    final generation = _continuousLoadGeneration;
    _continuousLoadingNext = true;
    _continuousLoadError = null;
    notifyListeners();

    try {
      if (!_offlineMode && nextIndex == _currentIndex + 1) {
        await preloadNextChapter();
      }
      final payload = await _fetchChapterPayload(work, chapter);
      if (generation != _continuousLoadGeneration ||
          !identical(_work, work) ||
          !continuousFlowEnabled ||
          _continuousSegments.isEmpty ||
          _continuousSegments.last.chapterIndex != last.chapterIndex ||
          nextIndex >= chapters.length ||
          chapters[nextIndex].id != chapter.id) {
        return;
      }
      if (payload == null) throw StateError('下一章内容无效');
      _validateChapterPayload(
        payload,
        chapter.id,
        expectedContentType: _continuousSegments.first.payload.contentType,
      );
      _continuousSegments = List.unmodifiable([
        ..._continuousSegments,
        ContinuousChapterSegment(
          chapterIndex: nextIndex,
          chapter: chapter,
          payload: payload,
        ),
      ]);
    } catch (error) {
      if (generation == _continuousLoadGeneration) {
        _continuousLoadError = error.toString();
      }
    } finally {
      if (generation == _continuousLoadGeneration) {
        _continuousLoadingNext = false;
        notifyListeners();
      }
    }
  }

  /// Prepends the preceding chapter for continuous upward reading. This keeps
  /// the reader on one scroll surface instead of replacing it with a new page.
  Future<bool> loadPreviousContinuousChapter() async {
    final work = _work;
    if (!continuousFlowEnabled ||
        work == null ||
        _continuousLoadingPrevious ||
        _continuousLoadingNext ||
        _continuousSegments.isEmpty) {
      return false;
    }
    final first = _continuousSegments.first;
    final previousIndex = first.chapterIndex - 1;
    final list = chapters;
    if (previousIndex < 0 || previousIndex >= list.length) return false;
    final chapter = list[previousIndex];
    final generation = _continuousLoadGeneration;
    _continuousLoadingPrevious = true;
    _continuousLoadError = null;
    notifyListeners();

    try {
      final payload = await _fetchChapterPayload(work, chapter);
      if (generation != _continuousLoadGeneration ||
          !identical(_work, work) ||
          !continuousFlowEnabled ||
          _continuousSegments.isEmpty ||
          _continuousSegments.first.chapterIndex != first.chapterIndex ||
          previousIndex >= chapters.length ||
          chapters[previousIndex].id != chapter.id) {
        return false;
      }
      if (payload == null) throw StateError('上一章内容无效');
      _validateChapterPayload(
        payload,
        chapter.id,
        expectedContentType: _continuousSegments.first.payload.contentType,
      );
      _continuousSegments = List.unmodifiable([
        ContinuousChapterSegment(
          chapterIndex: previousIndex,
          chapter: chapter,
          payload: payload,
        ),
        ..._continuousSegments,
      ]);
      return true;
    } catch (error) {
      if (generation == _continuousLoadGeneration) {
        _continuousLoadError = error.toString();
      }
      return false;
    } finally {
      if (generation == _continuousLoadGeneration) {
        _continuousLoadingPrevious = false;
        notifyListeners();
      }
    }
  }

  Future<ChapterPayload?> _fetchChapterPayload(
    Work work,
    ChapterRef chapter,
  ) async {
    if (_offlineMode) {
      if (work.contentType == ContentType.comic) {
        final images = await OfflineStore.instance.getComicChapterImages(
          work.source,
          work.workId,
          chapter.id,
        );
        if (images == null) return null;
        return ChapterPayload(
          source: work.source,
          chapterId: chapter.id,
          contentType: ContentType.comic,
          assets: images
              .map((path) => ChapterAsset(url: 'file://$path'))
              .toList(growable: false),
        );
      }
      final text = await OfflineStore.instance.getNovelChapterText(
        work.source,
        work.workId,
        chapter.id,
      );
      if (text == null) return null;
      return ChapterPayload(
        source: work.source,
        chapterId: chapter.id,
        contentType: ContentType.novel,
        text: text,
      );
    }

    final prefetched = consumePrefetched(chapter.id);
    if (prefetched != null) return prefetched;
    if (_chapterPayloadLoader != null) {
      return _chapterPayloadLoader(work.source, work.workId, chapter.id);
    }
    final provider = CrawlerEngine.instance.providerFor(work.source);
    if (provider == null) return null;
    return ChapterPayload.fromJson(await provider.getChapter(chapter.id));
  }

  Future<void> activateContinuousChapter({
    required String chapterId,
    required int page,
    required double progress,
  }) {
    final work = _work;
    final operation = _continuousProgressChain.then((_) async {
      if (work == null || !identical(_work, work)) return;
      final segmentIndex = _continuousSegments.indexWhere(
        (item) => item.chapter.id == chapterId,
      );
      if (segmentIndex < 0) return;
      final segment = _continuousSegments[segmentIndex];
      if (currentChapter?.id != chapterId) {
        await flushProgress();
        if (!identical(_work, work) || !_continuousSegments.contains(segment)) {
          return;
        }
        _currentIndex = segment.chapterIndex;
        _payload = segment.payload;
        _novelMode = segment.payload.contentType == ContentType.novel;
        clearResumePage();
        await _activateProgress(
          work.source,
          work.workId,
          chapterId,
          initialPage: page,
        );
        _chapterProgress = progress.clamp(0.0, 1.0);
        notifyListeners();
        unawaited(preloadNextChapter());
        return;
      }
      setPage(page);
      updateChapterProgress(progress);
    });
    _continuousProgressChain = operation;
    return operation;
  }

  void setPage(int p) {
    if (_page == p) return;
    _page = p;
    final current = _pendingProgress;
    if (current != null) {
      _pendingProgress = ReadingProgress(
        source: current.source,
        workId: current.workId,
        chapterId: current.chapterId,
        pageIndex: p,
        updatedAt: DateTime.now(),
      );
      _scheduleProgressFlush();
    }
    // 滚动时每帧若 notify 会重建整章图片列表 → 严重掉帧
    // 仅工具栏可见时需要刷新页码 UI
    if (_toolbarVisible) notifyListeners();
  }

  /// 更新章节内阅读进度 (0.0 - 1.0)
  void updateChapterProgress(double progress, {bool notify = false}) {
    final clamped = progress.clamp(0.0, 1.0);
    if ((clamped - _chapterProgress).abs() < 0.02) return;
    _chapterProgress = clamped;
    if (notify && _toolbarVisible) notifyListeners();
    // 不 notify：进度条在工具栏显示时由 setPage / toggleToolbar 顺带刷新即可
  }

  void toggleToolbar() {
    _toolbarVisible = !_toolbarVisible;
    notifyListeners();
  }

  void setToolbarVisible(bool v) {
    _toolbarVisible = v;
    notifyListeners();
  }

  // ─── 阅读设置 ────────────────────────────────────────
  void updateSettings(ReaderSettings s) {
    final wasContinuous = continuousFlowEnabled;
    _settings = s;
    final isContinuous = continuousFlowEnabled;
    if (wasContinuous != isContinuous) {
      _refreshContinuousRoot();
    }
    _saveSettings();
    notifyListeners();
  }

  Future<void> _loadSettings() async {
    if (_prefsLoaded) return;
    try {
      _prefs = await SharedPreferences.getInstance();
      await _prefs!.reload();
      _workSettings =
          _settingsWorkKey != null && _prefs!.containsKey(_settingsWorkKey!);
      _settings = const ReaderSettings();
      final raw = _prefs?.getString(
        _workSettings ? _settingsWorkKey! : _kPrefsKey,
      );
      if (raw != null && raw.isNotEmpty) {
        final map = Map<String, dynamic>.from(
          (await _decodeMap(raw)) ?? const {},
        );
        if (map.isNotEmpty) {
          _settings = ReaderSettings.fromMap(map);
          notifyListeners();
        }
      }
    } catch (_) {
      // 读取失败用默认值
    }
    _prefsLoaded = true;
  }

  /// 应用「我的」里设的默认阅读模式
  Future<void> _applyPreferredModeIfNeeded() async {
    try {
      _prefs ??= await SharedPreferences.getInstance();
      // 用户若在阅读器里亲手改过 mode，不再用习惯覆盖
      final raw = _prefs?.getString(_kPrefsKey);
      if (raw != null && raw.contains('"mode"')) {
        return;
      }
      final habit = _prefs?.getString('pref_reader_mode') ?? 'scroll';
      final mode = switch (habit) {
        'single' => ReaderMode.singlePage,
        'strip' => ReaderMode.strip,
        'strip_gap' => ReaderMode.stripGap,
        _ => ReaderMode.defaultScroll,
      };
      if (_settings.mode != mode) {
        _settings = _settings.copyWith(mode: mode);
        notifyListeners();
      }
    } catch (_) {}
  }

  /// 小说不支持条漫；无效模式时回退到小说习惯
  Future<void> _ensureModeValidForContent() async {
    try {
      _prefs ??= await SharedPreferences.getInstance();
      if (!_novelMode) return;
      if (_settings.mode == ReaderMode.defaultScroll ||
          _settings.mode == ReaderMode.singlePage) {
        // 若用户从未在阅读器里存过 mode，可套用小说默认习惯
        final raw = _prefs?.getString(_kPrefsKey);
        if (raw == null || !raw.contains('"mode"')) {
          final habit = _prefs?.getString('pref_novel_reader_mode') ?? 'scroll';
          final mode = habit == 'single'
              ? ReaderMode.singlePage
              : ReaderMode.defaultScroll;
          if (_settings.mode != mode) {
            _settings = _settings.copyWith(mode: mode);
          }
        }
        return;
      }
      final habit = _prefs?.getString('pref_novel_reader_mode') ?? 'scroll';
      _settings = _settings.copyWith(
        mode: habit == 'single'
            ? ReaderMode.singlePage
            : ReaderMode.defaultScroll,
      );
    } catch (_) {}
  }

  Future<Map<String, dynamic>?> _decodeMap(String s) async {
    try {
      return Map<String, dynamic>.from(const JsonDecoder().convert(s) as Map);
    } catch (_) {
      return null;
    }
  }

  Future<void> _saveSettings() {
    final key = _workSettings ? _settingsWorkKey! : _kPrefsKey;
    final value = jsonEncode(_settings.toMap());
    final operation = _settingsWrites.then((_) async {
      _prefs ??= await SharedPreferences.getInstance();
      if (!await _prefs!.setString(key, value)) throw StateError('阅读设置保存失败');
      UserDataEvents.changed();
    });
    _settingsWrites = operation.catchError((Object _) {});
    return _settingsWrites;
  }

  Future<void> setWorkSettingsEnabled(bool enabled) async {
    final key = _settingsWorkKey;
    if (key == null) return;
    await _settingsWrites;
    _prefs ??= await SharedPreferences.getInstance();
    if (enabled) {
      if (!await _prefs!.setString(key, jsonEncode(_settings.toMap())))
        throw StateError('单本设置保存失败');
      _workSettings = true;
    } else {
      if (!await _prefs!.remove(key)) throw StateError('单本设置删除失败');
      _prefsLoaded = false;
      await _loadSettings();
    }
    UserDataEvents.changed();
    notifyListeners();
  }

  /// 读取本机进度，若与当前章节匹配则记录待恢复页码
  Future<void> _fetchResumePage(
    String source,
    String workId,
    String chapterId, {
    int? initGeneration,
  }) async {
    final progress = await ReadingProgressCache.read(source, workId);
    if (initGeneration != null && initGeneration != _initGeneration) return;
    if (progress == null) return;
    if (progress.chapterId == chapterId && progress.pageIndex > 0) {
      _resumePageIndex = progress.pageIndex;
      _hasResumePage = true;
    }
  }

  void toggleChapterSort() {
    _chapterSort = _chapterSort == ChapterSort.asc
        ? ChapterSort.desc
        : ChapterSort.asc;
    // 保持当前章节在视图内
    final currentId = currentChapter?.id;
    if (currentId != null) {
      final newIdx = chapters.indexWhere((c) => c.id == currentId);
      if (newIdx >= 0) _currentIndex = newIdx;
    }
    notifyListeners();
  }

  // ─── 预加载下一章 ───────────────────────────────────
  ChapterPayload? _prefetchedPayload;
  String? _prefetchedChapterId;
  String? _prefetchedWorkId;
  Future<void>? _prefetchFuture;
  String? _prefetchRequestedChapterId;
  String? _prefetchRequestedWorkId;

  ChapterPayload? get prefetchedPayload => _prefetchedPayload;

  void clearPrefetchCache() {
    _prefetchGeneration++;
    _prefetchFuture = null;
    _prefetchRequestedChapterId = null;
    _prefetchRequestedWorkId = null;
    _prefetchedPayload = null;
    _prefetchedChapterId = null;
    _prefetchedWorkId = null;
  }

  Future<void> preloadNextChapter() {
    if (_work == null) return Future<void>.value();
    final list = chapters;
    final nextIdx = _currentIndex + 1;
    if (nextIdx >= list.length) return Future<void>.value();
    final nextChapter = list[nextIdx];
    if (_prefetchedWorkId == _work!.workId &&
        _prefetchedChapterId == nextChapter.id &&
        _prefetchedPayload != null) {
      return Future<void>.value();
    }
    final inFlight = _prefetchFuture;
    if (inFlight != null &&
        _prefetchRequestedWorkId == _work!.workId &&
        _prefetchRequestedChapterId == nextChapter.id) {
      return inFlight;
    }
    final request = _performNextChapterPrefetch(nextChapter);
    _prefetchFuture = request;
    _prefetchRequestedWorkId = _work!.workId;
    _prefetchRequestedChapterId = nextChapter.id;
    unawaited(
      request.whenComplete(() {
        if (identical(_prefetchFuture, request)) {
          _prefetchFuture = null;
          _prefetchRequestedWorkId = null;
          _prefetchRequestedChapterId = null;
        }
      }),
    );
    return request;
  }

  Future<void> _performNextChapterPrefetch(ChapterRef nextChapter) async {
    final generation = ++_prefetchGeneration;
    final expectedWorkId = _work!.workId;
    final expectedSource = _work!.source;
    try {
      final provider = CrawlerEngine.instance.providerFor(_work!.source);
      if (provider == null) {
        if (generation == _prefetchGeneration) {
          _prefetchedPayload = null;
          _prefetchedChapterId = null;
          _prefetchedWorkId = null;
        }
        return;
      }
      final data = await provider.getChapter(nextChapter.id);
      if (generation != _prefetchGeneration ||
          _work?.workId != expectedWorkId ||
          _work?.source != expectedSource ||
          _currentIndex + 1 >= chapters.length ||
          chapters[_currentIndex + 1].id != nextChapter.id) {
        return;
      }
      _prefetchedWorkId = expectedWorkId;
      _prefetchedChapterId = nextChapter.id;
      _prefetchedPayload = ChapterPayload.fromJson(data);
    } catch (_) {
      if (generation == _prefetchGeneration) {
        _prefetchedPayload = null;
        _prefetchedChapterId = null;
        _prefetchedWorkId = null;
      }
    }
  }

  ChapterPayload? consumePrefetched(String chapterId) {
    if (_prefetchedWorkId == _work?.workId &&
        _prefetchedChapterId == chapterId &&
        _prefetchedPayload != null) {
      final p = _prefetchedPayload;
      _prefetchedPayload = null;
      _prefetchedChapterId = null;
      _prefetchedWorkId = null;
      return p;
    }
    return null;
  }

  @override
  void dispose() {
    _progressDebounce?.cancel();
    unawaited(flushProgress());
    super.dispose();
  }
}
