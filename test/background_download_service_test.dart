import 'package:arcshelf/services/background_download_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('BackgroundDownloadState', () {
    test('serializes visible progress notification fields', () {
      const state = BackgroundDownloadState(
        taskId: 'task-1',
        title: '测试漫画',
        detail: '第 3 章 · 2/10 章 · 1.2 MB/s',
        progress: 42,
        activeCount: 2,
      );

      expect(state.toChannelArguments(), <String, Object>{
        'taskId': 'task-1',
        'title': '测试漫画',
        'detail': '第 3 章 · 2/10 章 · 1.2 MB/s',
        'progress': 42,
        'activeCount': 2,
        'indeterminate': false,
      });
    });

    test('clamps unsafe native notification values', () {
      const state = BackgroundDownloadState(
        taskId: 'task-2',
        title: '小说',
        detail: '准备中',
        progress: 999,
        activeCount: 0,
        indeterminate: true,
      );

      final args = state.toChannelArguments();
      expect(args['progress'], 100);
      expect(args['activeCount'], 1);
      expect(args['indeterminate'], isTrue);
    });
  });
}
