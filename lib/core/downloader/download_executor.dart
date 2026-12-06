import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;

import '../../models/models.dart';
import '../crawler/base_provider.dart';
import '../crawler/crawler_engine.dart';
import '../image_integrity.dart';
import '../storage/offline_store.dart';

/// 单章节下载结果
enum ChapterDownloadStatus { success, failed, skipped }

class DownloadCancelledException implements Exception {
  const DownloadCancelledException();

  @override
  String toString() => '下载已取消';
}

class ChapterDownloadResult {
  const ChapterDownloadResult({
    required this.chapterId,
    required this.title,
    required this.status,
    this.error,
  });
  final String chapterId;
  final String title;
  final ChapterDownloadStatus status;
  final String? error;
}

/// 下载进度回调
typedef DownloadProgress = void Function(DownloadProgressUpdate update);

class DownloadProgressUpdate {
  const DownloadProgressUpdate({
    required this.completedChapters,
    required this.totalChapters,
    required this.currentChapterTitle,
    required this.progress,
    this.failedChapters = 0,
    this.currentChapterIndex = -1,
    this.currentChapterTotal = 0,
    this.currentChapterReceived = 0,
    this.receivedBytes = 0,
    this.speedBps = 0,
    this.committedChapterId,
    this.newlyDownloaded = false,
  });
  final int completedChapters;
  final int totalChapters;
  final String currentChapterTitle;
  final double progress; // 0-100 总进度
  final int failedChapters;

  /// 当前章节内部进度（用于漫画多图章节）
  /// -1 表示未开始或已跳过
  final int currentChapterIndex;
  final int currentChapterTotal;
  final int currentChapterReceived;

  /// 累计已接收字节（用于显示总流量）
  final int receivedBytes;

  /// 实时网速（字节/秒）
  final int speedBps;

  /// Set only after a chapter has been committed to offline storage.  The
  /// store uses this as a durable resume/checkpoint boundary.
  final String? committedChapterId;
  final bool newlyDownloaded;
}

/// 下载执行器
///
/// 职责：
/// - 通过本地爬虫直连源站抓取章节内容（不依赖任何后端代理）
/// - 写入离线存储（小说→txt 文件，漫画→图片目录）
/// - 实时回调进度
/// - 支持取消
/// - 图片完整性校验（< 100 字节判为不完整，最多 6 次重试）
class DownloadExecutor {
  DownloadExecutor(this.source);

  final SourceInfo source;
  bool _cancelled = false;
  CancelToken? _cancelToken;

  void cancel() {
    _cancelled = true;
    // 取消进行中的 HTTP 请求，避免取消后进度回调继续触发
    final ct = _cancelToken;
    if (ct != null && !ct.isCancelled) {
      ct.cancel('user cancelled');
    }
  }

  void _throwIfCancelled() {
    if (_cancelled) throw const DownloadCancelledException();
  }

