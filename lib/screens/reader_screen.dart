import '../models/app_design.dart';

import 'package:flutter/cupertino.dart';

import '../widgets/design_ui.dart';

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../models/feature_plugin.dart';

import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../core/crawler/crawler_engine.dart';
import '../core/image_integrity.dart';
import '../core/novel_paginator.dart';
import '../core/performance_tier.dart';
import '../core/session.dart';
import '../core/source_read_error.dart';
import '../core/system_ui_controller.dart';
import '../models/models.dart';
import '../services/content_cache_manager.dart';
import '../stores/reader_store.dart';
import '../stores/theme_extension_store.dart';
import '../core/storage/storage_backend.dart';
import '../widgets/common.dart';
import '../widgets/studio_ui.dart';

/// Returns a safe persisted-page target once the current content has a known
/// page count. A null result means that layout/controller attachment is not
/// ready yet and the caller must defer consuming the saved position.

int? readerResumeTargetPage({
  required int savedPage,
  required bool novelMode,
  required int novelPageCount,
  required int comicAssetCount,
}) {
  final total = novelMode ? novelPageCount : comicAssetCount;
  if (total <= 0) return null;
  return savedPage.clamp(0, total - 1);
}

enum ReaderScrollBoundaryAction { none, previous, next }

ReaderScrollBoundaryAction readerScrollBoundaryAction({
  required double extentBefore,
  required double extentAfter,
  required ScrollDirection lastDirection,
  required bool isBoundaryEvent,
  double overscroll = 0,
}) {
  if (!isBoundaryEvent) return ReaderScrollBoundaryAction.none;
  final reachedTop =
      extentBefore <= 1 &&
      (lastDirection == ScrollDirection.forward || overscroll < 0);
  if (reachedTop) return ReaderScrollBoundaryAction.previous;
  final reachedBottom =
      extentAfter <= 1 &&
      (lastDirection == ScrollDirection.reverse || overscroll > 0);
  if (reachedBottom) return ReaderScrollBoundaryAction.next;
  return ReaderScrollBoundaryAction.none;
}

/// 阅读器：漫画图片滚动 / 小说文本分段 / 章节导航
///
/// 支持阅读模式：默认滚动 / 单页式(左→右·右→左) / 条漫 / 条漫(带缝隙)
/// 支持阅读设置：方向 / 反转点按 / 侧边留白 / 边缘裁剪 / 双页拆分
/// 漫画与小说均有章节进度条。
class ReaderScreen extends StatefulWidget {
  const ReaderScreen({
    super.key,
    required this.source,
    required this.workId,
    required this.chapterId,
    this.sourceInfo,
    this.work,
  });

  final String source;
  final String workId;
  final String chapterId;
  final SourceInfo? sourceInfo;
  final Work? work;

  @override
  State<ReaderScreen> createState() => _ReaderScreenState();
}

