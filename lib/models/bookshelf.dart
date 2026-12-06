/// 书架与阅读进度模型
library arcshelf.models.bookshelf;

/// 书架项
class Bookmark {
  const Bookmark({
    required this.source,
    required this.workId,
    required this.title,
    this.cover = '',
    this.author = '',
    this.status = '',
    this.lastChapter = '',
    this.lastReadAt,
  });

  factory Bookmark.fromJson(Map<String, dynamic> j) => Bookmark(
    source: j['source'] ?? '',
    workId: j['work_id'] ?? '',
    title: j['title'] ?? '',
    cover: j['cover'] ?? '',
    author: j['author'] ?? '',
    status: j['status'] ?? '',
    lastChapter: j['last_chapter'] ?? '',
    lastReadAt: j['last_read_at'] != null
        ? DateTime.tryParse(j['last_read_at'].toString())
        : null,
  );

  final String source;
  final String workId;
  final String title;
  final String cover;
  final String author;
  final String status;
  final String lastChapter;
  final DateTime? lastReadAt;
}

/// 阅读进度
class ReadingProgress {
  const ReadingProgress({
    required this.source,
    required this.workId,
    required this.chapterId,
    this.pageIndex = 0,
    this.updatedAt,
  });

  factory ReadingProgress.fromJson(Map<String, dynamic> j) => ReadingProgress(
    source: j['source'] ?? '',
    workId: j['work_id'] ?? '',
    chapterId: (j['chapter_id'] ?? '').toString(),
    pageIndex: (j['page_index'] ?? 0) as int,
    updatedAt: j['updated_at'] != null
        ? DateTime.tryParse(j['updated_at'].toString())
        : null,
  );

  final String source;
  final String workId;
  final String chapterId;
  final int pageIndex;
  final DateTime? updatedAt;
}