  /// 下载整本作品（已下载的章节自动跳过）
  ///
  /// [work] 必须含完整章节列表（先调 getWork 拿到）
  Future<List<ChapterDownloadResult>> downloadWork({
    required Work work,
    required List<ChapterRef> chapters,
    DownloadProgress? onProgress,
  }) async {
    _cancelled = false;
    final results = <ChapterDownloadResult>[];
    final offline = OfflineStore.instance;
    await offline.init();

    final provider = CrawlerEngine.instance.providerFor(source.id);
    if (provider == null) {
      throw Exception('该线路暂无本地爬虫实现，无法下载');
    }

    // 保存作品元数据
    await offline.saveWork(work);

    final total = chapters.length;
    var completed = 0;
    var failed = 0;

    // 网速与流量统计
    var totalReceivedBytes = 0;
    var chapterReceivedBytes = 0;
    var speedSampleStart = DateTime.now();
    var speedSampleBytes = 0;
    var lastSpeed = 0;

    void emitProgress({
      required String title,
      int chapterIdx = -1,
      int chapterTotal = 0,
      int chapterReceived = 0,
      String? committedChapterId,
      bool newlyDownloaded = false,
    }) {
      final now = DateTime.now();
      final elapsed = now.difference(speedSampleStart).inMilliseconds;
      if (elapsed >= 500) {
        // 每 500ms 重新计算一次网速，避免抖动
        lastSpeed = (speedSampleBytes * 1000 / elapsed).round();
        speedSampleStart = now;
        speedSampleBytes = 0;
      }
      onProgress?.call(
        DownloadProgressUpdate(
          completedChapters: completed,
          totalChapters: total,
          currentChapterTitle: title,
          progress: total == 0 ? 100 : (completed / total) * 100,
          failedChapters: failed,
          currentChapterIndex: chapterIdx,
          currentChapterTotal: chapterTotal,
          currentChapterReceived: chapterReceived,
          receivedBytes: totalReceivedBytes,
          speedBps: lastSpeed,
          committedChapterId: committedChapterId,
          newlyDownloaded: newlyDownloaded,
        ),
      );
    }

    for (var i = 0; i < chapters.length; i++) {
      if (_cancelled) break;
      final ch = chapters[i];
      chapterReceivedBytes = 0;

      // 跳过已下载章节
      final already = await offline.reconcileDownloadedChapter(
        source: source.id,
        workId: work.workId,
        chapter: ch,
        contentType: work.contentType,
      );
      if (already) {
        completed++;
        results.add(
          ChapterDownloadResult(
            chapterId: ch.id,
            title: ch.title,
            status: ChapterDownloadStatus.skipped,
          ),
        );
        emitProgress(title: ch.title, committedChapterId: ch.id);
        continue;
      }

      emitProgress(
        title: ch.title,
        chapterIdx: 0,
        chapterTotal: 1,
        chapterReceived: 0,
      );

      var newlyDownloaded = false;
      try {
        // 本地爬虫直连源站抓取章节内容
        final data = await provider.getChapter(ch.id);
        _throwIfCancelled();
        final payload = ChapterPayload.fromJson(data);
        if (work.contentType == ContentType.novel) {
          final text = payload.text;
          if (text.isEmpty) throw Exception('章节内容为空');
          // 估算文本字节数（UTF-8 中文约 3 字节/字）
          final textBytes = text.length * 3;
          totalReceivedBytes += textBytes;
          speedSampleBytes += textBytes;
          chapterReceivedBytes = textBytes;
          emitProgress(
            title: ch.title,
            chapterIdx: 1,
            chapterTotal: 1,
            chapterReceived: chapterReceivedBytes,
          );
          await offline.saveNovelChapter(
            source: source.id,
            workId: work.workId,
            chapter: ch,
            text: text,
          );
          if (_cancelled) {
            await offline.discardChapter(source.id, work.workId, ch.id);
            throw const DownloadCancelledException();
          }
        } else {
          // 漫画：直接下载图片到本地（不走任何后端代理）
          final assets = payload.assets;
          final imagePaths = await _downloadImages(
            provider: provider,
            assets: assets,
            sourceId: source.id,
            workId: work.workId,
            chapterId: ch.id,
            onImageProgress: (imgIdx, imgTotal, received, total) {
              final delta = received - chapterReceivedBytes;
              if (delta > 0) {
                chapterReceivedBytes = received;
                totalReceivedBytes += delta;
                speedSampleBytes += delta;
              }
              emitProgress(
                title: ch.title,
                chapterIdx: imgIdx + 1,
                chapterTotal: imgTotal,
                chapterReceived: received,
              );
            },
          );
          if (_cancelled) {
            await offline.discardChapter(source.id, work.workId, ch.id);
            throw const DownloadCancelledException();
          }
          await offline.saveComicChapter(
            source: source.id,
            workId: work.workId,
            chapter: ch,
            images: imagePaths,
          );
          if (_cancelled) {
            await offline.discardChapter(source.id, work.workId, ch.id);
            throw const DownloadCancelledException();
          }
        }
        completed++;
        results.add(
          ChapterDownloadResult(
            chapterId: ch.id,
            title: ch.title,
            status: ChapterDownloadStatus.success,
          ),
        );
        newlyDownloaded = true;
      } on DownloadCancelledException {
        break;
      } catch (e) {
        failed++;
        results.add(
          ChapterDownloadResult(
            chapterId: ch.id,
            title: ch.title,
            status: ChapterDownloadStatus.failed,
            error: e.toString(),
          ),
        );
      }

      emitProgress(
        title: ch.title,
        committedChapterId: newlyDownloaded ? ch.id : null,
        newlyDownloaded: newlyDownloaded,
      );
    }

    // 更新作品元数据的已下载数
    await offline.saveWork(work);

    return results;
  }

