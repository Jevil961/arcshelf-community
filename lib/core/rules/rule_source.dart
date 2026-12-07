import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../crawler/base_provider.dart';

/// Normalized user rule, retaining the original format for export and updates.
class RuleSource {
  RuleSource._(
    this.original,
    this.format,
    this.name,
    this.baseUrl,
    this.type,
    this.searchUrl,
    this.exploreUrl,
    this.search,
    this.explore,
    this.info,
    this.toc,
    this.content,
    this.headers,
    this.issues,
  );
  final Map<String, dynamic> original;
  final String format, name, baseUrl, type, searchUrl, exploreUrl;
  final Map<String, dynamic> search, explore, info, toc, content;
  final Map<String, String> headers;
  final List<String> issues;
  late final String id =
      'json_${sha256.convert(utf8.encode(original['id']?.toString() ?? '$format:$baseUrl')).toString().substring(0, 40)}';
  late final String digest = sha256
      .convert(utf8.encode(jsonEncode(original)))
      .toString();
  bool get compatible => issues.isEmpty;
  bool get legacyHttp => Uri.parse(baseUrl).scheme == 'http';
  String get author =>
      (original['author'] ?? original['bookSourceGroup'] ?? '').toString();
  String get description =>
      (original['description'] ?? original['bookSourceComment'] ?? '')
          .toString();
  String rule(Map<String, dynamic> group, String key) =>
      group[key]?.toString() ?? '';

  factory RuleSource.fromJson(Map<String, dynamic> raw) {
    Map<String, dynamic> map(dynamic value) =>
        value is Map ? Map<String, dynamic>.from(value) : {};
    String text(dynamic value) => value?.toString().trim() ?? '';
    final flat =
        raw.containsKey('ruleSearchList') || raw.containsKey('ruleChapterList');
    final own = raw['arcshelf_source'] == 1;
    final format = own
        ? 'ArcShelf JSON'
        : flat
        ? '异次元 / 旧版阅读'
        : '阅读 3.x';
    final name = text(raw[own ? 'name' : 'bookSourceName']).isNotEmpty
        ? text(raw[own ? 'name' : 'bookSourceName'])
        : text(raw['ruleName']);
    final base = text(raw[own ? 'base_url' : 'bookSourceUrl']);
    final uri = Uri.tryParse(base);
    if (name.isEmpty ||
        name.length > 160 ||
        uri == null ||
        !publicRuleUrl(uri)) {
      throw const FormatException('来源需要有效名称与公开 HTTP / HTTPS 地址');
    }
    final value = raw[own ? 'content_type' : 'bookSourceType'];
    final type =
        value == 2 ||
            value == 'comic' ||
            text(value).contains('漫画') ||
            text(value).contains('图片') ||
            (flat && value == null)
        ? 'comic'
        : 'novel';
    if (!own && value is num && value != 0 && value != 2) {
      throw const FormatException('当前仅支持小说与漫画来源');
    }
    final search = own
        ? map(raw['search'])
        : flat
        ? <String, dynamic>{
            'bookList': raw['ruleSearchList'],
            'name': raw['ruleSearchName'],
            'bookUrl': raw['ruleSearchNoteUrl'],
            'coverUrl': raw['ruleSearchCoverUrl'],
            'author': raw['ruleSearchAuthor'],
            'intro': raw['ruleSearchIntroduce'],
          }
        : map(raw['ruleSearch']);
    final explore = own
        ? map(raw['explore'])
        : flat
        ? <String, dynamic>{
            'bookList': raw['ruleFindList'],
            'name': raw['ruleFindName'],
            'bookUrl': raw['ruleFindNoteUrl'],
            'coverUrl': raw['ruleFindCoverUrl'],
          }
        : map(raw['ruleExplore']);
    final info = own
        ? map(raw['info'])
        : flat
        ? <String, dynamic>{
            'name': raw['ruleBookName'],
            'author': raw['ruleBookAuthor'],
            'coverUrl': raw['ruleBookCoverUrl'],
            'intro': raw['ruleBookIntroduce'] ?? raw['ruleIntroduce'],
            'tocUrl': raw['ruleBookNoteUrl'],
            'init': raw['ruleBookInfoInit'],
          }
        : map(raw['ruleBookInfo']);
    final toc = own
        ? map(raw['toc'])
        : flat
        ? <String, dynamic>{
            'chapterList': raw['ruleChapterList'],
            'chapterName': raw['ruleChapterName'],
            'chapterUrl': raw['ruleChapterUrl'],
            'nextTocUrl': raw['ruleChapterUrlNext'],
          }
        : map(raw['ruleToc']);
    final content = own
        ? map(raw['content'])
        : flat
        ? <String, dynamic>{
            'content': raw['ruleBookContent'],
            'nextContentUrl': raw['ruleContentUrlNext'],
            'replaceRegex': raw['ruleBookContentReplace'],
          }
        : map(raw['ruleContent']);
    final searchUrl = text(raw[own ? 'search_url' : 'searchUrl']).isNotEmpty
        ? text(raw[own ? 'search_url' : 'searchUrl'])
        : text(raw['ruleSearchUrl']);
    final exploreUrl = text(
      raw[own
          ? 'explore_url'
          : flat
          ? 'ruleFindUrl'
          : 'exploreUrl'],
    );
    var header = raw[own ? 'headers' : 'header'];
    if (header is String && header.trim().isNotEmpty) {
      try {
        header = jsonDecode(header);
      } catch (_) {
        throw const FormatException('请求头需要标准 JSON 对象');
      }
    }
    final headers = <String, String>{};
    for (final entry in map(header).entries) {
      if (entry.key.contains(RegExp(r'[\r\n]')) ||
          text(entry.value).contains(RegExp(r'[\r\n]')) ||
          const {
            'cookie',
            'authorization',
            'x-api-key',
            'proxy-authorization',
            'host',
            'content-length',
          }.contains(entry.key.toLowerCase())) {
        throw const FormatException('此版本不导入账户凭据或代理请求头');
      }
      headers[entry.key] = text(entry.value);
    }
    final issues = <String>[];
    if (text(toc['chapterList']).isEmpty ||
        text(toc['chapterUrl']).isEmpty ||
        text(content['content']).isEmpty) {
      issues.add('缺少目录或正文规则');
    }
    final executableFields = jsonEncode([
      searchUrl,
      exploreUrl,
      search,
      explore,
      info,
      toc,
      content,
    ]);
    final bridges = RegExp(r'java\.([A-Za-z_][A-Za-z0-9_]*)\s*\(')
        .allMatches(executableFields)
        .map((m) => m[1]!)
        .toSet();
    const supported = {
      'getString',
      'getStringList',
      'base64Decode',
      'base64Encode',
      'log',
    };
    for (final method in bridges.difference(supported)) {
      issues.add('暂不支持脚本接口 java.$method');
    }
    if (RegExp(
      r'Packages\.|JavaAdapter|JavaImporter|importClass|importPackage|source\.(?:put|get|login)|bodyJs|webView|evalJS',
    ).hasMatch(executableFields)) {
      issues.add('需要完整 Java / WebView 或跨请求脚本环境');
    }
    if (text(raw['jsLib']).isNotEmpty) issues.add('暂不支持外部 jsLib');
    return RuleSource._(
      Map.unmodifiable(raw),
      format,
      name,
      base,
      type,
      searchUrl,
      exploreUrl,
      search,
      explore,
      info,
      toc,
      content,
      headers,
      List.unmodifiable(issues),
    );
  }

