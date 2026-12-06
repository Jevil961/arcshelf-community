import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:html/parser.dart' as html;

import '../crawler/base_provider.dart';
import 'rule_evaluator.dart';
import 'rule_source.dart';

/// Generic user-imported rules. There are no site names, endpoints or parsers.
class JsonRuleProvider extends BaseProvider with HttpMixin {
  JsonRuleProvider(super.definition)
    : rule = RuleSource.fromJson(
        Map<String, dynamic>.from(definition.config['rule'] as Map),
      ) {
    setHeaders({'Referer': rule.baseUrl, ...rule.headers});
  }
  final RuleSource rule;
  static bool Function(SourceDefinition)? authorization;
  final _works = <String, Map<String, dynamic>>{};
  final _chapterTitles = <String, String>{};
  void _authorize() {
    if (!rule.compatible || authorization?.call(definition) != true) {
      throw StateError('JSON 来源已停用、移除或需要重新导入');
    }
  }

  String _resolve(String value, String base) {
    var uri = Uri.parse(base).resolve(value.trim());
    if (!rule.legacyHttp && uri.scheme == 'http') {
      uri = uri.replace(scheme: 'https');
    }
    if (!publicRuleUrl(uri) || (!rule.legacyHttp && uri.scheme != 'https')) {
      throw const FormatException('来源返回了无效或不允许的内容地址');
    }
    return uri.toString();
  }

  Future<(dynamic, String)> _fetch(
    String request,
    RuleEvaluator evaluator,
  ) async {
    _authorize();
    if (request.startsWith('@js:') || request.startsWith('<js>')) {
      request = await evaluator.text('', request);
    }
    request = await evaluator.template(request, encodeKey: true);
    final separator = request.indexOf(',{');
    var options = <String, dynamic>{};
    if (separator >= 0) {
      options = Map<String, dynamic>.from(
        jsonDecode(request.substring(separator + 1)) as Map,
      );
      request = request.substring(0, separator);
    }
    if (options.keys.any(
      (key) => !const {
        'method',
        'body',
        'headers',
        'charset',
        'timeout',
        'followRedirects',
        'type',
      }.contains(key),
    )) {
      throw const FormatException('请求使用了尚未支持的 URL 选项');
    }
    if ((options['charset'] != null &&
            !const {
              'utf-8',
              'utf8',
            }.contains(options['charset'].toString().toLowerCase())) ||
        options['type'] != null ||
        options['followRedirects'] == false) {
      throw const FormatException('当前不支持该编码、请求类型或跳转设置');
    }
    final url = _resolve(
      request,
      evaluator.baseUrl.isEmpty ? rule.baseUrl : evaluator.baseUrl,
    );
    final method = (options['method'] ?? 'GET').toString().toUpperCase();
    if (!const {'GET', 'POST'}.contains(method)) {
      throw const FormatException('JSON 来源仅支持 GET 与 POST');
    }
    final headers = <String, dynamic>{};
    if (options['headers'] is Map) {
      for (final entry in (options['headers'] as Map).entries) {
        final key = entry.key.toString();
        if (const {
              'authorization',
              'cookie',
              'x-api-key',
              'host',
              'content-length',
            }.contains(key.toLowerCase()) ||
            '$key${entry.value}'.contains(RegExp(r'[\r\n]'))) {
          throw const FormatException('请求头包含不允许的凭据或字符');
        }
        headers[key] = entry.value.toString();
      }
    }
    final String body;
    if (method == 'POST') {
      body = await evaluator.template(
        options['body']?.toString() ?? '',
        encodeKey: true,
      );
    } else {
      body = '';
    }
    final response = await http.request<String>(
      url,
      data: method == 'POST' ? body : null,
      options: Options(
        method: method,
        headers: headers,
        receiveTimeout: Duration(
          milliseconds: (int.tryParse('${options['timeout']}') ?? 20000).clamp(
            1000,
            60000,
          ),
        ),
        responseType: ResponseType.plain,
      ),
    );
    _authorize();
    final raw = response.data ?? '';
    if (utf8.encode(raw).length > 8 * 1024 * 1024) {
      throw const FormatException('来源页面超过 8 MiB');
    }
    if ((response.statusCode ?? 500) >= 400) {
      throw StateError('来源 HTTP ${response.statusCode}');
    }
    dynamic value = raw;
    if (raw.trimLeft().startsWith('{') || raw.trimLeft().startsWith('[')) {
      try {
        value = jsonDecode(raw);
      } catch (_) {}
    }
    final finalUrl =
        response.requestOptions.extra['arcshelf.final_url']?.toString() ??
        response.realUri.toString();
    return (value, _resolve(finalUrl, url));
  }