  /// 下载漫画章节图片到本地
  ///
  /// APP 直接从源站 CDN 拉取，使用爬虫 Provider 的 dio 实例
  /// （已配置源站 Referer / UA），不经过任何后端代理。
  /// 完整性校验：< 100 字节判为不完整，最多重试 6 次。
  /// [onImageProgress] 回调 (图片下标, 总数, 已接收字节, 当前图总字节)
  Future<List<String>> _downloadImages({
    required BaseProvider provider,
    required List<ChapterAsset> assets,
    required String sourceId,
    required String workId,
    required String chapterId,
    void Function(int imgIdx, int imgTotal, int received, int total)?
    onImageProgress,
  }) async {
    final offline = OfflineStore.instance;
    final finalDir = await offline.chapterDirectory(
      sourceId,
      workId,
      chapterId,
    );
    final partialDir = Directory('${finalDir.path}.partial');
    if (partialDir.existsSync()) partialDir.deleteSync(recursive: true);
    partialDir.createSync(recursive: true);

    final paths = <String>[];
    final downloadableAssets = assets
        .where((asset) => asset.url.isNotEmpty)
        .toList();
    if (downloadableAssets.isEmpty) {
      partialDir.deleteSync(recursive: true);
      throw Exception('章节没有可下载图片');
    }
    final imgTotal = downloadableAssets.length;

    try {
      for (var i = 0; i < downloadableAssets.length; i++) {
        _throwIfCancelled();
        final asset = downloadableAssets[i];
        final url = asset.url;

        // 候选 URL：原图 + fallback
        final candidates = [
          url,
          ...asset.fallbacks,
        ].where((u) => u.isNotEmpty).toList();

        final ext = _guessExt(url);
        final filePath = p.join(
          partialDir.path,
          '${i.toString().padLeft(4, '0')}.$ext',
        );
        var success = false;
        Exception? lastError;

        // 最多 6 次尝试，候选 URL 轮询
        for (var attempt = 0; attempt < 6 && !success; attempt++) {
          _throwIfCancelled();
          final candidate = candidates[attempt % candidates.length];
          // 每次尝试新建 CancelToken，避免复用已取消的 token
          _cancelToken = CancelToken();
          try {
            // HttpMixin 提供带源站 Referer/UA 的字节下载，附带进度回调
            void progress(int received, int total) {
              if (_cancelled) return;
              onImageProgress?.call(i, imgTotal, received, total);
            }

            final bytes = await provider.downloadAsset(
              candidate,
              cancelToken: _cancelToken,
              onReceiveProgress: progress,
            );
            // 完整性校验：< 100 字节判为不完整
            if (bytes.length < 100) {
              throw Exception('图片数据不完整（${bytes.length} 字节）');
            }
            final inspection = await inspectComicImageBytes(bytes);
            if (!inspection.isComplete) {
              throw Exception('图片完整性校验失败（${inspection.issue}）');
            }
            // 解密后扩展名可能与 URL 不一致，统一按魔数
            final savePath = _pathWithMagicExt(filePath, bytes);
            final file = File(savePath);
            await file.writeAsBytes(bytes);
            paths.add(savePath);
            success = true;
          } on DownloadCancelledException {
            rethrow;
          } on DioException catch (e) {
            // 取消导致的异常直接退出重试循环
            if (e.type == DioExceptionType.cancel || _cancelled) {
              throw const DownloadCancelledException();
            }
            lastError = e;
            await Future.delayed(Duration(milliseconds: 500 * (attempt + 1)));
          } catch (e) {
            lastError = e is Exception ? e : Exception(e.toString());
            await Future.delayed(Duration(milliseconds: 500 * (attempt + 1)));
          }
        }

        _throwIfCancelled();

        if (!success && lastError != null) {
          throw lastError;
        }
      }
      if (paths.length != downloadableAssets.length) {
        throw Exception(
          '图片下载不完整（${paths.length}/${downloadableAssets.length}）',
        );
      }
      final backupDir = Directory('${finalDir.path}.previous');
      if (backupDir.existsSync()) backupDir.deleteSync(recursive: true);
      if (finalDir.existsSync()) await finalDir.rename(backupDir.path);
      try {
        await partialDir.rename(finalDir.path);
      } catch (_) {
        if (finalDir.existsSync()) finalDir.deleteSync(recursive: true);
        if (backupDir.existsSync()) await backupDir.rename(finalDir.path);
        rethrow;
      }
      return paths
          .map((path) => p.join(finalDir.path, p.basename(path)))
          .toList(growable: false);
    } catch (_) {
      if (partialDir.existsSync()) partialDir.deleteSync(recursive: true);
      rethrow;
    }
  }

  String _guessExt(String url) {
    final lower = url.toLowerCase();
    if (lower.contains('.webp')) return 'webp';
    if (lower.contains('.png')) return 'png';
    if (lower.contains('.jpeg')) return 'jpeg';
    if (lower.contains('.jpg')) return 'jpg';
    if (lower.contains('.gif')) return 'gif';
    return 'jpg';
  }

  String _pathWithMagicExt(String path, List<int> bytes) {
    String ext = 'jpg';
    if (bytes.length >= 4 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46) {
      ext = 'webp';
    } else if (bytes.length >= 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF) {
      ext = 'jpg';
    } else if (bytes.length >= 4 && bytes[0] == 0x89 && bytes[1] == 0x50) {
      ext = 'png';
    }
    final dot = path.lastIndexOf('.');
    if (dot <= 0) return '$path.$ext';
    return '${path.substring(0, dot)}.$ext';
  }
}
