import 'package:flutter/painting.dart';

/// 将小说章节正文按屏幕尺寸切成「一屏一页」，供单页左右翻页使用。
class NovelPaginator {
  NovelPaginator._();

  /// [body] 已拼好的整章文本（可含标题与段落分隔）
  static List<String> paginate({
    required String body,
    required TextStyle style,
    required double maxWidth,
    required double maxHeight,
  }) {
    if (body.isEmpty) return const [''];
    if (maxWidth <= 0 || maxHeight <= 0) return [body];

    final pages = <String>[];
    var start = 0;
    final total = body.length;
    // Every branch advances by at least one whole code point. A fixed page
    // cap silently discarded the chapter tail with large fonts/small panes.
    while (start < total) {
      final remaining = body.substring(start);
      final endRel = _fitLength(
        text: remaining,
        style: style,
        maxWidth: maxWidth,
        maxHeight: maxHeight,
      );
      if (endRel <= 0) {
        // 单个 Unicode 码点都放不下时仍要保证分页继续，但不能把代理对
        // （emoji、CJK 扩展区生僻字等）从中间切开。
        final firstEnd = _nextCodePointBoundary(remaining, 0);
        pages.add(remaining.substring(0, firstEnd));
        start += firstEnd;
        continue;
      }
      final safeEnd = _floorCodePointBoundary(remaining, endRel);
      if (safeEnd <= 0) {
        final firstEnd = _nextCodePointBoundary(remaining, 0);
        pages.add(remaining.substring(0, firstEnd));
        start += firstEnd;
        continue;
      }
      pages.add(remaining.substring(0, safeEnd));
      start += safeEnd;
      // 吃掉页首多余换行
      while (start < total &&
          (body.codeUnitAt(start) == 0x0A || body.codeUnitAt(start) == 0x0D)) {
        start++;
      }
    }
    if (pages.isEmpty) return [body];
    return pages;
  }

  /// 返回在 maxWidth×maxHeight 内最多可放下的字符数（从开头算）
  static int _fitLength({
    required String text,
    required TextStyle style,
    required double maxWidth,
    required double maxHeight,
  }) {
    if (text.isEmpty) return 0;
    // 先用估算缩小搜索区间
    final probe = TextPainter(
      text: TextSpan(text: '国', style: style),
      textDirection: TextDirection.ltr,
    )..layout();
    final lineH =
        (probe.height > 0 ? probe.height : (style.fontSize ?? 17)) *
        (style.height ?? 1.85);
    final lines = (maxHeight / lineH).floor().clamp(1, 200);
    final charsPerLine = (maxWidth / ((style.fontSize ?? 17) * 0.95))
        .floor()
        .clamp(4, 80);
    final estimate = (lines * charsPerLine).clamp(1, text.length);

    var lo = 1;
    var hi = text.length;
    // 若预估明显偏大，先截断上界
    if (estimate < text.length) {
      hi = _floorCodePointBoundary(text, estimate.clamp(1, text.length));
      if (hi <= 0) hi = _nextCodePointBoundary(text, 0);
      // 若预估仍超高，向下；若还能装，再向上扩
      if (_heightOf(text.substring(0, hi), style, maxWidth) > maxHeight) {
        // binary below
      } else {
        // 尝试扩展
        var expand = hi;
        while (expand < text.length) {
          var next = _floorCodePointBoundary(
            text,
            (expand + (text.length - expand) ~/ 2 + 1).clamp(
              expand + 1,
              text.length,
            ),
          );
          if (next <= expand) {
            next = _nextCodePointBoundary(text, expand);
          }
          if (_heightOf(text.substring(0, next), style, maxWidth) <=
              maxHeight) {
            expand = next;
            if (expand >= text.length) break;
          } else {
            break;
          }
          // 线性小步，避免复杂
          if (next == expand) {
            // binary search from expand to text.length
            lo = expand;
            hi = text.length;
            break;
          }
        }
        if (expand >= text.length &&
            _heightOf(text, style, maxWidth) <= maxHeight) {
          return text.length;
        }
        lo = expand;
        hi = text.length;
      }
    }

    // 二分：最大 end 使得高度 <= maxHeight
    var best = lo;
    var left = lo;
    var right = hi;
    while (left <= right) {
      final mid = (left + right) >> 1;
      final boundary = _floorCodePointBoundary(text, mid);
      if (boundary <= 0) {
        left = mid + 1;
        continue;
      }
      final h = _heightOf(text.substring(0, boundary), style, maxWidth);
      if (h <= maxHeight) {
        best = boundary;
        left = mid + 1;
      } else {
        right = mid - 1;
      }
    }
    // 尽量在段落/句号处断开，减少半句
    if (best > 0 && best < text.length) {
      final soft = _preferBreak(text, best);
      if (soft > 0 && soft < best) {
        final h = _heightOf(text.substring(0, soft), style, maxWidth);
        if (h <= maxHeight) best = soft;
      }
    }
    final result = _floorCodePointBoundary(text, best.clamp(1, text.length));
    return result > 0 ? result : _nextCodePointBoundary(text, 0);
  }

  static int _floorCodePointBoundary(String text, int requested) {
    var index = requested.clamp(0, text.length);
    if (index > 0 &&
        index < text.length &&
        _isHighSurrogate(text.codeUnitAt(index - 1)) &&
        _isLowSurrogate(text.codeUnitAt(index))) {
      index--;
    }
    return index;
  }

  static int _nextCodePointBoundary(String text, int start) {
    if (start >= text.length) return text.length;
    final first = text.codeUnitAt(start);
    if (_isHighSurrogate(first) &&
        start + 1 < text.length &&
        _isLowSurrogate(text.codeUnitAt(start + 1))) {
      return start + 2;
    }
    return start + 1;
  }

  static bool _isHighSurrogate(int value) => value >= 0xD800 && value <= 0xDBFF;

  static bool _isLowSurrogate(int value) => value >= 0xDC00 && value <= 0xDFFF;

  static double _heightOf(String text, TextStyle style, double maxWidth) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.justify,
    )..layout(maxWidth: maxWidth);
    return painter.height;
  }

  /// 在 [end] 前找最近的换行/句读，且不少于 end*0.65
  static int _preferBreak(String text, int end) {
    final minKeep = (end * 0.65).floor();
    const marks = ['\n', '。', '！', '？', '…', '」', '』', '”', '；'];
    for (var i = end - 1; i >= minKeep; i--) {
      final ch = text[i];
      if (marks.contains(ch)) return i + 1;
    }
    // 空白
    for (var i = end - 1; i >= minKeep; i--) {
      if (text[i] == ' ' || text[i] == '\u3000') return i + 1;
    }
    return end;
  }

  /// 把标题 + 段落列表拼成带缩进的整章正文
  static String buildBody({
    required String title,
    required List<String> paragraphs,
    required bool indent,
  }) {
    final buf = StringBuffer();
    if (title.isNotEmpty) {
      buf.writeln(title);
      buf.writeln();
    }
    for (final raw in paragraphs) {
      final isDialog =
          raw.startsWith('"') ||
          raw.startsWith('「') ||
          raw.startsWith('“') ||
          raw.startsWith('『');
      final para = indent && !isDialog ? '\u3000\u3000$raw' : raw;
      buf.writeln(para);
      buf.writeln();
    }
    return buf.toString().trimRight();
  }
}
