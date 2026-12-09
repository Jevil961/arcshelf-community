/// 通用组件库
library arcshelf.widgets;

import '../models/interface_theme.dart';
import '../models/app_design.dart';

import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:shimmer/shimmer.dart';

import '../core/crawler/crawler_engine.dart';
import '../core/storage/offline_store.dart';
import '../models/models.dart';
import '../services/content_cache_manager.dart';
import '../services/cover_file_resolver.dart';
import 'studio_motion.dart';
import 'collection_ui.dart';
import 'template_sections.dart';

/// Main-tab layout whose operation header never participates in content
/// scrolling. Keeping this contract in one widget prevents a nested inner
/// list from permanently consuming the gesture that should restore a floating
/// outer app bar.
class FixedHeaderPageBody extends StatelessWidget {
  const FixedHeaderPageBody({
    super.key,
    required this.appBar,
    required this.body,
    this.header,
    this.templatePage,
  });

  final PreferredSizeWidget appBar;
  final Widget? header;
  final Widget body;
  final String? templatePage;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: LayoutBuilder(
        builder: (context, constraints) {
          // Orientation requests may be ignored in split-screen mode. Reserve
          // a usable content area and make only an oversized operation panel
          // internally scrollable instead of letting the whole page overflow.
          final reservedBodyExtent = constraints.maxHeight < 480 ? 96.0 : 160.0;
          final maxHeaderExtent =
              (constraints.maxHeight -
                      appBar.preferredSize.height -
                      reservedBodyExtent -
                      8)
                  .clamp(0.0, double.infinity);
          return Column(
            children: [
              ...templateSections(context, templatePage ?? '', {
                'header': [appBar],
                'filters': [
                  if (header != null)
                    ConstrainedBox(
                      constraints: BoxConstraints(maxHeight: maxHeaderExtent),
                      child: SingleChildScrollView(
                        primary: false,
                        physics: const ClampingScrollPhysics(),
                        child: header,
                      ),
                    ),
                ],
              }),
              const SizedBox(height: 8),
              Expanded(
                child: !AppDesign.of(context).original
                    ? body
                    : ClipRRect(
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(28),
                        ),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Theme.of(context).colorScheme.surface
                                    .withValues(alpha: .45),
                                Theme.of(context).scaffoldBackgroundColor
                                    .withValues(alpha: .1),
                              ],
                            ),
                          ),
                          child: body,
                        ),
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// 图片组件
///
/// - 若 [ticketOrUrl] 以 http(s):// 开头：APP 直连源站 CDN 加载，
///   通过 [referer] 传递防盗链 Referer（由调用方从源配置中提取）。
/// - 其他值一律视为无效旧票据并显示占位图；不会请求服务器图片代理。
class ProtectedImage extends StatelessWidget {
  const ProtectedImage({
    super.key,
    required this.ticketOrUrl,
    this.fit = BoxFit.cover,
    this.width,
    this.height,
    this.borderRadius,
    this.placeholder,
    this.referer = '',
    this.useShimmer = false,
    this.cacheWidth,
  });

  final String ticketOrUrl;
  final BoxFit fit;
  final double? width;
  final double? height;
  final BorderRadius? borderRadius;
  final Widget? placeholder;
  final String referer;

  /// 网格封面等场景关闭 shimmer，降低大量列表卡顿
  final bool useShimmer;

  /// 解码宽度上限（逻辑像素）；按设备像素比换算 memCacheWidth
  final double? cacheWidth;

  @override
  Widget build(BuildContext context) {
    final local = OfflineStore.instance.localCoverPath(ticketOrUrl);
    if (ticketOrUrl.startsWith('file://') ||
        ticketOrUrl.startsWith('arcshelf-dav:') ||
        ticketOrUrl.startsWith('arcshelf-backup:')) {
      return FutureBuilder<File?>(
        key: ValueKey(ticketOrUrl),
        future: resolveCoverFile(ticketOrUrl),
        builder: (context, snapshot) {
          if (snapshot.data == null) return _placeholder(context);
          final image = Image.file(
            snapshot.data!,
            fit: fit,
            width: width,
            height: height,
            cacheWidth:
                ((cacheWidth ?? width ?? 120) *
                        MediaQuery.devicePixelRatioOf(context))
                    .round()
                    .clamp(64, 720),
            errorBuilder: (_, __, ___) => _placeholder(context),
          );
          return borderRadius == null
              ? image
              : ClipRRect(borderRadius: borderRadius!, child: image);
        },
      );
    }
    if (local != null) {
      final image = Image.file(
        File(local),
        fit: fit,
        width: width,
        height: height,
        cacheWidth:
            ((cacheWidth ?? width ?? 120) *
                    MediaQuery.devicePixelRatioOf(context))
                .round()
                .clamp(64, 720),
        errorBuilder: (_, __, ___) => _placeholder(context),
      );
      return borderRadius == null
          ? image
          : ClipRRect(borderRadius: borderRadius!, child: image);
    }
    if (ticketOrUrl.isEmpty) {
      return _placeholder(context);
    }

    if (!ticketOrUrl.startsWith('http://') &&
        !ticketOrUrl.startsWith('https://')) {
      return _placeholder(context);
    }
    final imageUrl = ticketOrUrl;
    final headers = <String, String>{
      if (referer.isNotEmpty) 'Referer': referer,
      'User-Agent':
          'Mozilla/5.0 (Linux; Android 12; Pixel 6) AppleWebKit/537.36 '
          '(KHTML, like Gecko) Chrome/114.0.0.0 Mobile Safari/537.36',
    };

    final dpr = MediaQuery.devicePixelRatioOf(context);
    final logicalW = cacheWidth ?? width ?? 120;
    final memW = (logicalW * dpr).round().clamp(64, 720);

    final image = CachedNetworkImage(
      cacheManager: ContentCacheManager.instance,
      imageUrl: imageUrl,
      fit: fit,
      width: width,
      height: height,
      httpHeaders: headers,
      // 按显示尺寸解码，避免 3 列网格把封面原图塞满内存
      memCacheWidth: memW,
      maxWidthDiskCache: memW * 2,
      fadeInDuration: StudioMotion.reduceOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 220),
      fadeOutDuration: StudioMotion.reduceOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 120),
      placeholder: (_, __) => _placeholder(context),
      errorWidget: (_, __, ___) => _error(context),
    );
    // 官方：裁剪比 Opacity 便宜，但仍有成本；优先 hardEdge，避免 antiAliasWithSaveLayer
    if (borderRadius != null) {
      return ClipRRect(
        borderRadius: borderRadius!,
        clipBehavior: Clip.hardEdge,
        child: image,
      );
    }
    return image;
  }

