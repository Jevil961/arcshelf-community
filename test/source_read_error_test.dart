import 'package:arcshelf/core/source_read_error.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('upstream statuses never incorrectly sell VIP or blame app login', () {
    for (final status in [401, 403, 429]) {
      final message = sourceReadErrorMessage('HTTP $status from source');
      expect(message, isNot(contains('VIP')));
      expect(message, isNot(contains('配额')));
      expect(message, isNot(contains('登录已失效')));
      expect(message, contains('来源'));
    }
  });
  test(
    'a rejected preview explains completeness before generic HTTP failure',
    () {
      final message = sourceReadErrorMessage(
        'PlatformException: HTTP 403: 原站仅提供该章节的 App 预览',
      );
      expect(message, contains('未提供完整章节'));
      expect(message, contains('换一条路线'));
    },
  );
  test('missing images remain distinct from transient connections', () {
    expect(sourceReadErrorMessage('NoSuchKey'), contains('不完整'));
    expect(sourceReadErrorMessage('ConnectionResetError'), contains('连接失败'));
    expect(
      sourceReadErrorMessage('certificate verify failed'),
      contains('安全连接'),
    );
  });
  test('failure text never exposes upstream signed URLs or stack traces', () {
    final message = sourceReadErrorMessage(
      'ValueError: 该章节缺页 https://cdn.example/1.jpg?signature=private',
    );
    expect(message, isNot(contains('private')));
    expect(message, isNot(contains('https://')));
    expect(message, isNot(contains('ValueError')));
  });
  test('numbers inside source identifiers do not imply HTTP status', () {
    expect(sourceReadErrorMessage('bad chapter 1403019'), contains('加载失败'));
  });
}
