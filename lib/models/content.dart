/// 内容类型枚举与工具函数
library arcshelf.models.content;

/// 内容类型
enum ContentType { comic, novel }

/// 解析内容类型字符串
ContentType parseContentType(Object? s) {
  if (s == 'comic') return ContentType.comic;
  if (s == 'novel') return ContentType.novel;
  return ContentType.comic;
}

Map<String, dynamic> _stringKeyedMap(dynamic value) {
  if (value is! Map) return <String, dynamic>{};
  return <String, dynamic>{
    for (final entry in value.entries) entry.key.toString(): entry.value,
  };
}

List<String> _stringList(dynamic value) {
  if (value is! Iterable) return const <String>[];
  return value
      .where((item) => item != null)
      .map((item) => item.toString())
      .where((item) => item.isNotEmpty)
      .toList(growable: false);
}

List<Map<String, dynamic>> _mapList(dynamic value) {
  if (value is! Iterable) return const <Map<String, dynamic>>[];
  return value.whereType<Map>().map(_stringKeyedMap).toList(growable: false);
}

/// Removes code units that Flutter's text renderer cannot safely consume.
///
/// Source pages are untrusted text. A lone UTF-16 surrogate (or an embedded
/// NUL/control byte) can otherwise make an entire reader subtree fail to
/// render. Valid supplementary characters are preserved as their surrogate
/// pair.
String sanitizeNovelText(String value) {
  if (value.isEmpty) return value;
  final units = <int>[];
  for (var index = 0; index < value.length; index++) {
    final unit = value.codeUnitAt(index);
    if (unit == 0 ||
        (unit < 0x20 && unit != 0x09 && unit != 0x0A && unit != 0x0D)) {
      continue;
    }
    if (unit >= 0xD800 && unit <= 0xDBFF) {
      if (index + 1 < value.length) {
        final next = value.codeUnitAt(index + 1);
        if (next >= 0xDC00 && next <= 0xDFFF) {
          units
            ..add(unit)
            ..add(next);
          index++;
          continue;
        }
      }
      units.add(0xFFFD);
      continue;
    }
    if (unit >= 0xDC00 && unit <= 0xDFFF) {
      units.add(0xFFFD);
      continue;
    }
    units.add(unit);
  }
  return String.fromCharCodes(units);
}

/// 源 / 线路
class SourceInfo {
  const SourceInfo({
    required this.id,
    required this.name,
    required this.contentType,
    required this.status,
    required this.capabilities,
    required this.discoverViews,
    required this.filterOptions,
    required this.isDefault,
    this.adapterType = '',
    this.adapterConfig = const {},
    this.internalId = '',
    this.version = '1.0.0',
    this.minClientVersion = 1,
  });

  factory SourceInfo.fromJson(Map<String, dynamic> j) => SourceInfo(
    id: (j['public_id'] ?? j['id'] ?? '').toString(),
    name: (j['name'] ?? '').toString(),
    contentType: parseContentType(j['content_type']),
    status: (j['status'] ?? 'ready').toString(),
    capabilities: _stringList(j['capabilities']),
    discoverViews: _stringList(j['discover_views']),
    filterOptions: <String, List<String>>{
      for (final entry in _stringKeyedMap(j['filter_options']).entries)
        entry.key: _stringList(entry.value),
    },
    isDefault: j['default'] == true,
    adapterType: (j['adapter_type'] ?? '').toString(),
    adapterConfig: _stringKeyedMap(j['adapter_config']),
    internalId: (j['internal_id'] ?? j['id'] ?? '').toString(),
    version: (j['version'] ?? '1.0.0').toString(),
    minClientVersion: _asInt(j['min_client_version'], fallback: 1),
  );

  /// 从用户安装的插件 SourceDefinition 构造
  factory SourceInfo.fromDefinition(
    String id,
    String name,
    String contentType,
    List<String> capabilities,
    List<String> discoverViews,
    Map<String, List<String>> filterOptions,
    bool isDefault,
    String adapterType,
    Map<String, dynamic> adapterConfig,
  ) => SourceInfo(
    id: id,
    name: name,
    contentType: parseContentType(contentType),
    status: 'ready',
    capabilities: List<String>.unmodifiable(capabilities),
    discoverViews: List<String>.unmodifiable(discoverViews),
    filterOptions: Map<String, List<String>>.unmodifiable(filterOptions),
    isDefault: isDefault,
    adapterType: adapterType,
    adapterConfig: Map<String, dynamic>.unmodifiable(adapterConfig),
    internalId: id,
  );

  final String id;
  final String name;
  final ContentType contentType;
  final String status; // ready | degraded | open | disabled
  final List<String> capabilities;
  final List<String> discoverViews;
  final Map<String, List<String>> filterOptions;
  final bool isDefault;

  /// User-installed adapter: android_plugin or json_rule.
  final String adapterType;
  final Map<String, dynamic> adapterConfig;
  final String internalId;
  final String version;
  final int minClientVersion;

  bool get ready => status == 'ready' || status == 'degraded';
  bool get hasLocalAdapter => adapterType.isNotEmpty;

  String? get availabilityNote =>
      status == 'degraded' ? '来源暂时不稳定，请检查规则或联系插件作者' : null;

  /// 序列化为 JSON（用于缓存服务器下发的源配置）
  Map<String, dynamic> toJson() => {
    'public_id': id,
    'name': name,
    'content_type': contentType == ContentType.comic ? 'comic' : 'novel',
    'status': status,
    'capabilities': capabilities,
    'discover_views': discoverViews,
    'filter_options': filterOptions,
    'default': isDefault,
    'adapter_type': adapterType,
    'adapter_config': adapterConfig,
    'internal_id': internalId,
    'version': version,
    'min_client_version': minClientVersion,
  };
}