  Widget _placeholder(BuildContext context) {
    if (placeholder != null) return placeholder!;
    final base = Theme.of(context).colorScheme.onSurface
        .withValues(alpha: 0.06);
    if (!useShimmer) {
      return Container(width: width, height: height, color: base);
    }
    return Shimmer.fromColors(
      enabled: !StudioMotion.reduceOf(context),
      baseColor: base,
      highlightColor: Theme.of(context).colorScheme.onSurface
          .withValues(alpha: 0.12),
      child: Container(width: width, height: height, color: Colors.black),
    );
  }

  Widget _error(BuildContext context) => Container(
    width: width,
    height: height,
    color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.05),
    child: Icon(
      Icons.broken_image_outlined,
      color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.3),
    ),
  );
}

/// 作品卡片（网格用）
///
/// [source] 可选：携带 SourceInfo 以便详情页直接使用本地爬虫
class WorkCard extends StatelessWidget {
  const WorkCard({
    super.key,
    required this.item,
    this.source,
    this.crossAxisCount = 3,
    this.showSource = false,
    this.themedLayout = false,
    this.sourceLabel,
    this.onTap,
  });

  final Map<String, dynamic> item;
  final SourceInfo? source;
  final int crossAxisCount;
  final bool showSource;
  final bool themedLayout;
  final String? sourceLabel;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final src = item['source']?.toString() ?? '';
    final workId = item['work_id']?.toString() ?? '';
    final title = item['title']?.toString() ?? '未命名';
    final cover = item['cover']?.toString() ?? '';
    final author = item['author']?.toString() ?? '';
    final status = item['status']?.toString() ?? '';

