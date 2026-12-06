import 'dart:convert';

import 'package:flutter/services.dart';

/// Pure transformations run in an Android isolated UID with no network or files.
class RuleScript {
  static const channel = MethodChannel('arcshelf/rule_script');
  static Future<dynamic> evaluate(
    String script,
    dynamic result, {
    String baseUrl = '',
    String key = '',
    int page = 1,
  }) async {
    if (script.length > 65536) throw const FormatException('脚本超过 64 KiB');
    final raw = await channel
        .invokeMethod<String>('evaluate', {
          'script': script,
          'result': result is String ? result : jsonEncode(result),
          'baseUrl': baseUrl,
          'key': key,
          'page': page,
        })
        .timeout(const Duration(seconds: 10));
    if (raw == null) throw StateError('脚本未返回结果');
    final response = jsonDecode(raw) as Map;
    if (response['ok'] != true) {
      throw StateError(response['error']?.toString() ?? '规则脚本执行失败');
    }
    return response['value'];
  }
}
