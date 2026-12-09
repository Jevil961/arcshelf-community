/// Describes source failures without exposing upstream URLs or stack traces.
/// Source authentication failures belong to the source, not the reader.
bool pluginHostRejected(String raw) {
  final value = raw.toLowerCase();
  return value.contains('untrusted arcshelf host') ||
      value.contains('host rejected by plugin certificate policy') ||
      raw.contains('此插件使用旧版宿主验证');
}

String sourceReadErrorMessage(String raw) {
  final lower = raw.toLowerCase();
  bool status(int value) => RegExp('(^|[^0-9])$value([^0-9]|\$)').hasMatch(raw);

  if (pluginHostRejected(raw)) return '此插件使用旧版宿主验证，请更新插件后重试';

  if (raw.contains('App 预览') ||
      raw.contains('App专属内容') ||
      raw.contains('订阅预览') ||
      raw.contains('付费预览')) {
    return '原站未提供完整章节，请返回详情换一条路线';
  }
  if (raw.contains('没有可用图片') ||
      raw.contains('图片重复') ||
      raw.contains('缺页') ||
      raw.contains('内容不完整') ||
      raw.contains('未取全') ||
      lower.contains('nosuchkey') ||
      lower.contains('no trusted images')) {
    return '本章图片或正文不完整，请返回详情换一条路线';
  }
  if (status(401) || raw.contains('需要源站登录')) {
    return '该来源要求登录或验证，请返回详情换一条路线';
  }
  if (status(403) ||
      lower.contains('cloudflare') ||
      lower.contains('captcha')) {
    return '该来源拒绝访问或要求验证，请返回详情换一条路线';
  }
  if (status(404) || status(410)) {
    return '原站已无法提供本章内容，请返回详情换一条路线';
  }
  if (status(429)) return '该来源请求过于频繁，请稍后重试';
  if (lower.contains('handshake') || lower.contains('certificate')) {
    return '该来源的安全连接失败，请稍后重试或换一条路线';
  }
  if (lower.contains('timeout') ||
      raw.contains('超时') ||
      lower.contains('socketexception') ||
      lower.contains('connectionreset') ||
      lower.contains('connection reset')) {
    return '该来源暂时连接失败，请检查网络后重试或换一条路线';
  }
  return '章节加载失败，可重试或返回详情切换路线';
}