    // 从爬虫引擎查找该源的 CDN Referer，用于封面图防盗链
    final referer =
        (CrawlerEngine.instance.sourceDef(src)?.config['cdn_referer']
            as String?) ??
        '';

    final meta = [author, status].where((s) => s.isNotEmpty).join(' · ');

    final layout = InterfaceTheme.of(context);
    void open() {
      if (onTap != null) {
        onTap!();
        return;
      }
      context.push(
        '/work/$src/${Uri.encodeComponent(workId)}',
        extra: source?.id == src
            ? source
            : CrawlerEngine.instance.sourceInfo(src),
      );
    }

    if (themedLayout && !AppDesign.of(context).original) {
      return CollectionCoverCard(
        title: title,
        cover: cover,
        source: src,
        subtitle: meta,
        onTap: open,
      );
    }
    if (themedLayout && layout.collectionView == 'list') {
      return Card(
        child: InkWell(
          onTap: open,
          borderRadius: BorderRadius.circular(layout.radius),
          child: Padding(
            padding: EdgeInsets.all(layout.spacing),
            child: Row(
              children: [
                SizedBox(
                  width: 70,
                  child: AspectRatio(
                    aspectRatio: layout.coverRatio,
                    child: ProtectedImage(
                      ticketOrUrl: cover,
                      referer: referer,
                      borderRadius: BorderRadius.circular(layout.radius * .6),
                      placeholder: TitleCoverPlaceholder(title: title),
                    ),
                  ),
                ),
                SizedBox(width: layout.spacing),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 17 * layout.textScale,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(meta, maxLines: 2, overflow: TextOverflow.ellipsis),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right_rounded),
              ],
            ),
          ),
        ),
      );
    }
    return RepaintBoundary(
      child: StudioPressable(
        onTap:
            onTap ??
            () => context.push(
              '/work/$src/${Uri.encodeComponent(workId)}',
              extra: source?.id == src
                  ? source
                  : CrawlerEngine.instance.sourceInfo(src),
            ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: themedLayout ? layout.coverRatio : 3 / 4,
              child: cover.isEmpty
                  ? TitleCoverPlaceholder(title: title)
                  : ProtectedImage(
                      ticketOrUrl: cover,
                      fit: BoxFit.cover,
                      borderRadius: BorderRadius.circular(16),
                      referer: referer,
                      useShimmer: false,
                      cacheWidth: 220,
                      placeholder: TitleCoverPlaceholder(title: title),
                    ),
            ),
            const SizedBox(height: 9),
            // 固定两行高度，不靠 Flexible 压缩，长标题尽量显示完整
            SizedBox(
              height: 36 * MediaQuery.textScalerOf(context).scale(1),
              child: Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  height: 1.3,
                  letterSpacing: -0.1,
                ),
              ),
            ),
            if (showSource)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  sourceLabel ?? source?.name ?? src,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
              ),
            if (meta.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  meta,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10.5,
                    height: 1.2,
                    color: Theme.of(context).colorScheme.onSurface
                        .withValues(alpha: 0.5),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 封面为空时用书名首字占位
class TitleCoverPlaceholder extends StatelessWidget {
  const TitleCoverPlaceholder({super.key, required this.title});
  final String title;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ch = title.trim().characters.isNotEmpty
        ? title.trim().characters.first
        : '书';
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            cs.primary.withValues(alpha: 0.18),
            cs.primary.withValues(alpha: 0.08),
          ],
        ),
      ),
      alignment: Alignment.center,
      child: Text(
        ch,
        style: TextStyle(
          fontSize: 32,
          fontWeight: FontWeight.w700,
          color: cs.primary.withValues(alpha: 0.7),
        ),
      ),
    );
  }
}

/// 空状态
class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.action,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 84,
              height: 84,
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.primary
                    .withValues(alpha: .08),
                borderRadius: BorderRadius.circular(28),
                border: Border.all(
                  color: Theme.of(context).colorScheme.primary
                      .withValues(alpha: .12),
                ),
              ),
              child: Icon(
                icon,
                size: 34,
                color: Theme.of(context).colorScheme.primary
                    .withValues(alpha: .8),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              title,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: Theme.of(context).colorScheme.onSurface
                    .withValues(alpha: 0.9),
              ),
            ),
            if (subtitle != null) ...[
              const SizedBox(height: 9),
              Text(
                subtitle!,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.6,
                  color: Theme.of(context).colorScheme.onSurface
                      .withValues(alpha: 0.45),
                ),
              ),
            ],
            if (action != null) ...[const SizedBox(height: 18), action!],
          ],
        ),
      ),
    );
  }
}

