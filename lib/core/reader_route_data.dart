import '../models/models.dart';

/// In-memory navigation handoff. Restored/deep links reload their own catalog.
class ReaderRouteData {
  const ReaderRouteData({required this.work, this.sourceInfo});

  final Work work;
  final SourceInfo? sourceInfo;

  Work? matchingWork(String source, String workId, String chapterId) =>
      work.source == source &&
          work.workId == workId &&
          work.chapters.any((chapter) => chapter.id == chapterId)
      ? work
      : null;
}