  SourceDefinition definition() => _definition;

  late final SourceDefinition _definition = SourceDefinition(
    id: id,
    name: name,
    contentType: type,
    adapterType: 'json_rule',
    capabilities: [
      'work',
      'chapter',
      if (searchUrl.isNotEmpty) 'search',
      if (exploreUrl.isNotEmpty && rule(explore, 'bookList').isNotEmpty)
        'discover',
    ],
    discoverViews: exploreUrl.isEmpty ? [] : ['all'],
    config: {
      'base_url': baseUrl,
      'cdn_referer': baseUrl,
      'supports_https': !legacyHttp,
      'rule': original,
      'rule_digest': digest,
      'allowed_hosts': [Uri.parse(baseUrl).host],
    },
    version: digest.substring(0, 12),
  );
}

bool publicRuleUrl(Uri uri) {
  final host = uri.host.toLowerCase();
  if (!const {'https', 'http'}.contains(uri.scheme) ||
      !uri.hasAuthority ||
      uri.userInfo.isNotEmpty ||
      host.isEmpty ||
      host == 'localhost' ||
      host.endsWith('.localhost') ||
      host.endsWith('.local') ||
      host.endsWith('.internal') ||
      !host.contains('.') ||
      uri.port != (uri.scheme == 'https' ? 443 : 80)) {
    return false;
  }
  // Literal addresses, alternative numeric notations and IPv6 are not source hostnames.
  return !RegExp(r'^[0-9.]+$|^0x|:|[^a-z0-9.\-]').hasMatch(host);
}
