/// The GitHub contents endpoint serves the same public file when raw CDN TLS
/// is unavailable. It never adds credentials or weakens certificate checking.
String? githubPublicFileFallback(String raw) {
  final uri = Uri.tryParse(raw);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host != 'raw.githubusercontent.com' ||
      uri.port != 443 ||
      uri.userInfo.isNotEmpty ||
      uri.query.isNotEmpty ||
      uri.fragment.isNotEmpty) {
    return null;
  }
  final p = uri.pathSegments;
  if (p.length < 4 ||
      p.any(
        (v) =>
            v.isEmpty ||
            v == '.' ||
            v == '..' ||
            v.contains('/') ||
            v.contains('\\'),
      )) {
    return null;
  }
  return Uri(
    scheme: 'https',
    host: 'api.github.com',
    pathSegments: ['repos', p[0], p[1], 'contents', ...p.skip(3)],
    queryParameters: {'ref': p[2]},
  ).toString();
}
