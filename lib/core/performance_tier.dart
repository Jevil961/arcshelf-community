import 'package:flutter/material.dart';
import 'package:flutter/painting.dart';

/// 网络 / 源加载档位（用户可选）
///
/// - [saver] 节省：最保守，弱网优先稳定、省流量
/// - [normal] 普通：平衡（默认）
/// - [superMode] 超级：尽量放宽缓存/预取/多路径
enum PerformanceTier { saver, normal, superMode }

extension PerformanceTierX on PerformanceTier {
  String get id => switch (this) {
    PerformanceTier.saver => 'saver',
    PerformanceTier.normal => 'normal',
    PerformanceTier.superMode => 'super',
  };

  String get label => switch (this) {
    PerformanceTier.saver => '省电',
    PerformanceTier.normal => '自动',
    PerformanceTier.superMode => '性能',
  };

  String get subtitle => switch (this) {
    PerformanceTier.saver => '弱网优先，省流量与内存',
    PerformanceTier.normal => '根据设备与电量平衡流畅和占用',
    PerformanceTier.superMode => '尽量放宽缓存/预取，连读更顺',
  };

  static PerformanceTier fromId(String? id) {
    switch (id) {
      case 'saver':
      case 'save':
      case 'low':
        return PerformanceTier.saver;
      case 'super':
      case 'high':
      case 'max':
        return PerformanceTier.superMode;
      case 'normal':
      case 'mid':
      default:
        return PerformanceTier.normal;
    }
  }
}

/// 各档位具体参数（源限制 / 图片缓存 / 预取等）
class PerformanceProfile {
  const PerformanceProfile({
    required this.tier,
    required this.imageCacheCount,
    required this.imageCacheBytes,
    required this.listCacheExtent,
    required this.prefetchCount,
    required this.memCacheMaxWidth,
    required this.diskCacheMaxWidth,
    required this.fadeIn,
    required this.fadeOut,
    required this.chapterPathRace,
    required this.retriesBeforeFallback,
    required this.filterQuality,
    required this.keepAliveImages,
    required this.httpConnectTimeout,
    required this.httpReceiveTimeout,
  });

  final PerformanceTier tier;

  /// Flutter ImageCache 张数上限
  final int imageCacheCount;

  /// Flutter ImageCache 字节上限
  final int imageCacheBytes;

  /// 漫画列表预构建区域（逻辑像素）
  final double listCacheExtent;

  /// 章节就绪后预取张数（含当前页方向）
  final int prefetchCount;

  /// 网络图 memCacheWidth 上限
  final int memCacheMaxWidth;

  /// 磁盘缓存宽度上限
  final int diskCacheMaxWidth;

  final Duration fadeIn;
  final Duration fadeOut;

  /// 章节 HTML 是否 APP+网页并行竞速
  final bool chapterPathRace;

  /// 主 URL 失败几次后切镜像
  final int retriesBeforeFallback;

  final FilterQuality filterQuality;
  final bool keepAliveImages;

  final Duration httpConnectTimeout;
  final Duration httpReceiveTimeout;