  Future<List<Map<String, dynamic>>> _books(
    String request,
    Map<String, dynamic> selectors, {
    required String query,
    required int page,
  }) async {
    if (request.isEmpty || rule.rule(selectors, 'bookList').isEmpty) return [];
    final (document, url) = await _fetch(
      request,
      RuleEvaluator(baseUrl: rule.baseUrl, key: query, page: page),
    );
    final evaluator = RuleEvaluator(baseUrl: url, key: query, page: page);
    final entries = await evaluator.list(
      document,
      rule.rule(selectors, 'bookList'),
    );
    if (entries.length > 1000) throw const FormatException('单页作品数量超过上限');
    final results = <Map<String, dynamic>>[];
    final ids = <String>{};
    for (final entry in entries) {
      final name = await evaluator.text(entry, rule.rule(selectors, 'name'));
      final rawId = await evaluator.text(
        entry,
        rule.rule(selectors, 'bookUrl'),
      );
      if (name.isEmpty || rawId.isEmpty) continue;
      final id = _resolve(rawId, url);
      if (!ids.add(id)) continue;
      final rawCover = await evaluator.text(
        entry,
        rule.rule(selectors, 'coverUrl'),
      );
      final item = workDict(
        workId: id,
        title: name,
        author: await evaluator.text(entry, rule.rule(selectors, 'author')),
        cover: rawCover.isEmpty ? '' : _resolve(rawCover, url),
        description: await evaluator.text(entry, rule.rule(selectors, 'intro')),
      );
      _works.remove(id);
      _works[id] = item;
      while (_works.length > 100) {
        _works.remove(_works.keys.first);
      }
      results.add(item);
    }
    return results;
  }

  @override
  Future<List<Map<String, dynamic>>> search(String query, {int page = 1}) =>
      _books(rule.searchUrl, rule.search, query: query, page: page);
  @override
  Future<List<Map<String, dynamic>>> discover({
    String view = 'all',
    int page = 1,
    String? genre,
    String? status,
    String? region,
    String? sort,
  }) async {
    var request = rule.exploreUrl;
    if (request.trimLeft().startsWith('[')) {
      final options = jsonDecode(request) as List;
      request = options
          .whereType<Map>()
          .map((row) => row['url']?.toString() ?? '')
          .firstWhere((s) => s.isNotEmpty, orElse: () => '');
    } else if (request.contains('::')) {
      request = request
          .split(RegExp(r'\r?\n|&&'))
          .firstWhere((s) => s.contains('::'), orElse: () => '')
          .split('::')
          .skip(1)
          .join('::');
    }
    return _books(
      request,
      rule.explore.isEmpty ? rule.search : rule.explore,
      query: '',
      page: page,
    );
  }

  @override
  Future<Map<String, dynamic>> getWork(String workId) async {
    final (document, url) = await _fetch(
      _resolve(workId, rule.baseUrl),
      RuleEvaluator(baseUrl: rule.baseUrl),
    );
    final evaluator = RuleEvaluator(baseUrl: url);
    final init = rule.rule(rule.info, 'init');
    final info = init.isEmpty ? document : await evaluator.list(document, init);
    final infoInput = info is List && info.length == 1 ? info.first : info;
    final cached = _works[workId] ?? {};
    var title = await evaluator.text(infoInput, rule.rule(rule.info, 'name'));
    title = title.isEmpty ? cached['title']?.toString() ?? '' : title;
    if (title.isEmpty) throw const FormatException('详情页没有书名，无法确认作品');
    final cover = await evaluator.text(
      infoInput,
      rule.rule(rule.info, 'coverUrl'),
    );
    final tocUrl = await evaluator.text(
      infoInput,
      rule.rule(rule.info, 'tocUrl'),
    );
    var next = tocUrl.isEmpty ? url : _resolve(tocUrl, url);
    dynamic current = document;
    final seenPages = <String>{}, seenChapters = <String>{};
    final chapters = <Map<String, dynamic>>[];
    var chapterSelector = rule.rule(rule.toc, 'chapterList');
    final reversed = chapterSelector.startsWith('-');
    if (reversed) chapterSelector = chapterSelector.substring(1);
    for (var page = 0; ; page++) {
      if (page >= 100 || !seenPages.add(next)) {
        throw const FormatException('目录分页过多或循环，未返回不完整目录');
      }
      if (page > 0 || next != url) {
        final fetched = await _fetch(next, RuleEvaluator(baseUrl: url));
        current = fetched.$1;
        next = fetched.$2;
      }
      final eval = RuleEvaluator(baseUrl: next);
      for (final entry in await eval.list(current, chapterSelector)) {
        final rawUrl = await eval.text(
          entry,
          rule.rule(rule.toc, 'chapterUrl'),
        );
        final chapterName = await eval.text(
          entry,
          rule.rule(rule.toc, 'chapterName'),
        );
        if (rawUrl.isEmpty || chapterName.isEmpty) {
          throw const FormatException('目录章节缺少名称或地址');
        }
        final id = _resolve(rawUrl, next);
        if (!seenChapters.add(id)) continue;
        if (chapters.length >= 20000) {
          throw const FormatException('目录超过 20000 章');
        }
        chapters.add(
          chapterBrief(
            chapterId: id,
            title: chapterName,
            index: chapters.length,
          ),
        );
        _chapterTitles[id] = chapterName;
        if (_chapterTitles.length > 50000) {
          _chapterTitles.remove(_chapterTitles.keys.first);
        }
      }
      final following = await eval.text(
        current,
        rule.rule(rule.toc, 'nextTocUrl'),
      );
      if (following.isEmpty) break;
      next = _resolve(following, next);
    }
    if (chapters.isEmpty) throw const FormatException('目录为空，来源规则或站点可能已变化');
    if (reversed) {
      final ordered = chapters.reversed.toList();
      chapters.clear();
      for (final chapter in ordered) {
        chapters.add({...chapter, 'index': chapters.length});
      }
    }
    final result = workDict(
      workId: workId,
      title: title,
      author: await evaluator.text(infoInput, rule.rule(rule.info, 'author')),
      cover: cover.isEmpty
          ? cached['cover']?.toString() ?? ''
          : _resolve(cover, url),
      description: await evaluator.text(
        infoInput,
        rule.rule(rule.info, 'intro'),
      ),
      chapters: chapters,
      chapterCount: chapters.length,
    );
    _works[workId] = result;
    return result;
  }