/// 加载骨架：恢复轻量 Shimmer，数量控制在 6 格减轻负担
class LoadingGrid extends StatelessWidget {
  const LoadingGrid({super.key, this.crossAxisCount = 3});

  final int crossAxisCount;

  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context).colorScheme.onSurface
        .withValues(alpha: 0.06);
    final hi = Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.12);
    return GridView.builder(
      padding: const EdgeInsets.all(16),
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: crossAxisCount,
        crossAxisSpacing: 12,
        mainAxisSpacing: 16,
        childAspectRatio: 0.54,
      ),
      itemCount: 6,
      itemBuilder: (_, __) => Shimmer.fromColors(
        enabled: !StudioMotion.reduceOf(context),
        baseColor: base,
        highlightColor: hi,
        period: const Duration(milliseconds: 1400),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Container(
                decoration: BoxDecoration(
                  color: Colors.black,
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Container(height: 12, color: Colors.black),
            const SizedBox(height: 4),
            Container(width: 60, height: 10, color: Colors.black),
          ],
        ),
      ),
    );
  }
}

/// 段落标题
class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.action});
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
      child: Row(
        children: [
          Text(
            text,
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.2,
              color: Theme.of(context).colorScheme.onSurface,
            ),
          ),
          const Spacer(),
          if (action != null) action!,
        ],
      ),
    );
  }
}

/// 源状态标签
class SourceStatusDot extends StatelessWidget {
  const SourceStatusDot({super.key, required this.status});
  final String status;

  @override
  Widget build(BuildContext context) {
    Color c;
    switch (status) {
      case 'ready':
        c = const Color(0xFF5E6B47);
        break;
      case 'degraded':
        c = const Color(0xFFB8782E);
        break;
      case 'open':
        c = const Color(0xFF8C5A1E);
        break;
      default:
        c = Colors.grey;
    }
    return Container(
      width: 8,
      height: 8,
      decoration: BoxDecoration(color: c, shape: BoxShape.circle),
    );
  }
}

/// 简易错误重试
class ErrorRetry extends StatelessWidget {
  const ErrorRetry({super.key, required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        key: const PageStorageKey<String>('error-retry-scroll'),
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            EmptyState(
              icon: Icons.cloud_off_outlined,
              title: '故事暂时没有到达',
              subtitle: '检查网络后重试，也可以换一条线路',
              action: FilledButton.tonalIcon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('重新加载'),
              ),
            ),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: ExpansionTile(
                key: const PageStorageKey<String>('error-retry-details'),
                title: const Text('查看原因', style: TextStyle(fontSize: 12)),
                shape: const Border(),
                collapsedShape: const Border(),
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    child: SelectableText(
                      key: const PageStorageKey<String>('error-retry-message'),
                      message,
                      style: TextStyle(
                        fontSize: 11,
                        height: 1.6,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 任务状态徽章
class TaskStatusBadge extends StatelessWidget {
  const TaskStatusBadge({super.key, required this.status});
  final String status;

  @override
  Widget build(BuildContext context) {
    final map = {
      'queued': ('排队中', const Color(0xFF6B7280)),
      'running': ('下载中', const Color(0xFF5E6B47)),
      'pausing': ('暂停中', const Color(0xFFB8782E)),
      'paused': ('已暂停', const Color(0xFFB8782E)),
      'retrying': ('重试中', const Color(0xFFB8782E)),
      'completed': ('已完成', const Color(0xFF5E6B47)),
      'partial': ('部分完成', const Color(0xFFB8782E)),
      'failed': ('失败', const Color(0xFFB05A3A)),
      'expired': ('已过期', const Color(0xFF9CA3AF)),
      'cancelled': ('已取消', const Color(0xFF9CA3AF)),
    };
    final e = map[status] ?? ('未知', Colors.grey);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: e.$2.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        e.$1,
        style: TextStyle(
          fontSize: 11,
          color: e.$2,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