  static PerformanceProfile of(PerformanceTier tier) {
    switch (tier) {
      case PerformanceTier.saver:
        return const PerformanceProfile(
          tier: PerformanceTier.saver,
          imageCacheCount: 80,
          imageCacheBytes: 32 << 20, // 32MB
          listCacheExtent: 600,
          prefetchCount: 2,
          memCacheMaxWidth: 1080,
          diskCacheMaxWidth: 1280,
          fadeIn: Duration(milliseconds: 120),
          fadeOut: Duration(milliseconds: 80),
          chapterPathRace: false,
          retriesBeforeFallback: 2,
          filterQuality: FilterQuality.low,
          keepAliveImages: false,
          httpConnectTimeout: Duration(seconds: 12),
          httpReceiveTimeout: Duration(seconds: 25),
        );
      case PerformanceTier.normal:
        return const PerformanceProfile(
          tier: PerformanceTier.normal,
          imageCacheCount: 180,
          imageCacheBytes: 96 << 20, // 96MB
          listCacheExtent: 1600,
          prefetchCount: 5,
          memCacheMaxWidth: 1600,
          diskCacheMaxWidth: 2160,
          fadeIn: Duration.zero,
          fadeOut: Duration.zero,
          chapterPathRace: true,
          retriesBeforeFallback: 1,
          filterQuality: FilterQuality.medium,
          keepAliveImages: true,
          httpConnectTimeout: Duration(seconds: 10),
          httpReceiveTimeout: Duration(seconds: 20),
        );
      case PerformanceTier.superMode:
        return const PerformanceProfile(
          tier: PerformanceTier.superMode,
          imageCacheCount: 360,
          imageCacheBytes: 220 << 20, // 220MB
          listCacheExtent: 3600,
          prefetchCount: 12,
          memCacheMaxWidth: 2560,
          diskCacheMaxWidth: 3200,
          fadeIn: Duration.zero,
          fadeOut: Duration.zero,
          chapterPathRace: true,
          retriesBeforeFallback: 1,
          filterQuality: FilterQuality.medium,
          keepAliveImages: true,
          httpConnectTimeout: Duration(seconds: 8),
          httpReceiveTimeout: Duration(seconds: 18),
        );
    }
  }

  /// 应用到全局 ImageCache（启动 / 切换档位时调用）
  void applyImageCache() {
    final cache = PaintingBinding.instance.imageCache;
    cache.maximumSize = imageCacheCount;
    cache.maximumSizeBytes = imageCacheBytes;
  }
}

/// 运行时当前档位（session 写入；爬虫/阅读器读取，避免层层传参）
class PerformanceConfig {
  PerformanceConfig._();

  static PerformanceTier _tier = PerformanceTier.normal;
  static bool _powerSave = false;
  static bool _automaticConserve = false;

  static PerformanceTier get tier => _tier;
  static bool get powerSave =>
      _powerSave || (_tier == PerformanceTier.normal && _automaticConserve);

  static PerformanceProfile get profile {
    final base = PerformanceProfile.of(
      _tier == PerformanceTier.normal && _automaticConserve
          ? PerformanceTier.saver
          : _tier,
    );
    if (!_powerSave) return base;
    // 省电：在当前档位上再压一档资源
    return PerformanceProfile(
      tier: base.tier,
      imageCacheCount: (base.imageCacheCount * 0.45).round().clamp(40, 200),
      imageCacheBytes: (base.imageCacheBytes * 0.4).round().clamp(
        16 << 20,
        80 << 20,
      ),
      listCacheExtent: (base.listCacheExtent * 0.5).clamp(400, 2000),
      prefetchCount: (base.prefetchCount / 2).ceil().clamp(1, 6),
      memCacheMaxWidth: (base.memCacheMaxWidth * 0.7).round().clamp(640, 1600),
      diskCacheMaxWidth: (base.diskCacheMaxWidth * 0.7).round().clamp(
        720,
        2000,
      ),
      fadeIn: base.fadeIn,
      fadeOut: base.fadeOut,
      chapterPathRace: false,
      retriesBeforeFallback: base.retriesBeforeFallback,
      filterQuality: FilterQuality.low,
      keepAliveImages: false,
      httpConnectTimeout: base.httpConnectTimeout,
      httpReceiveTimeout: base.httpReceiveTimeout,
    );
  }

  static void setTier(PerformanceTier tier) {
    _tier = tier;
    profile.applyImageCache();
  }

  static bool updateAutomatic({
    required bool lowRam,
    required int battery,
    required bool charging,
  }) {
    final conserve = lowRam || (!charging && battery >= 0 && battery < 20);
    if (conserve == _automaticConserve) return false;
    _automaticConserve = conserve;
    profile.applyImageCache();
    return true;
  }

  static void applyPowerSaveOverlay(bool on) {
    _powerSave = on;
    profile.applyImageCache();
  }
}