  @override
  Future<Map<String, dynamic>> getChapter(String chapterId) async {
    var next = _resolve(chapterId, rule.baseUrl);
    final seen = <String>{}, images = <String>{};
    final texts = <String>[];
    for (var page = 0; ; page++) {
      if (page >= 50 || !seen.add(next)) {
        throw const FormatException('正文分页过多或循环，未返回截断内容');
      }
      final (document, url) = await _fetch(next, RuleEvaluator(baseUrl: next));
      final evaluator = RuleEvaluator(baseUrl: url);
      var value = await evaluator.text(
        document,
        rule.rule(rule.content, 'content'),
      );
      final replace = rule.rule(rule.content, 'replaceRegex');
      if (replace.isNotEmpty) {
        value = replace.startsWith('@js:') || replace.startsWith('<js>')
            ? await evaluator.text(value, replace)
            : await evaluator.script(
                'String(result).replace(new RegExp(${jsonEncode(replace.split('##').first)},"g"),${jsonEncode(replace.split('##').skip(1).join('##'))})',
                value,
              ) as String;
      }
      if (rule.type == 'comic') {
        if (value.trim().isEmpty) {
          throw const FormatException('图片分页为空，未返回不完整章节');
        }
        final fragment = html.parseFragment(value);
        final candidates = fragment.querySelectorAll('img');
        final values = candidates.isEmpty
            ? value.split(RegExp(r'\s+'))
            : candidates.map((e) => e.attributes['src'] ?? '').toList();
        for (var raw in values) {
          if (raw.trim().isEmpty) continue;
          final options = raw.indexOf(',{');
          if (options >= 0) raw = raw.substring(0, options);
          images.add(_resolve(raw, url));
          if (images.length > 3000) throw const FormatException('单章图片超过上限');
        }
      } else {
        if (value.contains(
          RegExp(r'<(?:p|div|br|span)\b', caseSensitive: false),
        )) {
          value = value.replaceAll(
            RegExp(r'<br\s*/?>|</p>|</div>', caseSensitive: false),
            '\n',
          );
          value = html.parseFragment(value).text ?? '';
        }
        value = value.trim();
        if (value.isEmpty) throw const FormatException('正文页为空，未保存不完整章节');
        texts.add(value);
        if (texts.fold<int>(0, (sum, t) => sum + t.length) > 4 * 1024 * 1024) {
          throw const FormatException('正文超过上限');
        }
      }
      final following = await evaluator.text(
        document,
        rule.rule(rule.content, 'nextContentUrl'),
      );
      if (following.isEmpty) break;
      final followingUrl = _resolve(following, url);
      if (followingUrl != chapterId &&
          _chapterTitles.containsKey(followingUrl)) {
        break;
      }
      next = followingUrl;
    }
    _authorize();
    if (rule.type == 'comic') {
      if (images.isEmpty) throw const FormatException('章节没有图片，来源可能需要更新');
      return comicPayload(chapterId, images.toList());
    }
    return novelPayload(chapterId, texts.join('\n\n'));
  }
}