/// 章节概要
class ChapterRef {
  const ChapterRef({required this.id, required this.title, this.index = 0});

  factory ChapterRef.fromJson(Map<String, dynamic> j) => ChapterRef(
    id: (j['chapter_id'] ?? j['id'] ?? '').toString(),
    title: sanitizeNovelText((j['title'] ?? '').toString()),
    index: (j['index'] is num) ? (j['index'] as num).toInt() : 0,
  );

  final String id;
  final String title;
  final int index;

  Map<String, dynamic> toJson() => {
    'id': id,
    'chapter_id': id,
    'title': title,
    'index': index,
  };
}

/// 作品
class Work {
  const Work({
    required this.source,
    required this.workId,
    required this.title,
    this.author = '',
    this.cover = '',
    this.status = '',
    this.description = '',
    this.tags = const [],
    this.chapters = const [],
    this.chapterCount = 0,
    this.contentType = ContentType.comic,
    this.contentRating = 'general',
    this.catalogueState = 'unknown',
    this.catalogueNotice = '',
  });

  factory Work.fromJson(Map<String, dynamic> j) {
    final chapters = _mapList(j['chapters'])
        .map(ChapterRef.fromJson)
        .toList(growable: false);
    return Work(
      source: (j['source'] ?? '').toString(),
      workId: (j['work_id'] ?? '').toString(),
      title: sanitizeNovelText((j['title'] ?? '').toString()),
      author: sanitizeNovelText((j['author'] ?? '').toString()),
      cover: (j['cover'] ?? '').toString(),
      status: (j['status'] ?? '').toString(),
      description: sanitizeNovelText((j['description'] ?? '').toString()),
      tags: _stringList(j['tags']),
      chapters: chapters,
      chapterCount: _asInt(j['chapter_count'], fallback: chapters.length),
      contentType: parseContentType(j['content_type']),
      contentRating: (j['content_rating'] ?? 'general').toString(),
      catalogueState: (j['catalogue_state'] ?? 'unknown').toString(),
      catalogueNotice: (j['catalogue_notice'] ?? '').toString(),
    );
  }

  final String source;
  final String workId;
  final String title;
  final String author;
  final String cover;
  final String status;
  final String description;
  final List<String> tags;
  final List<ChapterRef> chapters;
  final int chapterCount;
  final ContentType contentType;
  final String contentRating;
  final String catalogueState;
  final String catalogueNotice;

  Map<String, dynamic> toJson() => {
    'source': source,
    'work_id': workId,
    'title': title,
    'author': author,
    'cover': cover,
    'status': status,
    'description': description,
    'tags': tags,
    // 任务持久化不存全量章节列表正文，只存元数据 + 待下章节另存
    'chapters': const [],
    'chapter_count': chapterCount,
    'content_type': contentType == ContentType.novel ? 'novel' : 'comic',
    'content_rating': contentRating,
    'catalogue_state': catalogueState,
    'catalogue_notice': catalogueNotice,
  };

  /// 不可变复制（用于部分字段更新场景）
  Work copyWith({
    String? source,
    String? workId,
    String? title,
    String? author,
    String? cover,
    String? status,
    String? description,
    List<String>? tags,
    List<ChapterRef>? chapters,
    int? chapterCount,
    ContentType? contentType,
    String? contentRating,
  }) => Work(
    source: source ?? this.source,
    workId: workId ?? this.workId,
    title: title ?? this.title,
    author: author ?? this.author,
    cover: cover ?? this.cover,
    status: status ?? this.status,
    description: description ?? this.description,
    tags: tags ?? this.tags,
    chapters: chapters ?? this.chapters,
    chapterCount: chapterCount ?? this.chapterCount,
    contentType: contentType ?? this.contentType,
    contentRating: contentRating ?? this.contentRating,
    catalogueState: catalogueState,
    catalogueNotice: catalogueNotice,
  );
}

/// 章节内容（漫画图片 / 小说文本）
class ChapterPayload {
  const ChapterPayload({
    required this.source,
    required this.chapterId,
    required this.contentType,
    this.assets = const [],
    this.text = '',
    this.sections = const [],
  });

  factory ChapterPayload.fromJson(Map<String, dynamic> j) => ChapterPayload(
    source: (j['source'] ?? '').toString(),
    chapterId: (j['chapter_id'] ?? '').toString(),
    contentType: parseContentType(j['content_type']),
    assets: _mapList(j['assets'])
        .map(ChapterAsset.fromJson)
        .toList(growable: false),
    text: sanitizeNovelText((j['text'] ?? '').toString()),
    sections: _mapList(j['sections']),
  );

  final String source;
  final String chapterId;
  final ContentType contentType;
  final List<ChapterAsset> assets;
  final String text;
  final List<Map<String, dynamic>> sections;

  List<String> get paragraphs {
    if (text.isEmpty) return const [];
    return sanitizeNovelText(text)
        .split(RegExp(r'\n{1,}'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList(growable: false);
  }
}

class ChapterAsset {
  const ChapterAsset({required this.url, this.fallbacks = const []});

  factory ChapterAsset.fromJson(Map<String, dynamic> j) => ChapterAsset(
    url: (j['url'] ?? '').toString(),
    fallbacks: _stringList(j['fallback_urls']),
  );

  final String url;
  final List<String> fallbacks;
}

int _asInt(dynamic value, {required int fallback}) {
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '') ?? fallback;
}