class _ReaderScreenState extends State<ReaderScreen>
    with WidgetsBindingObserver {
  static const _volumeChannel = MethodChannel('arcshelf/volume_keys');
  late final ReaderStore _store;
  late final AppSession _session;
  final _scrollCtrl = ScrollController();
  PageController _pageCtrl = PageController(keepPage: false);
  bool _readerStarting = true;
  Object? _readerStartError;
  int _currentPage = 0;

  /// 上次应用到 PageView 的反转状态（变化时重建 controller，立即生效）
  bool? _pageReverseApplied;

  /// 小说单页模式总页数（按屏分页后更新）
  int _novelPageCount = 1;
  int _resumeApplyAttempts = 0;
  bool _resumeApplyScheduled = false;
  bool? _nativeVolumeCaptureEnabled;
  ReaderOrientation? _appliedOrientation;
  Timer? _autoNextTimer;
  String? _autoNextTriggeredChapter;
  String? _previousBoundaryTriggeredChapter;
  String? _pendingEndAnchorChapter;
  String? _continuousEndAnchorChapter;
  bool _stickToChapterEnd = false;
  ScrollDirection _lastUserScrollDirection = ScrollDirection.idle;
  final Map<String, _ContinuousChapterKeys> _continuousKeys = {};
  int _continuousActiveSegment = 0;
  int _continuousChapterLoadRevision = -1;
  String? _continuousActivationTarget;
  int _continuousLatestPage = 0;
  double _continuousLatestProgress = 0;

  /// 已处理过 ready 回调的章节 key（source+workId+chapterId+payload标识），
  /// 避免每次 rebuild 都重置滚动/页码导致无法下滑
  String? _lastReadyKey;
  final _novelViewportKey = GlobalKey();
  final Map<int, GlobalKey> _novelItemKeys = {};
  int? _novelSeekPage;
  int _novelSeekGeneration = 0;
  bool _novelCaptureScheduled = false;

  /// 阅读时长累计
  Timer? _readTimer;
  DateTime? _readTickAt;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _session = context.read<AppSession>();
    _store = context.read<ReaderStore>();
    unawaited(_startReader());
    _store.addListener(_onReaderStateChanged);
    ThemeExtensionStore.instance.addListener(_onAppearanceChanged);
    _scrollCtrl.addListener(_onScroll);
    if (Platform.isAndroid) {
      _volumeChannel.setMethodCallHandler(_onNativeVolumeMethod);
      WidgetsBinding.instance.addPostFrameCallback((_) => _syncVolumeCapture());
    } else {
      HardwareKeyboard.instance.addHandler(_onHardwareKey);
    }
    _readTickAt = DateTime.now();
    _startReadTimer();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _syncSystemUi(_store.toolbarVisible, force: true);
      _syncReaderOrientation(force: true);
    });
  }

  void _onAppearanceChanged() {
    if (!mounted) return;
    setState(() {});
    _syncSystemUi(_store.toolbarVisible, force: true);
  }

  Future<void> _startReader() async {
    try {
      // ReaderStore is shared across routes. Its previous payload can remain
      // ready while init flushes progress and restores settings from disk.
      await _store.init(
        source: widget.source,
        workId: widget.workId,
        chapterId: widget.chapterId,
        sourceInfo: widget.sourceInfo,
        work: widget.work,
      );
    } catch (error) {
      _readerStartError = error;
    }
    if (mounted) setState(() => _readerStarting = false);
  }

  @override
  void dispose() {
    // Ancestor lookup is unsafe here even while State.mounted is still true.
    // Stop callbacks first, then flush using references captured at startup.
    _readTimer?.cancel();
    _readTimer = null;
    _flushReadingTime(stop: true);
    unawaited(_store.flushProgress());
    WidgetsBinding.instance.removeObserver(this);
    _store.removeListener(_onReaderStateChanged);
    ThemeExtensionStore.instance.removeListener(_onAppearanceChanged);
    if (Platform.isAndroid) {
      _volumeChannel.setMethodCallHandler(null);
      _setNativeVolumeCapture(false);
    } else {
      HardwareKeyboard.instance.removeHandler(_onHardwareKey);
    }
    _autoNextTimer?.cancel();
    _scrollCtrl.removeListener(_onScroll);
    _scrollCtrl.dispose();
    _pageCtrl.dispose();
    // SystemChrome 是进程级状态：退出阅读器必须同时恢复主界面系统栏和竖屏。
    AppSystemUiController.restoreMain();
    super.dispose();
  }

  void _startReadTimer() {
    _readTimer?.cancel();
    _readTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => _flushReadingTime(),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _readTickAt = DateTime.now();
      _startReadTimer();
      _syncVolumeCapture();
      _syncSystemUi(_store.toolbarVisible, force: true);
      _syncReaderOrientation(force: true);
      return;
    }
    _readTimer?.cancel();
    _readTimer = null;
    _flushReadingTime(stop: true);
    unawaited(_store.flushProgress());
    _setNativeVolumeCapture(false);
  }

  void _flushReadingTime({bool stop = false}) {
    final start = _readTickAt;
    if (start == null) return;
    final now = DateTime.now();
    final sec = now.difference(start).inSeconds;
    _readTickAt = stop ? null : now;
    if (sec <= 0) return;
    // Time statistics must not interrupt the independent local page/chapter
    // flush or leave a periodic timer running if persistence fails.
    unawaited(
      Future<void>.sync(() => _session.addReadingSeconds(sec))
          .catchError((Object _) {}),
    );
  }

  /// 音量键翻页（设置里可开关；开启时吞掉系统调音量）
  bool _onHardwareKey(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    final key = event.logicalKey;
    if (key != LogicalKeyboardKey.audioVolumeUp &&
        key != LogicalKeyboardKey.audioVolumeDown) {
      return false;
    }
    return _turnByVolume(key == LogicalKeyboardKey.audioVolumeUp);
  }

  Future<dynamic> _onNativeVolumeMethod(MethodCall call) async {
    if (call.method != 'volumeKey') return null;
    _turnByVolume(call.arguments == 'up');
    return true;
  }

  void _onReaderStateChanged() {
    if (_store.loading || _store.chapterTransitioning) {
      _autoNextTimer?.cancel();
    }
    _syncVolumeCapture();
    _syncReaderOrientation();
  }

  void _syncVolumeCapture() {
    if (!Platform.isAndroid || !mounted) return;
    final enabled =
        _store.settings.volumeKeyTurnPage &&
        !_store.toolbarVisible &&
        !_store.loading &&
        !_store.chapterTransitioning &&
        _store.payload != null;
    _setNativeVolumeCapture(enabled);
  }

  void _setNativeVolumeCapture(bool enabled) {
    if (!Platform.isAndroid) return;
    if (_nativeVolumeCaptureEnabled == enabled) return;
    _nativeVolumeCaptureEnabled = enabled;
    _volumeChannel
        .invokeMethod<bool>('setCapture', {'enabled': enabled})
        .catchError((_) => false);
  }

  bool _turnByVolume(bool isUp) {
    final s = _store;
    // 关闭时交给系统调音量
    if (!s.settings.volumeKeyTurnPage) return false;
    if (s.loading || s.payload == null) return true;
    // 工具栏打开时不翻页，方便临时调系统音量
    if (s.toolbarVisible) return false;

    final reverse = s.settings.reverseTapArea;
    // 默认：音量+ 上一页/上滑，音量- 下一页/下滑；反转点按时对调
    final next = reverse ? isUp : !isUp;
    if (s.novelMode) {
      if (s.settings.mode == ReaderMode.singlePage) {
        _gotoNovelPage(_novelPageCount, next ? 1 : -1);
      } else if (_scrollCtrl.hasClients) {
        if (next && _isAtScrollEnd) {
          if (s.continuousFlowEnabled) {
            _maybeLoadNextContinuousChapter(force: true);
          } else {
            _requestBoundaryNext();
          }
          return true;
        }
        final delta = next ? 320.0 : -320.0;
        final target = (_scrollCtrl.offset + delta).clamp(
          0.0,
          _scrollCtrl.position.maxScrollExtent,
        );
        _scrollCtrl.animateTo(
          target,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    } else {
      if (s.settings.mode == ReaderMode.singlePage) {
        _gotoPage(s.payload!, next ? 1 : -1);
      } else if (_scrollCtrl.hasClients) {
        if (next && _isAtScrollEnd) {
          if (s.continuousFlowEnabled) {
            _maybeLoadNextContinuousChapter(force: true);
          } else {
            _requestBoundaryNext();
          }
          return true;
        }
        final delta = next ? 420.0 : -420.0;
        final target = (_scrollCtrl.offset + delta).clamp(
          0.0,
          _scrollCtrl.position.maxScrollExtent,
        );
        _scrollCtrl.animateTo(
          target,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    }
    return true;
  }

  /// 反转点按立即生效：重建 PageController，避免要等切章
  void _applyPageReverse(bool reverse) {
    if (_pageReverseApplied == reverse) return;
    _pageReverseApplied = reverse;
    final page = _currentPage;
    final old = _pageCtrl;
    _pageCtrl = PageController(
      initialPage: page.clamp(0, 99999),
      keepPage: false,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      try {
        old.dispose();
      } catch (_) {}
    });
  }

  void _onScroll() {
    if (!_scrollCtrl.hasClients) return;
    if (_store.continuousFlowEnabled) {
      _syncContinuousViewportProgress();
      _maybeLoadNextContinuousChapter();
      return;
    }
    if (_store.novelMode && _store.settings.mode != ReaderMode.singlePage) {
      _scheduleNovelCapture();
      return;
    }
    final pos = _scrollCtrl.position;
    if (pos.maxScrollExtent <= 0) return;
    final progress = pos.pixels / pos.maxScrollExtent;
    // 静默更新进度，避免滚动中 notify 重建整章
    _store.updateChapterProgress(progress);
    final payload = _store.payload;
    final total = payload == null ? 1 : _payloadUnitCount(payload);
    if (total <= 1) return;
    final page = (progress * (total - 1)).round().clamp(0, total - 1);
    _store.setPage(page);
  }

  bool get _isAtScrollEnd =>
      _scrollCtrl.hasClients && _scrollCtrl.position.extentAfter <= 1;

  bool _onScrollNotification(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical) return false;
    if (_novelSeekPage != null) {
      if (notification is UserScrollNotification &&
          notification.direction != ScrollDirection.idle) {
        _novelSeekGeneration++;
        _novelSeekPage = null;
        _store.clearResumePage();
      } else {
        return false;
      }
    }
    if (notification is UserScrollNotification &&
        notification.direction != ScrollDirection.idle) {
      _lastUserScrollDirection = notification.direction;
      // A previous-chapter transition may temporarily pin the viewport to the
      // old chapter's end. The first real user gesture must take control back
      // from that anchor, including continuous-reading mode.
      _stickToChapterEnd = false;
      _continuousEndAnchorChapter = null;
    }
    if (_store.continuousFlowEnabled) {
      final action = readerScrollBoundaryAction(
        extentBefore: notification.metrics.extentBefore,
        extentAfter: notification.metrics.extentAfter,
        lastDirection: _lastUserScrollDirection,
        isBoundaryEvent:
            notification is ScrollEndNotification ||
            notification is OverscrollNotification,
        overscroll: notification is OverscrollNotification
            ? notification.overscroll
            : 0,
      );
      if (action == ReaderScrollBoundaryAction.previous) {
        _maybeLoadPreviousContinuousChapter(force: true);
      } else if (action == ReaderScrollBoundaryAction.next) {
        _maybeLoadNextContinuousChapter(force: true);
      } else {
        _maybeLoadNextContinuousChapter();
      }
      return false;
    }
    if (notification is UserScrollNotification) {
      if (notification.direction != ScrollDirection.idle) {
        _lastUserScrollDirection = notification.direction;
        _stickToChapterEnd = false;
      }
      if (notification.direction == ScrollDirection.forward) {
        _autoNextTimer?.cancel();
      }
    }

    final action = readerScrollBoundaryAction(
      extentBefore: notification.metrics.extentBefore,
      extentAfter: notification.metrics.extentAfter,
      lastDirection: _lastUserScrollDirection,
      isBoundaryEvent:
          notification is ScrollEndNotification ||
          notification is OverscrollNotification,
      overscroll: notification is OverscrollNotification
          ? notification.overscroll
          : 0,
    );
    switch (action) {
      case ReaderScrollBoundaryAction.previous:
        _autoNextTimer?.cancel();
        if (notification is ScrollEndNotification) {
          unawaited(_requestBoundaryPrevious());
        }
        break;
      case ReaderScrollBoundaryAction.next:
        final s = _store;
        if (s.currentIndex >= s.chapters.length - 1 ||
            !s.settings.autoNextChapter) {
          if (notification is ScrollEndNotification) {
            _requestBoundaryNext();
          }
        } else {
          _scheduleAutoNext(const Duration(milliseconds: 650));
        }
        break;
      case ReaderScrollBoundaryAction.none:
        if (notification.metrics.extentAfter > 1) {
          _autoNextTimer?.cancel();
        }
        break;
    }
    return false;
  }

  void _scheduleAutoNext(Duration delay) {
    final s = _store;
    final chapterId = s.payload?.chapterId;
    if (chapterId == null ||
        !s.settings.autoNextChapter ||
        s.loading ||
        s.chapterTransitioning ||
        s.currentIndex >= s.chapters.length - 1 ||
        _autoNextTriggeredChapter == chapterId) {
      return;
    }
    _autoNextTimer?.cancel();
    _autoNextTimer = Timer(delay, () async {
      if (!mounted || _store.payload?.chapterId != chapterId) return;
      _autoNextTriggeredChapter = chapterId;
      final advanced = await _store.autoNext(chapterId);
      if (!advanced && mounted && _store.payload?.chapterId == chapterId) {
        _autoNextTriggeredChapter = null;
        _showChapterTransitionError();
      }
    });
  }

  Future<void> _requestBoundaryPrevious() async {
    final s = _store;
    final chapterId = s.payload?.chapterId;
    if (chapterId == null || s.loading || s.chapterTransitioning) return;
    if (s.currentIndex <= 0) {
      _showChapterBoundaryMessage('已经是第一章');
      return;
    }
    if (_previousBoundaryTriggeredChapter == chapterId) return;
    final targetChapter = s.chapters[s.currentIndex - 1];
    _previousBoundaryTriggeredChapter = chapterId;
    _pendingEndAnchorChapter = targetChapter.id;
    final moved = await s.prev();
    if (!mounted) return;
    if (!moved) {
      _pendingEndAnchorChapter = null;
      _previousBoundaryTriggeredChapter = null;
      if (s.payload?.chapterId == chapterId) {
        _showChapterTransitionError();
      }
    }
  }

  Future<bool> _navigatePrevious() async {
    final s = _store;
    if (s.currentIndex <= 0 || s.loading || s.chapterTransitioning) {
      return false;
    }
    final moved = await s.prev();
    if (!mounted) return moved;
    if (!moved) {
      _pendingEndAnchorChapter = null;
      _showChapterTransitionError();
    }
    return moved;
  }

  Future<bool> _navigateNext() async {
    final moved = await _store.next();
    if (mounted && !moved) _showChapterTransitionError();
    return moved;
  }

  Future<bool> _navigateToChapter(int index) async {
    final moved = await _store.goChapter(index);
    if (mounted && !moved) _showChapterTransitionError();
    return moved;
  }

  void _showChapterTransitionError() {
    final error = _store.takeChapterTransitionError();
    if (error == null) return;
    final message = error.contains('内容为空') || error.contains('标识不匹配')
        ? '$error，已保留当前章节'
        : '${_resolveErrorMessage(error)}，已保留当前章节';
    _showChapterBoundaryMessage(message);
  }

  void _requestBoundaryNext() {
    final s = _store;
    final chapterId = s.payload?.chapterId;
    if (chapterId == null || s.loading || s.chapterTransitioning) return;
    if (s.currentIndex >= s.chapters.length - 1) {
      _showChapterBoundaryMessage('已经是最后一章');
      return;
    }
    if (!s.settings.autoNextChapter) {
      _showChapterBoundaryMessage('自动下一章已关闭，可在底栏手动切章');
      return;
    }
    _scheduleAutoNext(const Duration(milliseconds: 120));
  }

  void _showChapterBoundaryMessage(String message) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(message),
        duration: const Duration(milliseconds: 1200),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // ★ 官方 best-practice：缩小 rebuild 范围
    // 内容和工具栏独立更新；异步加载的目录/正文也必须刷新工具栏。
    final novelPaper = context.select<ReaderStore, Color?>(
      (s) => s.novelMode
          ? NovelThemePalette.of(
              s.settings.novelTheme,
              brightness: Theme.of(context).brightness,
            ).background
          : null,
    );
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: AppSystemUiController.overlayStyleFor(
        ThemeData.estimateBrightnessForColor(
          novelPaper ?? Theme.of(context).colorScheme.surface,
        ),
      ),
      child: Scaffold(
        body: Stack(
          children: [
            Selector<ReaderStore, String>(
              // 含 reverseTapArea：否则「反转点按」改完要等切章才重建
              selector: (_, s) =>
                  '$_readerStarting|${s.work?.source}|${s.work?.workId}|${s.chapterLoadRevision}|'
                  '${s.loading}|${s.error}|${s.payload?.chapterId}|${s.currentIndex}|'
                  '${s.settings.mode.index}|${s.settings.stripGap}|${s.settings.sidePadding}|'
                  '${s.settings.edgeCrop}|${s.settings.novelFontSize}|${s.settings.novelLineHeight}|'
                  '${s.settings.novelTheme.index}|${s.settings.novelIndent}|'
                  '${s.settings.reverseTapArea}|${s.settings.chapterAdvanceMode.index}|'
                  '${s.chapterTransitioning}|${s.continuousSegments.length}|'
                  '${s.continuousLoadingNext}|${s.continuousLoadingPrevious}|'
                  '${s.continuousLoadError}|'
                  '${ThemeExtensionStore.instance.active?.hash}|${Theme.of(context).brightness}',
              builder: (context, _, __) {
                final s = context.read<ReaderStore>();
                if (_readerStarting) return _ReaderSkeleton.novel('');
                if (_readerStartError != null) {
                  return ErrorRetry(
                    message: '阅读器初始化失败，请重试',
                    onRetry: () {
                      setState(() {
                        _readerStarting = true;
                        _readerStartError = null;
                        _lastReadyKey = null;
                      });
                      unawaited(_startReader());
                    },
                  );
                }
                if (!s.loading && s.payload != null) {
                  final key =
                      '${s.work?.source}|${s.work?.workId}|${s.payload?.chapterId}|'
                      '${s.currentIndex}|${s.chapterLoadRevision}';
                  if (key != _lastReadyKey) {
                    _lastReadyKey = key;
                    _onChapterReady(s);
                  } else if (s.continuousFlowEnabled &&
                      _continuousChapterLoadRevision != s.chapterLoadRevision) {
                    // 在当前章节内打开连续模式：保留现有滚动位置，只建立连续流，
                    // 不按“新章节加载”重置到章首。
                    _continuousChapterLoadRevision = s.chapterLoadRevision;
                    _continuousActiveSegment = 0;
                    _syncContinuousKeys(s.continuousSegments);
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (mounted) {
                        _maybeLoadNextContinuousChapter(force: true);
                      }
                    });
                  } else if (!s.continuousFlowEnabled &&
                      _continuousChapterLoadRevision != -1) {
                    _continuousChapterLoadRevision = -1;
                    _continuousKeys.clear();
                  }
                }
                return _buildContentSafely(s);
              },
            ),
            Selector<ReaderStore, (bool, Object)>(
              selector: (_, s) => (
                s.toolbarVisible,
                (
                  s.page,
                  s.chapterProgress,
                  s.work,
                  s.payload,
                  s.currentIndex,
                  s.settings,
                  s.novelMode,
                  s.loading,
                  s.chapterTransitioning,
                  ThemeExtensionStore.instance.active?.hash,
                  Theme.of(context).brightness,
                ),
              ),
              builder: (context, tuple, __) {
                final visible = tuple.$1;
                _syncSystemUi(visible);
                if (!visible) return const SizedBox.shrink();
                final s = context.read<ReaderStore>();
                return Stack(children: [_buildTopBar(s), _buildBottomBar(s)]);
              },
            ),
          ],
        ),
      ),
    );
  }

  bool? _lastUiImmersive;
  void _syncSystemUi(bool toolbarVisible, {bool force = false}) {
    final immersive = !toolbarVisible;
    if (!force && immersive == _lastUiImmersive) return;
    _lastUiImmersive = immersive;
    AppSystemUiController.showReaderUi(toolbarVisible: toolbarVisible);
  }

  void _syncReaderOrientation({bool force = false}) {
    final orientation = _store.settings.orientation;
    if (!force && orientation == _appliedOrientation) return;
    _appliedOrientation = orientation;
    AppSystemUiController.setReaderOrientations(
      _deviceOrientationsFor(orientation),
    );
  }

  /// 章节就绪后：恢复阅读进度 或 重置到章节开头，并预取前几页图片
  void _onChapterReady(ReaderStore s) {
    _novelSeekGeneration++;
    _novelSeekPage = null;
    _novelItemKeys.clear();
    final readyChapterId = s.payload?.chapterId;
    final enterAtEnd = _pendingEndAnchorChapter == readyChapterId;
    if (enterAtEnd) {
      _pendingEndAnchorChapter = null;
      _stickToChapterEnd = true;
    } else {
      _stickToChapterEnd = false;
    }
    if (s.continuousFlowEnabled) {
      final sameFlow =
          _continuousChapterLoadRevision == s.chapterLoadRevision &&
          s.continuousSegments.any(
            (segment) => segment.chapter.id == s.payload?.chapterId,
          );
      if (sameFlow) return;
      _continuousChapterLoadRevision = s.chapterLoadRevision;
      _continuousActiveSegment = 0;
      _continuousActivationTarget = null;
      _continuousEndAnchorChapter = null;
      _syncContinuousKeys(s.continuousSegments);
    } else {
      _continuousChapterLoadRevision = -1;
      _continuousEndAnchorChapter = null;
      _continuousKeys.clear();
    }
    _autoNextTimer?.cancel();
    _autoNextTriggeredChapter = null;
    _previousBoundaryTriggeredChapter = null;
    _lastUserScrollDirection = ScrollDirection.idle;
    _resumeApplyAttempts = 0;
    _resumeApplyScheduled = false;
    if (s.novelMode && s.settings.mode == ReaderMode.singlePage) {
      // The previous chapter's page count is not valid for this chapter. The
      // paginator publishes the real count after layout; until then progress
      // restoration must wait instead of clamping against stale data.
      _novelPageCount = 0;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // 1. 进度恢复（仅首次进入当前章节）
      if (enterAtEnd) {
        _jumpToChapterEnd();
      } else if (s.hasResumePage) {
        _applyResume(s);
      } else if (s.settings.mode == ReaderMode.singlePage) {
        // 2. 章节切换后重置滚动/页码到开头
        if (_pageCtrl.hasClients && _currentPage != 0) {
          _pageCtrl.jumpToPage(0);
          _currentPage = 0;
        }
      } else {
        if (_scrollCtrl.hasClients && _scrollCtrl.offset > 0) {
          _scrollCtrl.jumpTo(0);
        }
      }
      // 3. 预取本章前若干张 + 当前页附近，真机滚屏更顺、少闪
      _precacheChapterImages(s);
      if (s.continuousFlowEnabled) {
        _maybeLoadNextContinuousChapter(force: true);
      }
    });
  }

  bool _onScrollMetricsNotification(ScrollMetricsNotification notification) {
    if (_stickToChapterEnd) _jumpToChapterEnd();
    if (_continuousEndAnchorChapter != null) {
      _jumpToContinuousChapterEnd();
    }
    return false;
  }

  void _jumpToChapterEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_stickToChapterEnd || !_scrollCtrl.hasClients) return;
      final position = _scrollCtrl.position;
      final max = position.maxScrollExtent;
      if ((position.pixels - max).abs() > 1) {
        _scrollCtrl.jumpTo(max);
      }
      final payload = _store.payload;
      if (payload == null) return;
      final total = _payloadUnitCount(payload);
      if (total <= 0) return;
      _store.setPage(total - 1);
      _store.updateChapterProgress(1);
    });
  }

  void _jumpToContinuousChapterEnd() {
    final chapterId = _continuousEndAnchorChapter;
    if (!mounted || chapterId == null || !_scrollCtrl.hasClients) return;
    final segments = _store.continuousSegments;
    final segment = segments.cast<ContinuousChapterSegment?>().firstWhere(
      (item) => item?.chapter.id == chapterId,
      orElse: () => null,
    );
    if (segment == null) {
      _continuousEndAnchorChapter = null;
      return;
    }
    final keys = _continuousKeys[chapterId];
    final target = keys?.itemKeys.isNotEmpty == true
        ? keys!.itemKeys.last.currentContext
        : keys?.headerKey.currentContext;
    if (target == null) return;
    Scrollable.ensureVisible(
      target,
      alignment: 1,
      duration: Duration.zero,
      curve: Curves.linear,
    );
  }

  void _precacheChapterImages(ReaderStore s) {
    final payload = s.payload;
    if (payload == null || payload.assets.isEmpty) return;
    final perf = PerformanceConfig.profile;
    final referer =
        (s.sourceInfo?.adapterConfig['cdn_referer'] as String?) ??
        (CrawlerEngine.instance
                .sourceDef(s.work?.source ?? '')
                ?.config['cdn_referer']
            as String?) ??
        '';
    final headers = <String, String>{
      'User-Agent':
          'Mozilla/5.0 (Linux; Android 12; Pixel 6) AppleWebKit/537.36 '
          '(KHTML, like Gecko) Chrome/114.0.0.0 Mobile Safari/537.36',
      'Accept': 'image/webp,image/apng,image/*,*/*;q=0.8',
      if (referer.isNotEmpty) 'Referer': referer,
    };
    final start = s.page.clamp(0, payload.assets.length - 1);
    final ahead = perf.prefetchCount;
    final from = (start - 1).clamp(0, payload.assets.length - 1);
    final to = (start + ahead - 1).clamp(0, payload.assets.length - 1);
    for (var i = from; i <= to; i++) {
      final url = payload.assets[i].url;
      if (url.isEmpty || url.startsWith('file://')) continue;
      // Warm only the disk cache. precacheImage decodes the original bitmap;
      // a handful of tall strip pages can exhaust the raster/GPU heap before
      // they are visible. _OnlineImage validates and size-bounds the decode.
      unawaited(
        ContentCacheManager.instance
            .downloadFile(url, key: url, authHeaders: headers)
            .then<void>((_) {})
            .catchError((_) {}),
      );
    }
  }

  void _applyResume(ReaderStore s) {
    if (!s.hasResumePage) return;
    final page = s.resumePageIndex;
    final payload = s.payload;
    if (payload == null) {
      _scheduleResumeRetry();
      return;
    }

    if (s.settings.mode == ReaderMode.singlePage) {
      final target = readerResumeTargetPage(
        savedPage: page,
        novelMode: s.novelMode,
        novelPageCount: _novelPageCount,
        comicAssetCount: payload.assets.length,
      );
      if (target == null || !_pageCtrl.hasClients) {
        _scheduleResumeRetry();
        return;
      }
      s.clearResumePage();
      _pageCtrl.jumpToPage(target);
      _currentPage = target;
      return;
    }

    if (!_scrollCtrl.hasClients) {
      _scheduleResumeRetry();
      return;
    }
    if (s.novelMode && !s.continuousFlowEnabled) {
      _seekNovelParagraph(page);
      return;
    }
    s.clearResumePage();
    final max = _scrollCtrl.position.maxScrollExtent;
    if (max > 0) {
      final total = _payloadUnitCount(payload);
      final denominator = (total - 1).clamp(1, 1 << 30);
      final ratio = (page / denominator).clamp(0.0, 1.0);
      _scrollCtrl.jumpTo(max * ratio);
    }
  }

  void _scheduleNovelCapture() {
    if (_novelCaptureScheduled ||
        _novelSeekPage != null ||
        _store.hasResumePage)
      return;
    _novelCaptureScheduled = true;
    final chapter = _store.payload?.chapterId;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _novelCaptureScheduled = false;
      if (!mounted ||
          chapter != _store.payload?.chapterId ||
          _novelSeekPage != null)
        return;
      final viewport = _globalRect(_novelViewportKey);
      if (viewport == null) return;
      int? first;
      for (final entry in _novelItemKeys.entries) {
        final rect = _globalRect(entry.value);
        if (rect != null &&
            rect.bottom > viewport.top + 1 &&
            rect.top < viewport.bottom) {
          if (first == null || entry.key < first) first = entry.key;
        }
      }
      if (first != null) {
        final count = _store.payload?.paragraphs.length ?? 0;
        _store.updateChapterProgress(first / (count - 1).clamp(1, 1 << 30));
        _store.setPage(first);
      }
      _novelItemKeys.removeWhere((_, key) => key.currentContext == null);
    });
  }

  /// Lazy lists estimate their total height. Use that only to reach the target's
  /// neighborhood, then align its real render box before committing progress.
  void _seekNovelParagraph(int page) {
    final count = _store.payload?.paragraphs.length ?? 0;
    if (count == 0) return;
    final target = page.clamp(0, count - 1);
    _novelSeekPage = target;
    _autoNextTimer?.cancel();
    _seekNovelStep(target, ++_novelSeekGeneration, 0);
  }

  void _seekNovelStep(int target, int generation, int attempt) {
    if (!mounted ||
        generation != _novelSeekGeneration ||
        !_scrollCtrl.hasClients)
      return;
    final key = _novelItemKeys[target];
    final targetContext = key?.currentContext;
    final rect = _globalRect(key);
    final viewport = _globalRect(_novelViewportKey);
    if (targetContext != null && rect != null) {
      Scrollable.ensureVisible(
        targetContext,
        alignment: 0,
        duration: Duration.zero,
      );
      _novelSeekPage = null;
      _store.clearResumePage();
      _store.setPage(target);
      final count = _store.payload?.paragraphs.length ?? 1;
      _store.updateChapterProgress(
        target / (count - 1).clamp(1, 1 << 30),
        notify: true,
      );
      return;
    }
    if (attempt >= 24) {
      // Keep the durable saved index if layout is not ready. A real user scroll
      // cancels this pending anchor and becomes authoritative instead.
      return;
    }
    final boxes = <(int, Rect)>[
      for (final entry in _novelItemKeys.entries)
        if (_globalRect(entry.value) case final Rect box) (entry.key, box),
    ];
    final position = _scrollCtrl.position;
    double offset;
    if (boxes.isNotEmpty && viewport != null) {
      boxes.sort(
        (a, b) => (a.$1 - target).abs().compareTo((b.$1 - target).abs()),
      );
      final nearest = boxes.first;
      final average =
          boxes.fold<double>(0, (sum, box) => sum + box.$2.height) /
          boxes.length;
      offset =
          position.pixels +
          nearest.$2.top -
          viewport.top +
          (target - nearest.$1) * average;
    } else {
      final count = _store.payload?.paragraphs.length ?? 1;
      offset =
          position.maxScrollExtent * target / (count - 1).clamp(1, 1 << 30);
    }
    _scrollCtrl.jumpTo(offset.clamp(0.0, position.maxScrollExtent));
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _seekNovelStep(target, generation, attempt + 1),
    );
    WidgetsBinding.instance.scheduleFrame();
  }

  void _scheduleResumeRetry() {
    if (_resumeApplyScheduled || _resumeApplyAttempts >= 4) return;
    final chapterId = _store.payload?.chapterId;
    _resumeApplyScheduled = true;
    _resumeApplyAttempts++;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _resumeApplyScheduled = false;
      if (!mounted ||
          !_store.hasResumePage ||
          _store.payload?.chapterId != chapterId) {
        return;
      }
      _applyResume(_store);
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  Widget _buildContent(ReaderStore s) {
    if (s.loading) {
      return _ReaderSkeleton.novel(
        sanitizeNovelText(s.currentChapter?.title ?? ''),
      );
    }
    if (s.error != null) {
      return ErrorRetry(
        message: _resolveErrorMessage(s.error!),
        onRetry: () {
          final work = s.work;
          unawaited(
            s.loadChapter(
              source: work?.source ?? widget.source,
              workId: work?.workId ?? widget.workId,
              chapterId: s.currentChapter?.id ?? widget.chapterId,
              sourceInfo: s.sourceInfo,
            ),
          );
        },
      );
    }
    final payload = s.payload;
    if (payload == null) {
      return const EmptyState(icon: Icons.menu_book_outlined, title: '章节内容为空');
    }

    if (s.novelMode) {
      if (s.continuousFlowEnabled) {
        return _buildContinuousReader(s);
      }
      return _buildNovel(s, payload);
    }
    if (s.continuousFlowEnabled) {
      return _buildContinuousReader(s);
    }
    return _buildComic(s, payload);
  }

  Widget _buildContentSafely(ReaderStore store) {
    try {
      return NotificationListener<ScrollMetricsNotification>(
        onNotification: _onScrollMetricsNotification,
        child: _buildContent(store),
      );
    } catch (error, stackTrace) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'ArcShelf reader',
          context: ErrorDescription(
            'while building chapter ${store.currentChapter?.id ?? 'unknown'}',
          ),
        ),
      );
      return ErrorRetry(
        message: '本章内容渲染失败，已阻止阅读器崩溃',
        onRetry: () => _reloadCurrentChapter(store),
      );
    }
  }

  void _reloadCurrentChapter(ReaderStore store) {
    final work = store.work;
    unawaited(
      store.loadChapter(
        source: work?.source ?? widget.source,
        workId: work?.workId ?? widget.workId,
        chapterId: store.currentChapter?.id ?? widget.chapterId,
        sourceInfo: store.sourceInfo,
      ),
    );
  }

  String _resolveErrorMessage(String raw) => sourceReadErrorMessage(raw);

  int _payloadUnitCount(ChapterPayload payload) =>
      payload.contentType == ContentType.novel
      ? payload.paragraphs.length
      : payload.assets.length;

  void _syncContinuousKeys(List<ContinuousChapterSegment> segments) {
    final activeIds = segments.map((segment) => segment.chapter.id).toSet();
    _continuousKeys.removeWhere((id, _) => !activeIds.contains(id));
    for (final segment in segments) {
      final count = _payloadUnitCount(segment.payload);
      final current = _continuousKeys[segment.chapter.id];
      if (current == null || current.itemKeys.length != count) {
        _continuousKeys[segment.chapter.id] = _ContinuousChapterKeys(count);
      }
    }
  }

  Widget _buildContinuousItemSafely({
    required ReaderStore store,
    required ContinuousChapterSegment segment,
    required int localIndex,
    required NovelThemePalette palette,
    required ReaderSettings settings,
    required String referer,
  }) {
    try {
      final keys = _continuousKeys[segment.chapter.id];
      if (keys == null) {
        _syncContinuousKeys(store.continuousSegments);
        return const SizedBox.shrink();
      }
      final payload = segment.payload;
      final isNovel = payload.contentType == ContentType.novel;
      if (localIndex < 0) {
        return _buildContinuousChapterHeader(
          key: keys.headerKey,
          segment: segment,
          isNovel: isNovel,
          palette: palette,
          settings: settings,
        );
      }
      final count = _payloadUnitCount(payload);
      if (localIndex >= count || localIndex >= keys.itemKeys.length) {
        // The segment list can be replaced by an async chapter request between
        // frames. Keep the list mounted instead of allowing a stale index to
        // escape into Flutter's global ErrorWidget.
        return const SizedBox.shrink();
      }
      if (isNovel) {
        final paragraphs = payload.paragraphs;
        if (localIndex >= paragraphs.length) return const SizedBox.shrink();
        final raw = paragraphs[localIndex];
        final isDialog =
            raw.startsWith('"') ||
            raw.startsWith('「') ||
            raw.startsWith('“') ||
            raw.startsWith('『');
        final text = settings.novelIndent && !isDialog
            ? '\u3000\u3000$raw'
            : raw;
        return KeyedSubtree(
          key: keys.itemKeys[localIndex],
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              20 + settings.sidePadding,
              0,
              20 + settings.sidePadding,
              14,
            ),
            child: Text(
              text,
              style: TextStyle(
                fontSize: settings.novelFontSize,
                height: settings.novelLineHeight,
                letterSpacing: 0.2,
                color: palette.text,
              ),
              textAlign: TextAlign.justify,
            ),
          ),
        );
      }

      final assets = payload.assets;
      if (localIndex >= assets.length) return const SizedBox.shrink();
      final asset = assets[localIndex];
      final gap = settings.mode == ReaderMode.stripGap
          ? settings.stripGap
          : settings.mode == ReaderMode.defaultScroll
          ? 4.0
          : 0.0;
      return KeyedSubtree(
        key: keys.itemKeys[localIndex],
        child: Padding(
          padding: EdgeInsets.only(
            left: settings.sidePadding,
            right: settings.sidePadding,
            bottom: gap,
          ),
          child: _ComicImage(
            ticketOrUrl: asset.url,
            fallbacks: asset.fallbacks,
            index: localIndex + 1,
            total: assets.length,
            enableZoom: false,
            onToggleToolbar: store.toggleToolbar,
            referer: referer,
            cropFraction: settings.edgeCrop / 100,
          ),
        ),
      );
    } catch (error, stackTrace) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'ArcShelf continuous reader',
          context: ErrorDescription(
            'while building ${segment.chapter.id} item $localIndex',
          ),
        ),
      );
      return const SizedBox.shrink();
    }
  }

  void _maybeLoadNextContinuousChapter({bool force = false}) {
    final s = _store;
    if (!mounted ||
        !s.continuousFlowEnabled ||
        s.continuousSegments.isEmpty ||
        s.continuousLoadingNext ||
        s.continuousLoadingPrevious) {
      return;
    }
    final last = s.continuousSegments.last;
    if (last.chapterIndex >= s.chapters.length - 1) return;
    if (s.continuousLoadError != null && !force) return;
    if (!force) {
      if (!_scrollCtrl.hasClients) return;
      final position = _scrollCtrl.position;
      if (position.extentAfter > position.viewportDimension * 1.5) return;
    }
    unawaited(s.loadNextContinuousChapter());
  }

  void _maybeLoadPreviousContinuousChapter({bool force = false}) {
    final s = _store;
    if (!mounted ||
        !s.continuousFlowEnabled ||
        s.continuousSegments.isEmpty ||
        s.continuousLoadingPrevious ||
        s.continuousLoadingNext ||
        s.continuousSegments.first.chapterIndex <= 0) {
      return;
    }
    if (!force) {
      if (!_scrollCtrl.hasClients || _scrollCtrl.position.extentBefore > 1) {
        return;
      }
    }
    final priorFirstId = s.continuousSegments.first.chapter.id;
    unawaited(_prependPreviousContinuousChapter(priorFirstId));
  }

  Future<void> _prependPreviousContinuousChapter(String priorFirstId) async {
    final loaded = await _store.loadPreviousContinuousChapter();
    if (!loaded || !mounted || !_store.continuousFlowEnabled) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollCtrl.hasClients) return;
      final segments = _store.continuousSegments;
      if (segments.length < 2 || segments[1].chapter.id != priorFirstId) return;
      _syncContinuousKeys(segments);
      final added = segments.first;
      _continuousEndAnchorChapter = added.chapter.id;
      final key = _continuousKeys[added.chapter.id];
      final target = key?.itemKeys.isNotEmpty == true
          ? key!.itemKeys.last.currentContext
          : key?.headerKey.currentContext;
      if (target == null) return;
      Scrollable.ensureVisible(
        target,
        alignment: 1,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
      );
    });
  }

  void _syncContinuousViewportProgress() {
    final s = _store;
    final segments = s.continuousSegments;
    if (!s.continuousFlowEnabled || segments.isEmpty || !mounted) return;
    _syncContinuousKeys(segments);
    final anchor = MediaQuery.sizeOf(context).height * 0.28;
    var active = _continuousActiveSegment.clamp(0, segments.length - 1);

    for (var guard = 0; guard < segments.length; guard++) {
      if (active + 1 < segments.length) {
        final nextKey = _continuousKeys[segments[active + 1].chapter.id];
        final nextY = _globalTop(nextKey?.headerKey);
        if (nextY != null && nextY <= anchor) {
          active++;
          continue;
        }
      }
      if (active > 0) {
        final currentKey = _continuousKeys[segments[active].chapter.id];
        final currentY = _globalTop(currentKey?.headerKey);
        if (currentY != null && currentY > anchor) {
          active--;
          continue;
        }
      }
      break;
    }
    _continuousActiveSegment = active;
    final segment = segments[active];
    final keys = _continuousKeys[segment.chapter.id];
    if (keys == null || keys.itemKeys.isEmpty) return;

    var page = 0;
    var closestDistance = double.infinity;
    final screenHeight = MediaQuery.sizeOf(context).height;
    for (var i = 0; i < keys.itemKeys.length; i++) {
      final rect = _globalRect(keys.itemKeys[i]);
      if (rect == null || rect.bottom <= 0 || rect.top >= screenHeight) {
        continue;
      }
      if (rect.top <= anchor && rect.bottom >= anchor) {
        page = i;
        closestDistance = 0;
        break;
      }
      final distance = (rect.center.dy - anchor).abs();
      if (distance < closestDistance) {
        closestDistance = distance;
        page = i;
      }
    }
    final denominator = (keys.itemKeys.length - 1).clamp(1, 1 << 30);
    final progress = (page / denominator).clamp(0.0, 1.0);
    _continuousLatestPage = page;
    _continuousLatestProgress = progress;

    if (s.currentChapter?.id == segment.chapter.id &&
        _continuousActivationTarget == null) {
      s.setPage(page);
      s.updateChapterProgress(progress);
      return;
    }
    if (_continuousActivationTarget == segment.chapter.id) return;
    final targetId = segment.chapter.id;
    _continuousActivationTarget = targetId;
    unawaited(
      s
          .activateContinuousChapter(
            chapterId: targetId,
            page: page,
            progress: progress,
          )
          .whenComplete(() {
            if (!mounted || _continuousActivationTarget != targetId) return;
            _continuousActivationTarget = null;
            if (_store.currentChapter?.id == targetId) {
              _store.setPage(_continuousLatestPage);
              _store.updateChapterProgress(_continuousLatestProgress);
            }
          }),
    );
  }

  double? _globalTop(GlobalKey? key) => _globalRect(key)?.top;

  Rect? _globalRect(GlobalKey? key) {
    final renderObject = key?.currentContext?.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) return null;
    return renderObject.localToGlobal(Offset.zero) & renderObject.size;
  }

  Widget _buildContinuousReader(ReaderStore s) {
    final segments = s.continuousSegments;
    if (segments.isEmpty) {
      return s.novelMode
          ? _buildNovel(s, s.payload!)
          : _buildComic(s, s.payload!);
    }
    _syncContinuousKeys(segments);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _syncContinuousViewportProgress();
      if (_continuousEndAnchorChapter != null) {
        _jumpToContinuousChapterEnd();
      }
      _maybeLoadNextContinuousChapter();
    });

    final settings = s.settings;
    final isNovel = segments.first.payload.contentType == ContentType.novel;
    final palette = NovelThemePalette.of(
      settings.novelTheme,
      brightness: Theme.of(context).brightness,
    );
    final totalItems = segments.fold<int>(
      1,
      (sum, segment) => sum + 1 + _payloadUnitCount(segment.payload),
    );
    final referer =
        (s.sourceInfo?.adapterConfig['cdn_referer'] as String?) ??
        (CrawlerEngine.instance
                .sourceDef(s.work?.source ?? '')
                ?.config['cdn_referer']
            as String?) ??
        '';
    final list = NotificationListener<ScrollNotification>(
      onNotification: _onScrollNotification,
      child: ListView.builder(
        controller: _scrollCtrl,
        physics: const AlwaysScrollableScrollPhysics(),
        // ignore: deprecated_member_use
        cacheExtent: PerformanceConfig.profile.listCacheExtent,
        addAutomaticKeepAlives: PerformanceConfig.profile.keepAliveImages,
        itemCount: totalItems,
        itemBuilder: (_, index) {
          final item = _continuousItemAt(segments, index);
          if (item == null) {
            return _buildContinuousTail(
              s,
              palette.secondary,
              snapshot: segments,
            );
          }
          final segment = item.$1;
          final localIndex = item.$2;
          return _buildContinuousItemSafely(
            store: s,
            segment: segment,
            localIndex: localIndex,
            palette: palette,
            settings: settings,
            referer: referer,
          );
        },
      ),
    );
    if (!isNovel) return list;
    return ColoredBox(
      color: palette.background,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: s.toggleToolbar,
        child: list,
      ),
    );
  }

  (ContinuousChapterSegment, int)? _continuousItemAt(
    List<ContinuousChapterSegment> segments,
    int index,
  ) {
    var remaining = index;
    for (final segment in segments) {
      if (remaining == 0) return (segment, -1);
      remaining--;
      final count = _payloadUnitCount(segment.payload);
      if (remaining < count) return (segment, remaining);
      remaining -= count;
    }
    return null;
  }

  Widget _buildContinuousChapterHeader({
    required GlobalKey key,
    required ContinuousChapterSegment segment,
    required bool isNovel,
    required NovelThemePalette palette,
    required ReaderSettings settings,
  }) {
    final color = isNovel
        ? palette.title
        : Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.78);
    return Container(
      key: key,
      padding: EdgeInsets.fromLTRB(
        20 + settings.sidePadding,
        isNovel ? 32 : 18,
        20 + settings.sidePadding,
        isNovel ? 24 : 18,
      ),
      alignment: isNovel ? Alignment.centerLeft : Alignment.center,
      child: Text(
        sanitizeNovelText(segment.chapter.title),
        textAlign: isNovel ? TextAlign.left : TextAlign.center,
        style: TextStyle(
          color: color,
          fontSize: isNovel ? settings.novelFontSize + 4 : 14,
          height: 1.4,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  Widget _buildContinuousTail(
    ReaderStore s,
    Color novelSecondary, {
    List<ContinuousChapterSegment>? snapshot,
  }) {
    final segments = snapshot ?? s.continuousSegments;
    if (segments.isEmpty) return const SizedBox.shrink();
    final last = segments.last;
    final hasNext = last.chapterIndex < s.chapters.length - 1;
    final color = s.novelMode
        ? novelSecondary
        : Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.58);
    if (s.continuousLoadingNext) {
      return SizedBox(
        height: 96,
        child: Center(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2, color: color),
              ),
              const SizedBox(width: 10),
              Text('正在预载下一章…', style: TextStyle(color: color)),
            ],
          ),
        ),
      );
    }
    if (s.continuousLoadError != null && hasNext) {
      return SizedBox(
        height: 112,
        child: Center(
          child: TextButton.icon(
            onPressed: () => _maybeLoadNextContinuousChapter(force: true),
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('下一章预载失败，点击重试'),
          ),
        ),
      );
    }
    return SizedBox(
      height: 96,
      child: Center(
        child: Text(
          hasNext ? '继续向下阅读' : '已读完最后一章',
          style: TextStyle(color: color, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }

  // ─── 漫画渲染 ─────────────────────────────────────────
  Widget _buildComic(ReaderStore s, ChapterPayload payload) {
    if (payload.assets.isEmpty) {
      return const EmptyState(
        icon: Icons.image_not_supported_outlined,
        title: '本章无图片',
      );
    }
    // 优先用当前 SourceInfo；缺失时回退 CrawlerEngine 内置 config（防盗链 Referer）
    final referer =
        (s.sourceInfo?.adapterConfig['cdn_referer'] as String?) ??
        (CrawlerEngine.instance
                .sourceDef(s.work?.source ?? '')
                ?.config['cdn_referer']
            as String?) ??
        '';
    final settings = s.settings;
    final pad = settings.sidePadding;
    final crop = settings.edgeCrop / 100.0;

    switch (settings.mode) {
      case ReaderMode.singlePage:
        return _buildSinglePage(payload, referer, settings, pad, crop);
      case ReaderMode.strip:
        return _buildStrip(payload, referer, settings, pad, crop, 0);
      case ReaderMode.stripGap:
        return _buildStrip(
          payload,
          referer,
          settings,
          pad,
          crop,
          settings.stripGap,
        );
      case ReaderMode.defaultScroll:
        return _buildDefaultScroll(payload, referer, settings, pad, crop);
    }
  }

  Widget _buildDefaultScroll(
    ChapterPayload payload,
    String referer,
    ReaderSettings settings,
    double pad,
    double crop,
  ) {
    final cachePx = PerformanceConfig.profile.listCacheExtent;
    return NotificationListener<ScrollNotification>(
      onNotification: _onScrollNotification,
      child: ListView.builder(
        controller: _scrollCtrl,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.symmetric(horizontal: pad),
        // ignore: deprecated_member_use
        cacheExtent: cachePx,
        addAutomaticKeepAlives: PerformanceConfig.profile.keepAliveImages,
        itemCount: payload.assets.length + 1,
        itemBuilder: (_, i) {
          if (i == payload.assets.length) {
            return _buildChapterEndFooter();
          }
          final asset = payload.assets[i];
          return Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: _ComicImage(
              ticketOrUrl: asset.url,
              fallbacks: asset.fallbacks,
              index: i + 1,
              total: payload.assets.length,
              enableZoom: false,
              onToggleToolbar: _store.toggleToolbar,
              referer: referer,
              cropFraction: crop,
            ),
          );
        },
      ),
    );
  }

  Widget _buildStrip(
    ChapterPayload payload,
    String referer,
    ReaderSettings settings,
    double pad,
    double crop,
    double gap,
  ) {
    final cachePx = PerformanceConfig.profile.listCacheExtent;
    return NotificationListener<ScrollNotification>(
      onNotification: _onScrollNotification,
      child: ListView.builder(
        controller: _scrollCtrl,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.zero,
        // ignore: deprecated_member_use
        cacheExtent: cachePx,
        addAutomaticKeepAlives: PerformanceConfig.profile.keepAliveImages,
        itemCount: payload.assets.length + 1,
        itemBuilder: (_, i) {
          if (i == payload.assets.length) {
            return Padding(
              padding: EdgeInsets.symmetric(horizontal: pad),
              child: _buildChapterEndFooter(),
            );
          }
          final asset = payload.assets[i];
          return Padding(
            padding: EdgeInsets.only(left: pad, right: pad, bottom: gap),
            child: _ComicImage(
              ticketOrUrl: asset.url,
              fallbacks: asset.fallbacks,
              index: i + 1,
              total: payload.assets.length,
              enableZoom: false,
              onToggleToolbar: _store.toggleToolbar,
              referer: referer,
              cropFraction: crop,
            ),
          );
        },
      ),
    );
  }

  Widget _buildSinglePage(
    ChapterPayload payload,
    String referer,
    ReaderSettings settings,
    double pad,
    double crop,
  ) {
    final reverse = settings.reverseTapArea;
    final split = settings.doublePageSplit;
    // 双页拆分：每张图拆成左半/右半两页
    final pageCount = split ? payload.assets.length * 2 : payload.assets.length;
    _applyPageReverse(reverse);
    return LayoutBuilder(
      builder: (ctx, constraints) {
        final width = constraints.maxWidth;
        return GestureDetector(
          behavior: HitTestBehavior.translucent,
          // 点击区域：左 1/3 上一页 · 右 1/3 下一页 · 中间 1/3 切换工具栏
          onTapUp: (details) {
            final x = details.localPosition.dx;
            final third = width / 3;
            if (x < third) {
              _gotoPage(payload, reverse ? 1 : -1, pageCount: pageCount);
            } else if (x > width - third) {
              _gotoPage(payload, reverse ? -1 : 1, pageCount: pageCount);
            } else {
              _store.toggleToolbar();
            }
          },
          onHorizontalDragEnd: (details) {
            if (details.primaryVelocity == null) return;
            final v = details.primaryVelocity!;
            // LTR: 左滑翻下一页；RTL: 右滑翻下一页
            final next = reverse ? v > 200 : v < -200;
            final prev = reverse ? v < -200 : v > 200;
            if (next && _currentPage < pageCount) {
              _pageCtrl.nextPage(
                duration: const Duration(milliseconds: 250),
                curve: Curves.easeInOut,
              );
            } else if (prev && _currentPage > 0) {
              _pageCtrl.previousPage(
                duration: const Duration(milliseconds: 250),
                curve: Curves.easeInOut,
              );
            }
          },
          child: PageView.builder(
            // reverse / 双页拆分变化时强制重建
            key: ValueKey('comic_pv_${reverse}_$split'),
            controller: _pageCtrl,
            reverse: reverse,
            scrollDirection: Axis.horizontal,
            // 单页模式预构建左右邻页，翻页不再白一下
            allowImplicitScrolling: true,
            itemCount: pageCount + 1,
            onPageChanged: (i) {
              _currentPage = i;
              if (i == pageCount) {
                _store.setPage(payload.assets.length - 1);
                _store.updateChapterProgress(1);
                _scheduleAutoNext(const Duration(milliseconds: 450));
                return;
              }
              _store.setPage(split ? i ~/ 2 : i);
              _store.updateChapterProgress(
                pageCount <= 0 ? 0 : (i + 1) / pageCount,
              );
              // 翻页时继续向前预取
              _precacheChapterImages(_store);
            },
            itemBuilder: (_, i) {
              if (i == pageCount) {
                return _buildPagedChapterEnd();
              }
              final assetIdx = split ? i ~/ 2 : i;
              final half = !split
                  ? null
                  : (i.isEven ? _ImageHalf.left : _ImageHalf.right);
              final asset = payload.assets[assetIdx];
              return Padding(
                padding: EdgeInsets.symmetric(horizontal: pad),
                child: _ComicImage(
                  ticketOrUrl: asset.url,
                  fallbacks: asset.fallbacks,
                  index: i + 1,
                  total: pageCount,
                  enableZoom: true,
                  onToggleToolbar: _store.toggleToolbar,
                  referer: referer,
                  cropFraction: crop,
                  forceCover: true,
                  imageHalf: half,
                ),
              );
            },
          ),
        );
      },
    );
  }

  /// 单页模式翻页辅助：delta = 1 下一页, -1 上一页
  void _gotoPage(ChapterPayload payload, int delta, {int? pageCount}) {
    final total =
        pageCount ??
        (_store.settings.doublePageSplit
            ? payload.assets.length * 2
            : payload.assets.length);
    final target = _currentPage + delta;
    if (target < 0 || target >= total) {
      // 下一章受「自动下一章」开关约束；上一章仍保留手动边界切换。
      if (delta > 0) {
        _requestBoundaryNext();
      } else if (delta < 0 && _store.currentIndex > 0) {
        unawaited(_navigatePrevious());
      }
      return;
    }
    _pageCtrl.animateToPage(
      target,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeInOut,
    );
  }

  // ─── 小说渲染 ─────────────────────────────────────────
  Widget _buildNovel(ReaderStore s, ChapterPayload payload) {
    final paragraphs = payload.paragraphs;
    if (paragraphs.isEmpty) {
      return const EmptyState(icon: Icons.article_outlined, title: '本章无内容');
    }
    // 小说支持：滚动 / 单页左右翻页
    if (s.settings.mode == ReaderMode.singlePage) {
      return _buildNovelSinglePage(s, payload);
    }
    return _buildNovelScroll(s, payload);
  }

  Widget _buildNovelScroll(ReaderStore s, ChapterPayload payload) {
    final paragraphs = payload.paragraphs;
    final settings = s.settings;
    final palette = NovelThemePalette.of(
      settings.novelTheme,
      brightness: Theme.of(context).brightness,
    );
    final pad = settings.sidePadding;
    final title = sanitizeNovelText(s.currentChapter?.title ?? '');
    final contentCount = paragraphs.length + (title.isEmpty ? 0 : 1);
    return ColoredBox(
      color: palette.background,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: s.toggleToolbar,
        child: NotificationListener<ScrollNotification>(
          onNotification: _onScrollNotification,
          child: ListView.builder(
            key: _novelViewportKey,
            controller: _scrollCtrl,
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(20 + pad, 24, 20 + pad, 24),
            itemCount: contentCount + 1,
            itemBuilder: (_, i) {
              if (i == contentCount) {
                return _buildChapterEndFooter(foreground: palette.secondary);
              }
              if (title.isNotEmpty && i == 0) {
                return Padding(
                  padding: const EdgeInsets.only(bottom: 22),
                  child: Text(
                    title,
                    style: TextStyle(
                      fontSize: settings.novelFontSize + 4,
                      fontWeight: FontWeight.w700,
                      height: 1.4,
                      color: palette.title,
                    ),
                  ),
                );
              }
              final idx = title.isEmpty ? i : i - 1;
              final raw = paragraphs[idx];
              final isDialog =
                  raw.startsWith('"') ||
                  raw.startsWith('「') ||
                  raw.startsWith('“') ||
                  raw.startsWith('『');
              final para = settings.novelIndent && !isDialog
                  ? '\u3000\u3000$raw'
                  : raw;
              return Padding(
                key: _novelItemKeys.putIfAbsent(idx, GlobalKey.new),
                padding: const EdgeInsets.only(bottom: 14),
                child: Text(
                  para,
                  style: TextStyle(
                    fontSize: settings.novelFontSize,
                    height: settings.novelLineHeight,
                    letterSpacing: 0.2,
                    color: palette.text,
                  ),
                  textAlign: TextAlign.justify,
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  /// 小说单页：整章分页后左右翻页（可反转点按区域）
  Widget _buildNovelSinglePage(ReaderStore s, ChapterPayload payload) {
    final settings = s.settings;
    final palette = NovelThemePalette.of(
      settings.novelTheme,
      brightness: Theme.of(context).brightness,
    );
    final pad = settings.sidePadding;
    final title = sanitizeNovelText(s.currentChapter?.title ?? '');
    final body = NovelPaginator.buildBody(
      title: title,
      paragraphs: payload.paragraphs,
      indent: settings.novelIndent,
    );
    final reverse = settings.reverseTapArea;
    _applyPageReverse(reverse);
    final bodyStyle = TextStyle(
      fontSize: settings.novelFontSize,
      height: settings.novelLineHeight,
      letterSpacing: 0.2,
      color: palette.text,
    );

    return ColoredBox(
      color: palette.background,
      child: LayoutBuilder(
        builder: (ctx, constraints) {
          try {
            final maxW = (constraints.maxWidth - 40 - pad * 2).clamp(
              120.0,
              2000.0,
            );
            final maxH = (constraints.maxHeight - 48).clamp(120.0, 4000.0);
            final pages = NovelPaginator.paginate(
              body: body,
              style: bodyStyle,
              maxWidth: maxW,
              maxHeight: maxH,
            );
            final total = pages.length;
            if (total != _novelPageCount) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted && _novelPageCount != total) {
                  setState(() => _novelPageCount = total);
                }
              });
            }
            return GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTapUp: (details) {
                final x = details.localPosition.dx;
                final third = constraints.maxWidth / 3;
                if (x < third) {
                  _gotoNovelPage(total, reverse ? 1 : -1);
                } else if (x > constraints.maxWidth - third) {
                  _gotoNovelPage(total, reverse ? -1 : 1);
                } else {
                  s.toggleToolbar();
                }
              },
              onHorizontalDragEnd: (details) {
                if (details.primaryVelocity == null) return;
                final v = details.primaryVelocity!;
                final next = reverse ? v > 200 : v < -200;
                final prev = reverse ? v < -200 : v > 200;
                if (next && _currentPage < total) {
                  _pageCtrl.nextPage(
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeInOut,
                  );
                } else if (prev && _currentPage > 0) {
                  _pageCtrl.previousPage(
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeInOut,
                  );
                } else if (next && _currentPage >= total) {
                  _requestBoundaryNext();
                } else if (prev && _currentPage <= 0) {
                  unawaited(_navigatePrevious());
                }
              },
              child: PageView.builder(
                key: ValueKey('novel_pv_${reverse}_$total'),
                controller: _pageCtrl,
                reverse: reverse,
                allowImplicitScrolling: true,
                itemCount: total + 1,
                onPageChanged: (i) {
                  _currentPage = i;
                  if (i == total) {
                    _store.setPage(total - 1);
                    _store.updateChapterProgress(1);
                    _scheduleAutoNext(const Duration(milliseconds: 450));
                    return;
                  }
                  _store.setPage(i);
                  _store.updateChapterProgress((i + 1) / total);
                },
                itemBuilder: (_, i) {
                  if (i == total) {
                    return _buildPagedChapterEnd(foreground: palette.secondary);
                  }
                  return Padding(
                    padding: EdgeInsets.fromLTRB(20 + pad, 24, 20 + pad, 24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: SingleChildScrollView(
                            physics: const NeverScrollableScrollPhysics(),
                            child: Text(
                              pages[i],
                              style: bodyStyle,
                              textAlign: TextAlign.justify,
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          '${i + 1} / $total',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 11,
                            color: palette.secondary,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            );
          } catch (error, stackTrace) {
            FlutterError.reportError(
              FlutterErrorDetails(
                exception: error,
                stack: stackTrace,
                library: 'ArcShelf novel paginator',
              ),
            );
            return ErrorRetry(
              message: '本章分页失败，请重新加载',
              onRetry: () => _reloadCurrentChapter(s),
            );
          }
        },
      ),
    );
  }

  void _gotoNovelPage(int total, int delta) {
    final target = _currentPage + delta;
    if (target < 0 || target >= total) {
      if (delta > 0) {
        _requestBoundaryNext();
      } else if (delta < 0 && _store.currentIndex > 0) {
        unawaited(_navigatePrevious());
      }
      return;
    }
    _pageCtrl.animateToPage(
      target,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeInOut,
    );
  }

  Widget _buildChapterEndFooter({Color? foreground}) {
    final s = _store;
    final hasNext = s.currentIndex < s.chapters.length - 1;
    final color =
        foreground ??
        Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.62);
    final label = !hasNext
        ? '已是最后一章'
        : s.settings.autoNextChapter
        ? '本章结束 · 正在进入下一章'
        : '本章结束 · 点击进入下一章';
    return SizedBox(
      height: 112,
      child: Center(
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: hasNext && !s.loading && !s.chapterTransitioning
              ? () => unawaited(_navigateNext())
              : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (hasNext &&
                    s.settings.autoNextChapter &&
                    (s.chapterTransitioning ||
                        _autoNextTriggeredChapter == s.payload?.chapterId)) ...[
                  SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: color,
                    ),
                  ),
                  const SizedBox(width: 10),
                ] else ...[
                  Icon(
                    hasNext
                        ? Icons.keyboard_double_arrow_down_rounded
                        : Icons.done_all_rounded,
                    size: 20,
                    color: color,
                  ),
                  const SizedBox(width: 8),
                ],
                Text(
                  label,
                  style: TextStyle(
                    color: color,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPagedChapterEnd({Color? foreground}) {
    return Center(child: _buildChapterEndFooter(foreground: foreground));
  }

  // ─── 顶栏 ─────────────────────────────────────────────
  Color _readerChromeSurface(ReaderStore s) => s.novelMode
      ? NovelThemePalette.of(
          s.settings.novelTheme,
          brightness: Theme.of(context).brightness,
        ).background
      : Theme.of(context).colorScheme.surface;

  Color _readerChromeForeground(ReaderStore s) => s.novelMode
      ? NovelThemePalette.of(
          s.settings.novelTheme,
          brightness: Theme.of(context).brightness,
        ).title
      : Theme.of(context).colorScheme.onSurface;

  Widget _buildTopBar(ReaderStore s) {
    final foreground = _readerChromeForeground(s);
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: Container(
        // Reading chrome is deliberately opaque: body text must never show
        // through a second title or progress control on light novel paper.
        decoration: BoxDecoration(
          color: _readerChromeSurface(s),
          borderRadius: BorderRadius.vertical(
            bottom: Radius.circular(AppDesign.of(context).original ? 24 : 0),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: .08),
              blurRadius: 22,
              offset: const Offset(0, 6),
            ),
          ],
          border: Border(
            bottom: BorderSide(color: foreground.withValues(alpha: .08)),
          ),
        ),
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 9, 12, 13),
            child: Row(
              children: [
                IconButton(
                  tooltip: '返回作品',
                  icon: Icon(
                    Icons.arrow_back_rounded,
                    color: foreground,
                    size: 22,
                  ),
                  onPressed: () async {
                    await s.flushProgress();
                    if (mounted) context.pop();
                  },
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        sanitizeNovelText(s.work?.title ?? '沉浸阅读'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: foreground,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        s.chapters.isEmpty
                            ? '正在准备你的故事'
                            : '${s.novelMode ? '小说' : '漫画'}  ·  第 ${s.currentIndex + 1} / ${s.chapters.length} 章',
                        style: TextStyle(
                          fontSize: 10,
                          letterSpacing: .3,
                          color: foreground.withValues(alpha: .5),
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: '功能扩展',
                  icon: Icon(
                    Icons.extension_outlined,
                    size: 21,
                    color: foreground,
                  ),
                  onPressed: () async {
                    await s.flushProgress();
                    if (!mounted) return;
                    await context.push(
                      '/features',
                      extra: FeatureInvocation(
                        context: {
                          'source': s.work?.source ?? '',
                          'work_id': s.work?.workId ?? '',
                          'title': s.work?.title ?? '',
                          'chapter_id': s.payload?.chapterId ?? '',
                          'chapter_title': s.currentChapter?.title ?? '',
                        },
                        text: s.payload?.paragraphs.join('\n\n') ?? '',
                      ),
                    );
                  },
                ),
                IconButton(
                  icon: Icon(Icons.tune_rounded, size: 21, color: foreground),
                  tooltip: '阅读设置',
                  onPressed: () => _showSettingsSheet(s),
                ),
                IconButton(
                  icon: Icon(Icons.toc_rounded, size: 23, color: foreground),
                  tooltip: '章节目录',
                  onPressed: _showChapterDrawer,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ─── 底栏（含章节进度条） ─────────────────────────────
  Widget _buildBottomBar(ReaderStore s) {
    final isNovelPaged =
        s.novelMode && s.settings.mode == ReaderMode.singlePage;
    final maxPage = isNovelPaged
        ? (_novelPageCount - 1).clamp(0, 9999)
        : s.novelMode
        ? 0
        : (s.payload?.assets.length ?? 1) - 1;
    final usePercent = s.novelMode && !isNovelPaged;
    final pageValue = s.page.clamp(0, maxPage <= 0 ? 0 : maxPage).toDouble();
    final foreground = _readerChromeForeground(s);
    final primary = Theme.of(context).colorScheme.primary;
    final progressLabel = usePercent
        ? '${(s.chapterProgress * 100).round()}%'
        : '${s.page + 1} / ${maxPage + 1}';
    return Positioned(
      bottom: 0,
      left: 0,
      right: 0,
      child: Container(
        decoration: BoxDecoration(
          color: _readerChromeSurface(s),
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(
              AppDesign.of(context).original
                  ? 26
                  : AppDesign.of(context).apple
                  ? 0
                  : 28,
            ),
          ),
          border: Border(
            top: BorderSide(color: foreground.withValues(alpha: .08)),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: .09),
              blurRadius: 26,
              offset: const Offset(0, -6),
            ),
          ],
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 17, 22, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Text(
                      '章节进度',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: foreground.withValues(alpha: .55),
                      ),
                    ),
                    const Spacer(),
                    Text(
                      progressLabel,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: foreground.withValues(alpha: .72),
                      ),
                    ),
                  ],
                ),
                SizedBox(
                  height: 34,
                  child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 3,
                      activeTrackColor: primary,
                      inactiveTrackColor: foreground.withValues(alpha: .10),
                      thumbColor: primary,
                      thumbShape: const RoundSliderThumbShape(
                        enabledThumbRadius: 5,
                      ),
                      overlayShape: const RoundSliderOverlayShape(
                        overlayRadius: 12,
                      ),
                      trackShape: const RoundedRectSliderTrackShape(),
                    ),
                    child: AppDesign.of(context).apple
                        ? CupertinoSlider(
                            value: usePercent
                                ? s.chapterProgress.clamp(0.0, 1.0)
                                : (maxPage <= 0
                                      ? 0
                                      : (pageValue / maxPage).clamp(0.0, 1.0)),
                            onChanged: s.payload == null
                                ? null
                                : (v) => _onProgressDrag(s, v),
                          )
                        : Slider(
                            value: usePercent
                                ? s.chapterProgress.clamp(0.0, 1.0)
                                : (maxPage <= 0
                                      ? 0.0
                                      : (pageValue / maxPage).clamp(0.0, 1.0)),
                            min: 0,
                            max: 1,
                            divisions: usePercent
                                ? 100
                                : (maxPage <= 0 ? 1 : maxPage),
                            label: progressLabel,
                            onChanged: s.payload == null
                                ? null
                                : (v) => _onProgressDrag(s, v),
                          ),
                  ),
                ),
                Row(
                  children: [
                    Expanded(
                      child: TextButton.icon(
                        onPressed:
                            s.currentIndex > 0 &&
                                !s.loading &&
                                !s.chapterTransitioning
                            ? () => unawaited(_navigatePrevious())
                            : null,
                        style: TextButton.styleFrom(
                          foregroundColor: foreground,
                          disabledForegroundColor: foreground.withValues(
                            alpha: .23,
                          ),
                          backgroundColor: foreground.withValues(alpha: .045),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 12,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        icon: const Icon(Icons.chevron_left_rounded, size: 18),
                        label: const Text(
                          '上一章',
                          style: TextStyle(fontSize: 12),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      child: IconButton(
                        tooltip: '章节目录',
                        onPressed: _showChapterDrawer,
                        icon: Icon(
                          Icons.format_list_bulleted_rounded,
                          size: 21,
                          color: foreground.withValues(alpha: .65),
                        ),
                      ),
                    ),
                    Expanded(
                      child: TextButton.icon(
                        onPressed:
                            s.currentIndex < s.chapters.length - 1 &&
                                !s.loading &&
                                !s.chapterTransitioning
                            ? () => unawaited(_navigateNext())
                            : null,
                        style: TextButton.styleFrom(
                          foregroundColor: foreground,
                          disabledForegroundColor: foreground.withValues(
                            alpha: .23,
                          ),
                          backgroundColor: foreground.withValues(alpha: .045),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 12,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        icon: const Icon(Icons.chevron_right_rounded, size: 18),
                        iconAlignment: IconAlignment.end,
                        label: const Text(
                          '下一章',
                          style: TextStyle(fontSize: 12),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 拖动进度条跳转
  void _onProgressDrag(ReaderStore s, double v) {
    if (s.payload == null) return;
    if (s.continuousFlowEnabled) {
      final segmentIndex = s.continuousSegments.indexWhere(
        (segment) => segment.chapter.id == s.currentChapter?.id,
      );
      if (segmentIndex < 0) return;
      final segment = s.continuousSegments[segmentIndex];
      final keys = _continuousKeys[segment.chapter.id];
      if (keys == null || keys.itemKeys.isEmpty) return;
      final page = (v * (keys.itemKeys.length - 1)).round().clamp(
        0,
        keys.itemKeys.length - 1,
      );
      s.setPage(page);
      s.updateChapterProgress(v);
      final targetContext = keys.itemKeys[page].currentContext;
      if (targetContext != null) {
        Scrollable.ensureVisible(
          targetContext,
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOut,
          alignment: 0.25,
        );
      }
      return;
    }
    if (s.novelMode && s.settings.mode == ReaderMode.singlePage) {
      final total = _novelPageCount.clamp(1, 9999);
      final page = (v * (total - 1)).round().clamp(0, total - 1);
      s.setPage(page);
      s.updateChapterProgress((page + 1) / total);
      if (_pageCtrl.hasClients) {
        _pageCtrl.jumpToPage(page);
        _currentPage = page;
      }
      return;
    }
    if (s.novelMode) {
      final total = _payloadUnitCount(s.payload!);
      if (total > 0) {
        _seekNovelParagraph((v * (total - 1)).round().clamp(0, total - 1));
      }
    } else {
      final total = s.payload!.assets.length;
      final page = (v * (total - 1)).round().clamp(0, total - 1);
      s.setPage(page);
      if (s.settings.mode == ReaderMode.singlePage && _pageCtrl.hasClients) {
        _pageCtrl.jumpToPage(page);
        _currentPage = page;
      } else if (_scrollCtrl.hasClients) {
        final max = _scrollCtrl.position.maxScrollExtent;
        _scrollCtrl.jumpTo(max * (page / total));
      }
    }
  }

  // ─── 章节目录抽屉（含排序切换 + 搜索） ────────────────
  void _showChapterDrawer() {
    String query = '';
    bool hasAutoScrolled = false;
    final searchCtrl = TextEditingController();
    showModalBottomSheet(
      context: context,
      useRootNavigator: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      clipBehavior: Clip.antiAlias,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetCtx) {
        return StatefulBuilder(
          builder: (ctx, setSt) {
            final s = context.read<ReaderStore>();
            final allChapters = s.chapters;
            final filtered = query.isEmpty
                ? allChapters
                : allChapters
                      .where(
                        (c) =>
                            c.title.toLowerCase().contains(query.toLowerCase()),
                      )
                      .toList(growable: false);
            return DraggableScrollableSheet(
              initialChildSize: 0.8,
              minChildSize: 0.4,
              maxChildSize: 0.95,
              expand: false,
              builder: (_, ctrl) => Container(
                padding: EdgeInsets.fromLTRB(
                  20,
                  12,
                  20,
                  16 + MediaQuery.viewInsetsOf(sheetCtx).bottom,
                ),
                child: Column(
                  children: [
                    Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.onSurface
                            .withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    const SizedBox(height: 12),
                    StudioSectionTitle(
                      title: '章节目录',
                      subtitle:
                          '共 ${allChapters.length} 章 · 当前第 ${s.currentIndex + 1} 章',
                      trailing: TextButton.icon(
                        onPressed: () {
                          s.toggleChapterSort();
                          setSt(() {});
                        },
                        icon: Icon(
                          s.chapterSort == ChapterSort.asc
                              ? Icons.arrow_downward_rounded
                              : Icons.arrow_upward_rounded,
                          size: 18,
                        ),
                        label: Text(
                          s.chapterSort == ChapterSort.asc ? '正序' : '倒序',
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                    ),
                    const SizedBox(height: 18),
                    // 搜索框
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: TextField(
                        controller: searchCtrl,
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: '输入章节名，快速找到故事',
                          filled: true,
                          fillColor: Theme.of(context)
                              .colorScheme
                              .surfaceContainerLow,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(16),
                            borderSide: BorderSide.none,
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(16),
                            borderSide: BorderSide.none,
                          ),
                          prefixIcon: const Icon(Icons.search, size: 20),
                          suffixIcon: query.isNotEmpty
                              ? IconButton(
                                  icon: const Icon(Icons.close, size: 18),
                                  onPressed: () {
                                    searchCtrl.clear();
                                    setSt(() => query = '');
                                  },
                                )
                              : null,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                        ),
                        onChanged: (v) => setSt(() => query = v.trim()),
                      ),
                    ),
                    const SizedBox(height: 4),
                    if (query.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 4,
                        ),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            '匹配 ${filtered.length} 章',
                            style: TextStyle(
                              fontSize: 11,
                              color: Theme.of(context).colorScheme.onSurface
                                  .withValues(alpha: 0.5),
                            ),
                          ),
                        ),
                      ),
                    Expanded(
                      child: filtered.isEmpty
                          ? Center(
                              child: Text(
                                '无匹配章节',
                                style: TextStyle(
                                  fontSize: 13,
                                  color: Theme.of(context).colorScheme.onSurface
                                      .withValues(alpha: 0.5),
                                ),
                              ),
                            )
                          : ListView.builder(
                              controller: ctrl,
                              itemCount: filtered.length,
                              // 固定行高以便自动滚动定位
                              itemExtent: 60,
                              itemBuilder: (_, i) {
                                final c = filtered[i];
                                final realIdx = allChapters.indexOf(c);
                                final active = realIdx == s.currentIndex;
                                // 打开抽屉时自动滚动到当前章节（仅执行一次）
                                if (i == 0 &&
                                    !hasAutoScrolled &&
                                    query.isEmpty) {
                                  hasAutoScrolled = true;
                                  WidgetsBinding.instance.addPostFrameCallback((
                                    _,
                                  ) {
                                    if (ctrl.hasClients) {
                                      final offset = (s.currentIndex * 60.0)
                                          .clamp(
                                            0.0,
                                            ctrl.position.maxScrollExtent,
                                          );
                                      ctrl.jumpTo(offset);
                                    }
                                  });
                                }
                                final cs = Theme.of(context).colorScheme;
                                return Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 3,
                                  ),
                                  child: Material(
                                    color: active
                                        ? cs.primary.withValues(alpha: .11)
                                        : cs.surfaceContainerLow,
                                    borderRadius: BorderRadius.circular(16),
                                    child: InkWell(
                                      borderRadius: BorderRadius.circular(16),
                                      onTap: () {
                                        Navigator.pop(sheetCtx);
                                        unawaited(_navigateToChapter(realIdx));
                                      },
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 14,
                                        ),
                                        child: Row(
                                          children: [
                                            SizedBox(
                                              width: 38,
                                              child: Text(
                                                '${realIdx + 1}'.padLeft(
                                                  2,
                                                  '0',
                                                ),
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w700,
                                                  color: active
                                                      ? cs.primary
                                                      : cs.onSurfaceVariant
                                                            .withValues(
                                                              alpha: .6,
                                                            ),
                                                ),
                                              ),
                                            ),
                                            Expanded(
                                              child: Text(
                                                c.title,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 13,
                                                  fontWeight: active
                                                      ? FontWeight.w700
                                                      : FontWeight.w500,
                                                  color: active
                                                      ? cs.primary
                                                      : cs.onSurface,
                                                ),
                                              ),
                                            ),
                                            if (active)
                                              Icon(
                                                Icons.graphic_eq_rounded,
                                                size: 19,
                                                color: cs.primary,
                                              ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  // ─── 阅读设置面板 ─────────────────────────────────────
  void _showSettingsSheet(ReaderStore s) {
    showModalBottomSheet(
      context: context,
      useRootNavigator: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      clipBehavior: Clip.antiAlias,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetCtx) {
        return DraggableScrollableSheet(
          initialChildSize: 0.7,
          minChildSize: 0.4,
          maxChildSize: 0.95,
          expand: false,
          builder: (_, ctrl) => StatefulBuilder(
            builder: (ctx, setSt) {
              final store = context.read<ReaderStore>();
              final settings = store.settings;
              return SingleChildScrollView(
                controller: ctrl,
                padding: const EdgeInsets.fromLTRB(22, 12, 22, 32),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.onSurface
                              .withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    StudioSectionTitle(
                      title: '你的阅读方式',
                      subtitle: store.novelMode
                          ? '调整纸面、字号与翻页习惯'
                          : '把每一格画面，放在最舒适的位置',
                      trailing: IconButton.filledTonal(
                        onPressed: () => Navigator.pop(sheetCtx),
                        icon: const Icon(Icons.close_rounded, size: 18),
                      ),
                    ),
                    const SizedBox(height: 22),
                    DesignSwitchTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('仅为这本书保存设置'),
                      subtitle: Text(
                        store.workSettingsEnabled
                            ? '关闭后恢复全局阅读默认值'
                            : '当前调整会用于全局默认值',
                      ),
                      value: store.workSettingsEnabled,
                      onChanged: (value) async {
                        await store.setWorkSettingsEnabled(value);
                        if (sheetCtx.mounted) setSt(() {});
                      },
                    ),
                    if (store.novelMode) ...[
                      _ReaderTypographyPreview(settings: settings),
                      const SizedBox(height: 24),
                    ],
                    if (store.novelMode) ...[
                      const _SectionLabel('阅读模式'),
                      _buildNovelModeSelector(settings, store, setSt),
                      const SizedBox(height: 16),
                      const _SectionLabel('字号'),
                      _SliderTile(
                        title: '字体大小',
                        value: settings.novelFontSize,
                        min: 14,
                        max: 22,
                        divisions: 16,
                        unit: 'px',
                        onChanged: (v) {
                          store.updateSettings(
                            settings.copyWith(novelFontSize: v),
                          );
                          setSt(() {});
                        },
                      ),
                      const SizedBox(height: 12),
                      _SliderTile(
                        title: '行距',
                        value: settings.novelLineHeight,
                        min: 1.5,
                        max: 2.2,
                        divisions: 14,
                        unit: '',
                        onChanged: (v) {
                          store.updateSettings(
                            settings.copyWith(novelLineHeight: v),
                          );
                          setSt(() {});
                        },
                      ),
                      const SizedBox(height: 16),
                      const _SectionLabel('背景主题'),
                      _buildNovelThemeSelector(settings, store, setSt),
                      const SizedBox(height: 12),
                      _SwitchTile(
                        title: '段落首行缩进',
                        subtitle: '每段首行空两字',
                        value: settings.novelIndent,
                        onChanged: (v) {
                          store.updateSettings(
                            settings.copyWith(novelIndent: v),
                          );
                          setSt(() {});
                        },
                      ),
                      const SizedBox(height: 16),
                    ],
                    if (!store.novelMode) ...[
                      const _SectionLabel('阅读模式'),
                      _buildModeSelector(settings, store, setSt),
                      const SizedBox(height: 16),
                    ],
                    const _SectionLabel('屏幕方向'),
                    _buildOrientationSelector(settings, store, setSt),
                    const SizedBox(height: 16),
                    const _SectionLabel('章末行为'),
                    _buildChapterAdvanceSelector(settings, store, setSt),
                    const SizedBox(height: 6),
                    Text(
                      settings.chapterAdvanceMode ==
                              ChapterAdvanceMode.continuous
                          ? (settings.mode == ReaderMode.singlePage
                                ? '翻到章末自动进入下一章，滚动时可连续阅读'
                                : '向下滑动，自然接上下一章的故事')
                          : settings.chapterAdvanceMode ==
                                ChapterAdvanceMode.automatic
                          ? '读到章末后，自动翻开下一章'
                          : '停留在章末，通过底栏或章末按钮手动切换',
                      style: TextStyle(
                        fontSize: 12,
                        color: Theme.of(context).colorScheme.onSurface
                            .withValues(alpha: 0.58),
                      ),
                    ),
                    const SizedBox(height: 8),
                    _SwitchTile(
                      title: '音量键翻页',
                      subtitle: settings.volumeKeyTurnPage
                          ? (settings.reverseTapArea
                                ? '音量 + 下一页，音量 − 上一页'
                                : '音量 + 上一页，音量 − 下一页')
                          : '关闭后音量键恢复调节系统音量',
                      value: settings.volumeKeyTurnPage,
                      onChanged: (v) {
                        store.updateSettings(
                          settings.copyWith(volumeKeyTurnPage: v),
                        );
                        setSt(() {});
                      },
                    ),
                    const SizedBox(height: 8),
                    if (settings.mode == ReaderMode.singlePage) ...[
                      _SwitchTile(
                        title: '反转点按区域',
                        subtitle: '交换左右翻页方向，同时调整音量键方向',
                        value: settings.reverseTapArea,
                        onChanged: (v) {
                          final ns = settings.copyWith(reverseTapArea: v);
                          store.updateSettings(ns);
                          setSt(() {});
                        },
                      ),
                      const SizedBox(height: 16),
                    ] else ...[
                      const SizedBox(height: 8),
                    ],
                    _SliderTile(
                      title: '侧边留白',
                      value: settings.sidePadding,
                      min: 0,
                      max: 40,
                      divisions: 20,
                      unit: 'px',
                      onChanged: (v) {
                        final ns = settings.copyWith(sidePadding: v);
                        store.updateSettings(ns);
                        setSt(() {});
                      },
                    ),
                    const SizedBox(height: 12),
                    if (!store.novelMode) ...[
                      _SliderTile(
                        title: '边缘裁剪',
                        value: settings.edgeCrop,
                        min: 0,
                        max: 10,
                        divisions: 10,
                        unit: '%',
                        onChanged: (v) {
                          final ns = settings.copyWith(edgeCrop: v);
                          store.updateSettings(ns);
                          setSt(() {});
                        },
                      ),
                      const SizedBox(height: 12),
                      _SwitchTile(
                        title: '双页拆分',
                        subtitle: '将横向跨页分成左右两页，适合扫描漫画',
                        value: settings.doublePageSplit,
                        onChanged: (v) {
                          final ns = settings.copyWith(doublePageSplit: v);
                          store.updateSettings(ns);
                          _currentPage = 0;
                          setSt(() {});
                        },
                      ),
                      if (settings.mode == ReaderMode.stripGap) ...[
                        const SizedBox(height: 12),
                        _SliderTile(
                          title: '条漫页间缝隙',
                          value: settings.stripGap,
                          min: 0,
                          max: 24,
                          divisions: 24,
                          unit: 'px',
                          onChanged: (v) {
                            final ns = settings.copyWith(stripGap: v);
                            store.updateSettings(ns);
                            setSt(() {});
                          },
                        ),
                      ],
                    ],
                  ],
                ),
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildModeSelector(
    ReaderSettings settings,
    ReaderStore store,
    StateSetter setSt,
  ) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final mode in ReaderMode.values)
          ChoiceChip(
            label: Text(_modeLabel(mode)),
            selected: settings.mode == mode,
            onSelected: (_) {
              store.updateSettings(settings.copyWith(mode: mode));
              setSt(() {});
            },
          ),
      ],
    );
  }

  Widget _buildChapterAdvanceSelector(
    ReaderSettings settings,
    ReaderStore store,
    StateSetter setSt,
  ) {
    const labels = {
      ChapterAdvanceMode.manual: '手动切章',
      ChapterAdvanceMode.automatic: '自动切章',
      ChapterAdvanceMode.continuous: '连续阅读',
    };
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final mode in ChapterAdvanceMode.values)
          ChoiceChip(
            label: Text(labels[mode]!),
            selected: settings.chapterAdvanceMode == mode,
            onSelected: (_) {
              _autoNextTimer?.cancel();
              _autoNextTriggeredChapter = null;
              store.updateSettings(settings.copyWith(chapterAdvanceMode: mode));
              setSt(() {});
            },
          ),
      ],
    );
  }

  /// 小说：仅滚动 / 单页左右翻
  Widget _buildNovelModeSelector(
    ReaderSettings settings,
    ReaderStore store,
    StateSetter setSt,
  ) {
    final modes = [ReaderMode.defaultScroll, ReaderMode.singlePage];
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final mode in modes)
          ChoiceChip(
            label: Text(mode == ReaderMode.singlePage ? '左右翻页' : '纵向滚动'),
            selected:
                settings.mode == mode ||
                (mode == ReaderMode.defaultScroll &&
                    settings.mode != ReaderMode.singlePage),
            onSelected: (_) {
              store.updateSettings(settings.copyWith(mode: mode));
              setSt(() {});
            },
          ),
      ],
    );
  }

  Widget _buildNovelThemeSelector(
    ReaderSettings settings,
    ReaderStore store,
    StateSetter setSt,
  ) {
    final labels = {
      NovelTheme.white: '纸张白',
      NovelTheme.sepia: '护眼黄',
      NovelTheme.green: '护眼绿',
      NovelTheme.dark: '夜间',
      NovelTheme.extension: '扩展主题',
    };
    final displayTheme =
        settings.novelTheme == NovelTheme.extension &&
            ThemeExtensionStore.instance.active?.theme.hasReader != true
        ? NovelTheme.sepia
        : settings.novelTheme;
    final cs = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
        final minimumWidth = 64 * scale;
        final columns = constraints.maxWidth >= minimumWidth * 4 + 24
            ? 4
            : constraints.maxWidth >= minimumWidth * 2 + 8
            ? 2
            : 1;
        final width = (constraints.maxWidth - 8 * (columns - 1)) / columns;
        return Wrap(
          spacing: 8,
          runSpacing: 10,
          children: [
            for (final t in NovelTheme.values.where(
              (t) =>
                  t != NovelTheme.extension ||
                  ThemeExtensionStore.instance.active?.theme.hasReader == true,
            ))
              SizedBox(
                width: width,
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: () {
                    store.updateSettings(settings.copyWith(novelTheme: t));
                    setSt(() {});
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    constraints: const BoxConstraints(minHeight: 90),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 14,
                    ),
                    decoration: BoxDecoration(
                      color: NovelThemePalette.of(
                        t,
                        brightness: Theme.of(context).brightness,
                      ).background,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: displayTheme == t
                            ? cs.primary
                            : cs.outlineVariant.withValues(alpha: .6),
                        width: displayTheme == t ? 2 : 1,
                      ),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            'Aa',
                            maxLines: 1,
                            style: TextStyle(
                              fontSize: 21,
                              fontWeight: FontWeight.w500,
                              color: NovelThemePalette.of(
                                t,
                                brightness: Theme.of(context).brightness,
                              ).title,
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            if (displayTheme == t) ...[
                              Icon(
                                Icons.check_circle_rounded,
                                size: 10,
                                color: NovelThemePalette.of(
                                  t,
                                  brightness: Theme.of(context).brightness,
                                ).title,
                              ),
                              const SizedBox(width: 3),
                            ],
                            Flexible(
                              child: Text(
                                labels[t] ?? '',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 10,
                                  color: NovelThemePalette.of(
                                    t,
                                    brightness: Theme.of(context).brightness,
                                  ).text,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildOrientationSelector(
    ReaderSettings settings,
    ReaderStore store,
    StateSetter setSt,
  ) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final o in ReaderOrientation.values)
          ChoiceChip(
            label: Text(_orientationLabel(o)),
            selected: settings.orientation == o,
            onSelected: (_) {
              store.updateSettings(settings.copyWith(orientation: o));
              setSt(() {});
              _applyOrientation(o);
            },
          ),
      ],
    );
  }

  String _modeLabel(ReaderMode m) {
    switch (m) {
      case ReaderMode.defaultScroll:
        return '纵向滚动';
      case ReaderMode.singlePage:
        return '单页式';
      case ReaderMode.strip:
        return '条漫';
      case ReaderMode.stripGap:
        return '条漫留白';
    }
  }

  String _orientationLabel(ReaderOrientation o) {
    switch (o) {
      case ReaderOrientation.auto:
        return '自动';
      case ReaderOrientation.portrait:
        return '竖屏';
      case ReaderOrientation.landscape:
        return '横屏';
    }
  }

  void _applyOrientation(ReaderOrientation o) {
    _appliedOrientation = o;
    AppSystemUiController.setReaderOrientations(_deviceOrientationsFor(o));
  }

  List<DeviceOrientation> _deviceOrientationsFor(ReaderOrientation o) {
    return switch (o) {
      ReaderOrientation.portrait => const [
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
      ],
      ReaderOrientation.landscape => const [
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ],
      ReaderOrientation.auto => DeviceOrientation.values,
    };
  }
}

// ─── 辅助组件 ───────────────────────────────────────────

class _ContinuousChapterKeys {
  _ContinuousChapterKeys(int itemCount)
    : itemKeys = List<GlobalKey>.generate(
        itemCount,
        (_) => GlobalKey(),
        growable: false,
      );

  final GlobalKey headerKey = GlobalKey();
  final List<GlobalKey> itemKeys;
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          letterSpacing: .5,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

class _SwitchTile extends StatelessWidget {
  const _SwitchTile({
    required this.title,
    required this.value,
    required this.onChanged,
    this.subtitle,
  });
  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return DesignSwitchTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      tileColor: Theme.of(context).colorScheme.surfaceContainerLow,
      dense: true,
      title: Text(
        title,
        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
      ),
      subtitle: subtitle != null
          ? Text(
              subtitle!,
              style: TextStyle(
                fontSize: 11,
                height: 1.65,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            )
          : null,
      value: value,
      onChanged: onChanged,
    );
  }
}

class _SliderTile extends StatelessWidget {
  const _SliderTile({
    required this.title,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.unit,
    required this.onChanged,
  });
  final String title;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final String unit;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              title,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
            ),
            Text(
              '${value.toStringAsFixed(max < 3 ? 1 : 0)}$unit',
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.onSurface
                    .withValues(alpha: 0.6),
              ),
            ),
          ],
        ),
        Slider(
          value: value,
          min: min,
          max: max,
          divisions: divisions,
          onChanged: onChanged,
        ),
      ],
    );
  }
}

/// 阅读器骨架屏：章节加载期间展示，避免空白闪烁
class _ReaderSkeleton extends StatelessWidget {
  const _ReaderSkeleton({this.title});
  final String? title;

  factory _ReaderSkeleton.novel(String? title) => _ReaderSkeleton(title: title);

  @override
  Widget build(BuildContext context) {
    final lineColor = Theme.of(context).colorScheme.onSurface
        .withValues(alpha: 0.08);
    final titleColor = Theme.of(context).colorScheme.onSurface
        .withValues(alpha: 0.4);
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 80),
      children: [
        if (title != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 18),
            child: Text(
              title!,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: titleColor,
              ),
            ),
          ),
        for (int i = 0; i < 8; i++)
          Container(
            height: i % 3 == 2 ? 14 : 16,
            margin: const EdgeInsets.only(bottom: 14),
            decoration: BoxDecoration(
              color: lineColor,
              borderRadius: BorderRadius.circular(4),
            ),
          ),
        const SizedBox(height: 12),
        Container(
          height: 16,
          margin: const EdgeInsets.only(bottom: 14),
          width: double.infinity,
          decoration: BoxDecoration(
            color: lineColor,
            borderRadius: BorderRadius.circular(4),
          ),
        ),
      ],
    );
  }
}

/// 双页拆分时取原图左/右半幅
enum _ImageHalf { left, right }

/// 漫画图片：失败自动重试 3 次，可双指缩放
/// 支持 http(s):// 网络图片与 file:// 本地离线图片
class _ComicImage extends StatefulWidget {
  const _ComicImage({
    required this.ticketOrUrl,
    required this.fallbacks,
    required this.index,
    required this.total,
    this.enableZoom = false,
    required this.onToggleToolbar,
    this.referer = '',
    this.cropFraction = 0,
    this.forceCover = false,
    this.imageHalf,
  });

  final String ticketOrUrl;
  final List<String> fallbacks;
  final int index;
  final int total;
  final bool enableZoom;
  final VoidCallback onToggleToolbar;
  final String referer;
  final double cropFraction;
  final bool forceCover;

  /// null=整图；left/right=双页拆分半幅
  final _ImageHalf? imageHalf;

  @override
  State<_ComicImage> createState() => _ComicImageState();
}

class _ComicImageState extends State<_ComicImage>
    with AutomaticKeepAliveClientMixin {
  int _attempt = 0;
  bool _failed = false;
  String? _currentUrl;
  Offset? _downPos;
  bool? _localExists;

  /// 本地图片真实比例（宽/高），解码后填充
  double? _localRatio;
  static final Map<String, bool> _existsCache = {};

  @override
  bool get wantKeepAlive => PerformanceConfig.profile.keepAliveImages;

  @override
  void initState() {
    super.initState();
    _currentUrl = widget.ticketOrUrl;
    if (_isLocal) _checkLocalExists();
  }

  @override
  void didUpdateWidget(covariant _ComicImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.ticketOrUrl == widget.ticketOrUrl) return;
    _attempt = 0;
    _failed = false;
    _currentUrl = widget.ticketOrUrl;
    _localExists = null;
    _localRatio = null;
    if (_isLocal) _checkLocalExists();
  }

  bool get _isLocal =>
      _currentUrl != null && _currentUrl!.startsWith('file://');
  String? _resolvedStoragePath;
  String get _localPath => _resolvedStoragePath ?? _currentUrl!.substring(7);

  void _checkLocalExists() {
    final raw = _currentUrl!.substring(7);
    if (raw.startsWith('arcshelf-dav:') ||
        raw.startsWith('arcshelf-backup:') ||
        StorageRef.parse(raw) != null) {
      _resolvedStoragePath = null;
      _localExists = false;
      StorageLocations.instance
          .file(raw)
          .then((file) {
            if (!mounted || _currentUrl != 'file://$raw') return;
            setState(() {
              _resolvedStoragePath = file.path;
              _localExists = true;
            });
            _resolveLocalSize(file);
          })
          .catchError((Object _) {
            if (mounted && _currentUrl == 'file://$raw')
              setState(() {
                _failed = true;
                _localExists = false;
              });
          });
      return;
    }
    _resolvedStoragePath = null;
    final path = _localPath;
    final cached = _existsCache[path];
    if (cached != null) {
      _localExists = cached;
      if (cached) _resolveLocalSize(File(path));
      return;
    }
    _localExists = false;
    File(path).exists().then((exists) {
      _existsCache[path] = exists;
      if (mounted) {
        setState(() => _localExists = exists);
        if (exists) _resolveLocalSize(File(path));
      } else {
        _localExists = exists;
      }
    });
  }

  /// 解析本地图片真实尺寸，用于动态设置 AspectRatio
  void _resolveLocalSize(File file) {
    // Do not resolve FileImage at its original size just to discover the
    // aspect ratio: tall comic pages can otherwise be fully decoded before
    // the first frame is painted. The integrity probe decodes a tiny sample.
    inspectComicImageFile(file.path)
        .then((inspection) {
          if (!mounted || !_isLocal || _localPath != file.path) return;
          if (inspection.isComplete) {
            setState(() => _localRatio = inspection.aspectRatio);
          }
        })
        .catchError((_) {});
  }

  void _retry() {
    if (_isLocal) {
      setState(() => _failed = true);
      return;
    }
    final configured = PerformanceConfig.profile.retriesBeforeFallback;
    // Initial request + at least two fresh origin requests. A retry token is
    // passed down so a corrupt/partial cache entry can never be reused.
    final need = configured < 2 ? 2 : configured;
    if (_attempt >= need) {
      final fallbackIdx = _attempt - need;
      if (fallbackIdx < widget.fallbacks.length) {
        setState(() {
          _currentUrl = widget.fallbacks[fallbackIdx];
          _failed = false;
          _attempt++;
        });
        return;
      }
      setState(() => _failed = true);
      return;
    }
    setState(() {
      _failed = false;
      _attempt++;
    });
  }

  void _manualRetry() {
    if (_isLocal) {
      _checkLocalExists();
      return;
    }
    setState(() {
      _attempt = 0;
      _failed = false;
      _currentUrl = widget.ticketOrUrl;
    });
  }

  BoxFit get _fit => widget.forceCover ? BoxFit.cover : BoxFit.contain;

  Widget _placeholder(BuildContext context) {
    return AspectRatio(
      aspectRatio: widget.forceCover ? 3 / 4 : 3 / 5,
      child: ColoredBox(
        color: Theme.of(context).colorScheme.surfaceContainerHighest
            .withValues(alpha: 0.35),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(height: 10),
              Text(
                '正在校验第 ${widget.index} 页…',
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.onSurface
                      .withValues(alpha: 0.55),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _errorWidget(BuildContext context) {
    return AspectRatio(
      aspectRatio: 3 / 4,
      child: Container(
        color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.04),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.broken_image_outlined,
              size: 48,
              color: Theme.of(context).colorScheme.onSurface
                  .withValues(alpha: 0.3),
            ),
            const SizedBox(height: 8),
            Text(
              '第 ${widget.index} 页加载失败或图片不完整',
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.onSurface
                    .withValues(alpha: 0.5),
              ),
            ),
            const SizedBox(height: 8),
            TextButton(onPressed: _manualRetry, child: const Text('重新请求原站')),
          ],
        ),
      ),
    );
  }

  Widget _wrapWithCrop(Widget image) {
    if (widget.cropFraction <= 0) return image;
    return ClipRect(
      child: FractionallySizedBox(
        widthFactor: 1.0 - widget.cropFraction * 0.1,
        heightFactor: 1.0 - widget.cropFraction * 0.1,
        child: image,
      ),
    );
  }

  /// 双页拆分：裁出左/右半幅
  Widget _wrapWithHalf(Widget image) {
    final half = widget.imageHalf;
    if (half == null) return image;
    return ClipRect(
      child: Align(
        alignment: half == _ImageHalf.left
            ? Alignment.centerLeft
            : Alignment.centerRight,
        widthFactor: 0.5,
        child: image,
      ),
    );
  }

  Widget _wrapImage(Widget image) => _wrapWithHalf(_wrapWithCrop(image));

  @override
  Widget build(BuildContext context) {
    super.build(context); // AutomaticKeepAliveClientMixin
    // 离线本地图片
    if (_isLocal) {
      if (_localExists == false) {
        if (_failed) return _errorWidget(context);
        return _placeholder(context);
      }
      final file = File(_localPath);
      final perf = PerformanceConfig.profile;
      final ratio = _localRatio ?? 3 / 5;
      final cacheWidth = comicDecodeCacheWidth(
        aspectRatio: ratio,
        desiredWidth:
            (MediaQuery.sizeOf(context).width *
                    MediaQuery.devicePixelRatioOf(context))
                .round(),
        maxWidth: perf.memCacheMaxWidth,
        maxDecodedBytes: (perf.imageCacheBytes ~/ 4)
            .clamp(8 << 20, 16 << 20)
            .toInt(),
      );
      final image = _wrapImage(
        AspectRatio(
          aspectRatio: widget.imageHalf != null
              ? (_localRatio != null ? _localRatio! / 2 : 3 / 10)
              : ratio,
          child: Image.file(
            file,
            fit: BoxFit.contain,
            width: double.infinity,
            cacheWidth: cacheWidth,
            gaplessPlayback: true,
            filterQuality: perf.filterQuality,
            errorBuilder: (_, __, ___) => _errorWidget(context),
          ),
        ),
      );
      return Listener(
        onPointerDown: (e) => _downPos = e.position,
        onPointerUp: (e) {
          if (_downPos != null && (e.position - _downPos!).distance < 20) {
            widget.onToggleToolbar();
          }
          _downPos = null;
        },
        child: widget.enableZoom
            ? InteractiveViewer(maxScale: 3.0, minScale: 1.0, child: image)
            : image,
      );
    }

    // 在线图片
    final url = _currentUrl ?? '';
    if (url.isEmpty) {
      return _errorWidget(context);
    }

    final headers = <String, String>{
      'User-Agent':
          'Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) '
          'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.0 '
          'Mobile/15E148 Safari/604.1',
      'Accept': 'image/webp,image/apng,image/*,*/*;q=0.8',
    };
    if (widget.referer.isNotEmpty) {
      headers['Referer'] = widget.referer;
    }

    final raw = _OnlineImage(
      url: url,
      headers: headers,
      onError: _retry,
      failed: _failed,
      index: widget.index,
      retryGeneration: _attempt,
      fit: _fit,
      placeholder: _placeholder(context),
      errorWidget: _errorWidget(context),
    );

    final content = widget.enableZoom
        ? InteractiveViewer(
            maxScale: 3.0,
            minScale: 1.0,
            child: _wrapImage(raw),
          )
        : _wrapImage(raw);
    return Listener(
      onPointerDown: (e) => _downPos = e.position,
      onPointerUp: (e) {
        if (_downPos != null && (e.position - _downPos!).distance < 20) {
          widget.onToggleToolbar();
        }
        _downPos = null;
      },
      child: content,
    );
  }
}

class _OnlineImage extends StatefulWidget {
  const _OnlineImage({
    required this.url,
    required this.headers,
    required this.onError,
    required this.failed,
    required this.index,
    required this.retryGeneration,
    required this.fit,
    required this.placeholder,
    required this.errorWidget,
  });

  final String url;
  final Map<String, String> headers;
  final VoidCallback onError;
  final bool failed;
  final int index;
  final int retryGeneration;
  final BoxFit fit;
  final Widget placeholder;
  final Widget errorWidget;

  @override
  State<_OnlineImage> createState() => _OnlineImageState();
}

class _OnlineImageState extends State<_OnlineImage> {
  static const _defaultRatio = 3 / 5;
  static const _maxImageBytes = 40 * 1024 * 1024;
  final _cache = ContentCacheManager.instance;
  File? _file;
  double _aspectRatio = _defaultRatio;
  bool _loading = true;
  int _generation = 0;
  int _reportedFailureGeneration = -1;

  @override
  void initState() {
    super.initState();
    _load(forceOrigin: widget.retryGeneration > 0);
  }

  @override
  void didUpdateWidget(covariant _OnlineImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url ||
        oldWidget.retryGeneration != widget.retryGeneration ||
        oldWidget.failed != widget.failed) {
      _load(forceOrigin: true);
    }
  }

  @override
  void dispose() {
    _generation++;
    super.dispose();
  }

  Future<void> _load({required bool forceOrigin}) async {
    final generation = ++_generation;
    if (widget.failed) {
      if (mounted) {
        setState(() {
          _loading = false;
          _file = null;
        });
      }
      return;
    }
    if (mounted) {
      setState(() {
        _loading = true;
        _file = null;
      });
    }

    final key = widget.url;
    // flutter_cache_manager uses a process-wide in-memory subject for each
    // cache key. A forced retry with the same key can replace that subject
    // while an older prefetch is still delivering events, which surfaces as
    // "Cannot add new events after calling close" from the cache manager.
    // Give an explicit origin retry an isolated key instead of replacing an
    // in-flight stream for the normal URL.
    final downloadKey = forceOrigin ? '$key#reader-retry-$generation' : key;
    try {
      if (forceOrigin) {
        final cached = await _cache.getFileFromCache(key);
        if (cached != null) {
          await FileImage(File(cached.file.path)).evict();
        }
        await _cache.removeFile(key);
      } else {
        final cached = await _cache.getFileFromCache(key);
        if (cached != null) {
          final accepted = await _acceptFile(
            File(cached.file.path),
            generation,
          );
          if (accepted) return;
          if (!mounted || generation != _generation) return;
          await FileImage(File(cached.file.path)).evict();
          await _cache.removeFile(key);
        }
      }

      final perf = PerformanceConfig.profile;
      final headers = <String, String>{...widget.headers};
      if (forceOrigin) {
        headers['Cache-Control'] = 'no-cache, no-store';
        headers['Pragma'] = 'no-cache';
      }
      final timeout = perf.httpConnectTimeout + perf.httpReceiveTimeout;
      final downloaded = await _cache
          .downloadFile(
            widget.url,
            key: downloadKey,
            authHeaders: headers,
            force: false,
          )
          .timeout(timeout);
      final file = File(downloaded.file.path);
      if (await _acceptFile(file, generation)) return;
      if (!mounted || generation != _generation) return;
      await FileImage(file).evict();
      await _cache.removeFile(key);
      throw const FormatException('comic image integrity check failed');
    } catch (_) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _loading = false;
        _file = null;
      });
      _reportFailure(generation);
    }
  }

  Future<bool> _acceptFile(File file, int generation) async {
    final length = await file.length();
    if (length < 64 || length > _maxImageBytes) return false;
    final bytes = await file.readAsBytes();
    final inspection = await inspectComicImageBytes(bytes);
    if (!inspection.isComplete || !mounted || generation != _generation) {
      return false;
    }
    await FileImage(file).evict();
    if (!mounted || generation != _generation) return false;
    setState(() {
      _file = file;
      _aspectRatio = inspection.aspectRatio;
      _loading = false;
    });
    return true;
  }

  void _reportFailure(int generation) {
    if (_reportedFailureGeneration == generation) return;
    _reportedFailureGeneration = generation;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && generation == _generation) widget.onError();
    });
  }

  @override
  Widget build(BuildContext context) {
    if (widget.failed) {
      return widget.errorWidget;
    }
    if (_loading || _file == null) return widget.placeholder;
    final perf = PerformanceConfig.profile;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final screenW = MediaQuery.sizeOf(context).width;
    final memW = comicDecodeCacheWidth(
      aspectRatio: _aspectRatio,
      desiredWidth: (screenW * dpr).round(),
      maxWidth: perf.memCacheMaxWidth,
      maxDecodedBytes: (perf.imageCacheBytes ~/ 4)
          .clamp(8 << 20, 16 << 20)
          .toInt(),
    );

    return AspectRatio(
      aspectRatio: _aspectRatio,
      child: Image.file(
        _file!,
        fit: widget.fit,
        width: double.infinity,
        cacheWidth: memW,
        filterQuality: perf.filterQuality,
        gaplessPlayback: true,
        errorBuilder: (_, __, ___) {
          _reportFailure(_generation);
          return widget.errorWidget;
        },
      ),
    );
  }
}

class _ReaderTypographyPreview extends StatelessWidget {
  const _ReaderTypographyPreview({required this.settings});
  final ReaderSettings settings;
  @override
  Widget build(BuildContext context) {
    final palette = NovelThemePalette.of(
      settings.novelTheme,
      brightness: Theme.of(context).brightness,
    );
    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: palette.background,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: palette.title.withValues(alpha: .12)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '字里行间，皆是远方',
            style: TextStyle(
              fontSize: settings.novelFontSize + 1,
              color: palette.title,
              height: 1.5,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            '${settings.novelIndent ? '\u3000\u3000' : ''}灯光落在书页上，喧闹渐渐远去。翻开下一页，故事仍在继续。',
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: settings.novelFontSize,
              height: settings.novelLineHeight,
              color: palette.text,
            ),
          ),
          const SizedBox(height: 13),
          Text(
            '阅读效果预览',
            style: TextStyle(
              fontSize: 10,
              letterSpacing: .8,
              color: palette.secondary,
            ),
          ),
        ],
      ),
    );
  }
}
