import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:html/parser.dart' as html;
import 'package:html/dom.dart' as dom;
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';
import 'package:flutter/services.dart';

import '../core/image_integrity.dart';

const localBookSource = 'local';
const _maxExpanded = 1024 * 1024 * 1024;
const _maxEntry = 32 * 1024 * 1024;

String _segment(String value) => sha256.convert(utf8.encode(value)).toString();

/// Runs in a worker isolate. It writes only into a caller-created staging
/// directory, never extracts archive names directly, and never fetches URLs.
Future<Map<String, dynamic>> parseLocalBook(Map<String, dynamic> args) async {
  final token = args['platformToken'] as RootIsolateToken?;
  if (token != null) BackgroundIsolateBinaryMessenger.ensureInitialized(token);
  if (args['kind'] == 'directory') return _parseDirectory(args);
  final input = File(args['path'] as String);
  final name = args['name'] as String;
  final stage = Directory(args['stage'] as String);
  final length = await input.length();
  if (length < 1 || length > 512 * 1024 * 1024) {
    throw const FormatException('图书大小需在 512 MB 以内');
  }
  final id = (await sha256.bind(input.openRead()).first).toString();
  final title = p.basenameWithoutExtension(name).trim();
  final extension = p.extension(name).toLowerCase();
  if (!{'.txt', '.epub', '.cbz', '.zip'}.contains(extension)) {
    throw const FormatException('请选择 TXT、EPUB、CBZ 或 ZIP 文件');
  }
  final chapters = <Map<String, dynamic>>[];
  var author = '';
  var workTitle = title.isEmpty ? '未命名图书' : title;
  var cover = false;
  var contentType = 'novel';

  void addText(String chapterTitle, String text, String identity) {
    final index = chapters.length;
    final chapterId = _segment(identity);
    final directory = Directory(p.join(stage.path, _segment(chapterId)))
      ..createSync(recursive: true);
    File(p.join(directory.path, 'content.txt'))
        .writeAsStringSync(text, flush: true);
    chapters.add({'id': chapterId, 'title': chapterTitle, 'index': index});
  }

  if (extension == '.txt') {
    if (length > _maxEntry) throw const FormatException('TXT 超过 32 MB，请拆分后导入');
    final text =
        ((args['text'] as String?) ??
                await _decodeLocalText(await input.readAsBytes()))
            .replaceFirst(RegExp('^\uFEFF'), '')
            .replaceAll('\r\n', '\n')
            .replaceAll('\r', '\n');
    if (text.trim().isEmpty || text.contains('\u0000')) {
      throw const FormatException('TXT 为空或编码无法识别');
    }
    final heading = RegExp(
      r'^(?:[ \t]*第[〇零一二三四五六七八九十百千万两\d]+[章节卷回部篇集][^\n]{0,90}|[ \t]*Chapter[ \t]+\d+[^\n]{0,90})[ \t]*$',
      multiLine: true,
      caseSensitive: false,
    );
    final matches = heading.allMatches(text).toList();
    var start = 0;
    var chapterTitle = workTitle;
    for (final match in matches) {
      if (match.start > start &&
          text.substring(start, match.start).trim().isNotEmpty) {
        addText(chapterTitle, text.substring(start, match.start), 'txt:$start');
      }
      start = match.start;
      chapterTitle = match.group(0)!.trim();
    }
    if (text.substring(start).trim().isNotEmpty) {
      addText(chapterTitle, text.substring(start), 'txt:$start');
    }
  } else {
    final stream = InputFileStream(input.path);
    try {
      var total = 0;
      var count = 0;
      final names = <String>{};
      // Inspect the central directory before any decompression, including
      // symlink targets that ZipDecoder would otherwise read eagerly.
      for (final header in ZipDirectory().headers(
        stream,
        verify: true,
        files: false,
      )) {
        final entry = _archivePath(header.filename);
        final mode = (header.externalFileAttributes >> 16) & 0xf000;
        total += header.uncompressedSize;
        if (++count > 20000 ||
            total > _maxExpanded ||
            header.uncompressedSize > _maxEntry ||
            header.uncompressedSize < 0 ||
            !names.add(entry) ||
            mode == 0xa000 ||
            (header.generalPurposeBitFlag & 1) != 0) {
          throw const FormatException('压缩包过大、包含重复路径、链接或加密文件');
        }
      }
      stream.setPosition(0);
      final archive = ZipDecoder().decodeStream(
        stream,
        verify: true,
        throwOnError: true,
      );
      final files = <String, ArchiveFile>{
        for (final file in archive.files)
          if (file.isFile) _archivePath(file.name): file,
      };
      Uint8List read(String path, {int max = _maxEntry}) {
        final file = files[path];
        if (file == null || file.size > max) {
          throw FormatException('书内文件缺失或过大：$path');
        }
        // Streaming write avoids ArchiveFile caching every decompressed image
        // until the entire book has finished importing.
        final buffer = OutputMemoryStream(size: file.size);
        file.writeContent(buffer, freeMemory: true);
        final bytes = buffer.getBytes();
        if (bytes.length != file.size) {
          throw FormatException('书内文件不完整：$path');
        }
        return bytes;
      }

      if (extension == '.epub') {
        if (files.containsKey('META-INF/encryption.xml')) {
          final encryption = utf8.decode(
            read('META-INF/encryption.xml', max: 1024 * 1024),
          );
          // Font obfuscation is harmless; encrypted reading content is not.
          final xml = XmlDocument.parse(encryption);
          final encrypted = xml.descendants.whereType<XmlElement>().where(
            (e) => e.name.local == 'CipherReference',
          );
          if (encrypted.any(
            (e) => !RegExp(
              r'\.(?:otf|ttf|woff2?)$',
              caseSensitive: false,
            ).hasMatch(e.getAttribute('URI') ?? ''),
          )) {
            throw const FormatException('此 EPUB 包含加密正文，无法导入');
          }
        }
        final container = XmlDocument.parse(
          utf8.decode(read('META-INF/container.xml', max: 1024 * 1024)),
        );
        final rootfiles = container.descendants
            .whereType<XmlElement>()
            .where((e) => e.name.local == 'rootfile')
            .toList();
        if (rootfiles.isEmpty) throw const FormatException('EPUB 缺少书籍清单');
        final opfPath = _archivePath(
          rootfiles.first.getAttribute('full-path') ?? '',
        );
        final opf = XmlDocument.parse(
          utf8.decode(read(opfPath, max: 8 * 1024 * 1024)),
        );
        final elements = opf.descendants.whereType<XmlElement>().toList();
        String metadata(String key) =>
            elements
                .where((e) => e.name.local == key)
                .map((e) => e.innerText.trim())
                .where((t) => t.isNotEmpty)
                .firstOrNull ??
            '';
        workTitle = metadata('title').isEmpty ? workTitle : metadata('title');
        author = metadata('creator');
        final manifest = <String, XmlElement>{
          for (final e in elements.where((e) => e.name.local == 'item'))
            e.getAttribute('id') ?? '': e,
        };
        final spine = elements.where((e) => e.name.local == 'itemref').toList();
        if (spine.isEmpty) throw const FormatException('EPUB 缺少阅读顺序');
        final seen = <String>{};
        for (final ref in spine) {
          final item = manifest[ref.getAttribute('idref')];
          if (item == null) throw const FormatException('EPUB 目录引用了缺失章节');
          final media = item.getAttribute('media-type');
          if (!{'application/xhtml+xml', 'text/html'}.contains(media)) {
            throw const FormatException('此 EPUB 包含暂不支持的正文格式');
          }
          final path = _epubPath(opfPath, item.getAttribute('href') ?? '');
          if (!seen.add(path)) continue;
          final document = html.parse(
            utf8.decode(read(path, max: 8 * 1024 * 1024)),
          );
          document
              .querySelectorAll('script, style, noscript')
              .forEach((e) => e.remove());
          final node = document.body ?? document.documentElement;
          if (node == null) throw const FormatException('EPUB 正文无法解析');
          for (final e in node.querySelectorAll('br')) {
            e.replaceWith(html.parseFragment('\n'));
          }
          for (final e in node.querySelectorAll(
            'p, div, h1, h2, h3, h4, li, blockquote, section, article',
          )) {
            e.append(dom.Text('\n'));
          }
          final text = node.text
              .replaceAll('\u00a0', ' ')
              .replaceAll(RegExp(r'\n[ \t]*\n{2,}'), '\n\n')
              .trim();
          if (text.isEmpty) {
            // A cover-only spine page contributes its cover, not an empty chapter.
            if (node.querySelector('img, svg') != null &&
                (path.toLowerCase().contains('cover') ||
                    (ref.getAttribute('idref') ?? '').toLowerCase().contains(
                      'cover',
                    ))) {
              continue;
            }
            if (node.querySelector('img, svg') != null) {
              throw FormatException('此 EPUB 含图片正文，暂不支持该章节：$path');
            }
            throw FormatException('EPUB 含空白章节：$path');
          }
          final heading = document
              .querySelector('h1, h2, h3, title')
              ?.text
              .trim();
          addText(
            heading?.isNotEmpty == true
                ? heading!
                : '第 ${chapters.length + 1} 节',
            text,
            path,
          );
        }
        String? coverId;
        for (final e in elements.where(
          (e) => e.name.local == 'meta' && e.getAttribute('name') == 'cover',
        )) {
          coverId = e.getAttribute('content');
        }
        final coverItem =
            manifest.values
                .where(
                  (e) => (e.getAttribute('properties') ?? '')
                      .split(' ')
                      .contains('cover-image'),
                )
                .firstOrNull ??
            manifest[coverId];
        if (coverItem != null) {
          final bytes = read(
            _epubPath(opfPath, coverItem.getAttribute('href') ?? ''),
          );
          if (_image(bytes)) {
            File(p.join(stage.path, 'cover')).writeAsBytesSync(bytes);
            cover = true;
          }
        }
      } else {
        final result = await _parseCollection(
          files.keys,
          read,
          stage,
          workTitle,
          stripWrapper: true,
          comicOnly: extension == '.cbz',
        );
        chapters.addAll(result.chapters);
        contentType = result.type;
        cover = result.cover;
      }
    } finally {
      stream.closeSync();
    }
  }
  if (chapters.isEmpty || chapters.length > 20000) {
    throw const FormatException('没有可导入的完整章节');
  }
  return {
    'source': localBookSource,
    'work_id': id,
    'title': workTitle,
    'author': author,
    'cover': cover ? 'local://$id/cover' : '',
    'status': '本地文件',
    'content_type': contentType,
    'chapters': chapters,
    'chapter_count': chapters.length,
  };
}

Future<Map<String, dynamic>> _parseDirectory(Map<String, dynamic> args) async {
  final input = Directory(args['path'] as String).absolute;
  final stage = Directory(args['stage'] as String);
  if (FileSystemEntity.typeSync(input.path, followLinks: false) !=
      FileSystemEntityType.directory) {
    throw const FormatException('文件夹导入缓存无效');
  }
  final manifest = File(p.join(input.path, 'manifest.json'));
  if (FileSystemEntity.isLinkSync(manifest.path) ||
      !manifest.existsSync() ||
      manifest.lengthSync() > 8 * 1024 * 1024) {
    throw const FormatException('文件夹清单缺失或过大');
  }
  final entries = (jsonDecode(manifest.readAsStringSync()) as Map)['files'];
  if (entries is! List || entries.isEmpty || entries.length > 20000) {
    throw const FormatException('文件夹没有可读取的完整章节');
  }
  final files = <String, File>{};
  final identities = <String>[];
  final localNames = <String>{};
  var total = 0;
  for (final entry in entries) {
    if (entry is! Map ||
        entry['name'] is! String ||
        entry['file'] is! String ||
        entry['size'] is! int) {
      throw const FormatException('文件夹清单无效');
    }
    final name = _archivePath(entry['name'] as String);
    final localName = entry['file'] as String;
    if (!RegExp(r'^\d{1,5}$').hasMatch(localName) ||
        !localNames.add(localName) ||
        files.containsKey(name)) {
      throw const FormatException('文件夹清单有重复或无效路径');
    }
    final file = File(p.join(input.path, localName));
    final size = entry['size'] as int;
    total += size;
    if (size <= 0 ||
        size > _maxEntry ||
        total > _maxExpanded ||
        FileSystemEntity.typeSync(file.path, followLinks: false) !=
            FileSystemEntityType.file ||
        file.lengthSync() != size) {
      throw FormatException('章节文件缺失、不完整或过大：$name');
    }
    files[name] = file;
  }
  for (final name in files.keys.toList()..sort()) {
    identities.add(
      jsonEncode([
        name,
        (await sha256.bind(files[name]!.openRead()).first).toString(),
      ]),
    );
  }
  // Root-directory renames and provider enumeration order do not reset progress.
  final id = _segment(
    'ARCSHELF-LOCAL-DIRECTORY-V1\u0000${identities.join('\n')}',
  );
  final title = (args['name'] as String).trim();
  final bookTitle = title.isEmpty ? '本地图书' : title;
  final result = await _parseCollection(
    files.keys,
    (name) => files[name]!.readAsBytesSync(),
    stage,
    bookTitle,
  );
  return {
    'source': localBookSource,
    'work_id': id,
    'title': bookTitle,
    'author': '',
    'cover': result.cover ? 'local://$id/cover' : '',
    'status': '本地文件夹',
    'content_type': result.type,
    'chapters': result.chapters,
    'chapter_count': result.chapters.length,
  };
}

Future<String> _decodeLocalText(Uint8List bytes) async {
  String text;
  if (bytes.length >= 2 &&
      ((bytes[0] == 0xff && bytes[1] == 0xfe) ||
          (bytes[0] == 0xfe && bytes[1] == 0xff))) {
    if (bytes.length.isOdd) throw const FormatException('UTF-16 正文不完整');
    final data = ByteData.sublistView(bytes);
    text = String.fromCharCodes([
      for (var i = 2; i < bytes.length; i += 2)
        data.getUint16(i, bytes[0] == 0xff ? Endian.little : Endian.big),
    ]);
  } else {
    try {
      text = utf8.decode(bytes);
    } on FormatException {
      try {
        text = (await const MethodChannel('arcshelf/local_books')
            .invokeMethod<String>('decodeBytes', {'bytes': bytes}))!;
      } catch (_) {
        throw const FormatException('正文章节编码无法识别，请使用 UTF-8、UTF-16 或 GB18030');
      }
    }
  }
  text = text
      .replaceFirst(RegExp('^\uFEFF'), '')
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n');
  if (text.trim().isEmpty || text.contains('\u0000')) {
    throw const FormatException('正文章节为空或包含无效内容');
  }
  return text;
}

class _CollectionResult {
  _CollectionResult(this.type, this.chapters, this.cover);
  final String type;
  final List<Map<String, dynamic>> chapters;
  final bool cover;
}

const _bodyDirectories = {
  'image',
  'images',
  'page',
  'pages',
  'content',
  'contents',
  'text',
  'texts',
  '正文',
  '内容',
  '图片',
  '分页',
};
String _chapterDirectory(String name) {
  var dir = p.posix.dirname(name);
  while (dir != '.' &&
      _bodyDirectories.contains(p.posix.basename(dir).toLowerCase())) {
    dir = p.posix.dirname(dir);
  }
  return dir;
}

Future<_CollectionResult> _parseCollection(
  Iterable<String> paths,
  Uint8List Function(String) read,
  Directory stage,
  String title, {
  bool stripWrapper = false,
  bool comicOnly = false,
}) async {
  final original = <String, String>{};
  final candidates = paths
      .where(
        (name) =>
            !name.split('/').any((s) => s.startsWith('.') || s == '__MACOSX'),
      )
      .toList();
  // A collection is one book. Never silently omit a chapter in another format.
  for (final name in candidates) {
    if (RegExp(
          r'\.(?:epub|cbz|cbr|rar|zip|pdf|html?|xhtml|md|gif|avif|bmp|tiff?)$',
          caseSensitive: false,
        ).hasMatch(name) &&
        !RegExp(
          r'^(?:readme|license|说明)\.',
          caseSensitive: false,
        ).hasMatch(p.posix.basename(name))) {
      throw FormatException('文件夹或压缩包含不支持的章节：$name；请分别导入该文件');
    }
  }
  final readable = candidates
      .where(
        (name) => RegExp(
          r'\.(?:txt|png|jpe?g|webp)$',
          caseSensitive: false,
        ).hasMatch(name),
      )
      .toList();
  String wrapper = '';
  if (stripWrapper && readable.isNotEmpty) {
    final first = readable.first.split('/').first;
    if (readable.every((n) => n.startsWith('$first/')) &&
        !RegExp(
          r'^(?:第.+[章话節节回卷]|chapter\s*\d|\d+$)',
          caseSensitive: false,
        ).hasMatch(first) &&
        !_bodyDirectories.contains(first.toLowerCase())) {
      wrapper = '$first/';
    }
  }
  for (final name in readable) {
    final key = wrapper.isEmpty ? name : name.substring(wrapper.length);
    if (original.containsKey(key)) throw const FormatException('章节路径重复');
    original[key] = name;
  }
  final sorted = original.keys.toList()..sort(naturalBookOrder);
  final texts = sorted
      .where(
        (n) =>
            n.toLowerCase().endsWith('.txt') &&
            !RegExp(
              r'^readme$',
              caseSensitive: false,
            ).hasMatch(p.posix.basenameWithoutExtension(n)),
      )
      .toList();
  final images = sorted
      .where((n) => !n.toLowerCase().endsWith('.txt'))
      .toList();
  final covers = images
      .where(
        (n) =>
            p.posix.dirname(n) == '.' &&
            {
              'cover',
              '封面',
            }.contains(p.posix.basenameWithoutExtension(n).toLowerCase()),
      )
      .toList();
  if (texts.isNotEmpty && images.any((n) => !covers.contains(n))) {
    throw const FormatException('同一本书中同时存在小说正文和漫画分页，请分别导入');
  }
  if (texts.isEmpty && images.isEmpty || comicOnly && images.isEmpty) {
    throw const FormatException('没有可导入的 TXT 章节或 PNG、JPEG、WebP 漫画图片');
  }
  final chapters = <Map<String, dynamic>>[];
  var cover = false;
  void saveCover(String name) {
    final bytes = read(original[name]!);
    if (!_image(bytes)) throw FormatException('封面图片已损坏：$name');
    File(p.join(stage.path, 'cover')).writeAsBytesSync(bytes);
    cover = true;
  }

  if (covers.isNotEmpty) saveCover(covers.first);
  final groups = <String, List<String>>{};
  final groupTitles = <String, String>{};
  for (final name in texts.isEmpty ? images : texts) {
    var key = _chapterDirectory(name);
    if (texts.isNotEmpty) {
      final stem = p.posix.basenameWithoutExtension(name).toLowerCase();
      final isBody =
          _bodyDirectories.contains(stem) ||
          RegExp(r'^(?:(?:part|page|content|text|正文|内容)[ _-]*)?\d+$')
              .hasMatch(stem);
      final separateFile = key == '.' || !isBody;
      final label = separateFile ? p.posix.withoutExtension(name) : key;
      key = '${separateFile ? 'file' : 'directory'}:$label';
      groupTitles[key] = label;
    }
    (groups[key] ??= []).add(name);
  }
  final keys = groups.keys.toList()
    ..sort(
      (a, b) => naturalBookOrder(groupTitles[a] ?? a, groupTitles[b] ?? b),
    );
  for (final key in keys) {
    final names = groups[key]!
      ..sort((a, b) {
        if (covers.contains(a) != covers.contains(b)) {
          return covers.contains(a) ? -1 : 1;
        }
        return naturalBookOrder(a, b);
      });
    final type = texts.isEmpty ? 'comic' : 'novel';
    final chapterId = _segment('$type:$key');
    final directory = Directory(p.join(stage.path, _segment(chapterId)))
      ..createSync(recursive: true);
    if (texts.isNotEmpty) {
      final chunks = <String>[];
      for (final name in names) {
        chunks.add(await _decodeLocalText(read(original[name]!)));
      }
      File(p.join(directory.path, 'content.txt'))
          .writeAsStringSync(chunks.join('\n\n'), flush: true);
    } else {
      for (var i = 0; i < names.length; i++) {
        final bytes = read(original[names[i]]!);
        if (!_image(bytes)) throw FormatException('漫画图片已损坏：${names[i]}');
        File(
          p.join(
            directory.path,
            '${i.toString().padLeft(6, '0')}${p.posix.extension(names[i]).toLowerCase()}',
          ),
        ).writeAsBytesSync(bytes);
        if (!cover) {
          File(p.join(stage.path, 'cover')).writeAsBytesSync(bytes);
          cover = true;
        }
      }
    }
    final label = groupTitles[key] ?? key;
    chapters.add({
      'id': chapterId,
      'title': label == '.' ? title : label.replaceAll('/', ' · '),
      'index': chapters.length,
      if (texts.isEmpty) 'images': names.length,
    });
  }
  if (chapters.isEmpty || chapters.length > 20000) {
    throw const FormatException('没有完整章节');
  }
  return _CollectionResult(texts.isEmpty ? 'comic' : 'novel', chapters, cover);
}

String _archivePath(String value) {
  final path = value.replaceAll('\\', '/');
  if (path.isEmpty ||
      path.startsWith('/') ||
      path.codeUnits.any((c) => c < 0x20 || c == 0x7f) ||
      path.split('/').contains('..') ||
      path.contains(':')) {
    throw const FormatException('压缩包包含不安全路径');
  }
  return p.posix.normalize(path);
}

String _epubPath(String base, String href) {
  final uri = Uri.tryParse(href);
  if (uri == null ||
      uri.hasScheme ||
      uri.hasAuthority ||
      uri.path.startsWith('/')) {
    throw const FormatException('EPUB 包含外部章节引用');
  }
  final path = p.posix.normalize(
    p.posix.join(p.posix.dirname(base), Uri.decodeComponent(uri.path)),
  );
  return _archivePath(path);
}

bool _image(Uint8List data) =>
    data.length >= 64 &&
    ((data[0] == 0x89 &&
            data[1] == 0x50 &&
            data[2] == 0x4e &&
            data[3] == 0x47) ||
        (data[0] == 0xff && data[1] == 0xd8) ||
        (ascii.decode(data.sublist(0, 4), allowInvalid: true) == 'RIFF' &&
            ascii.decode(data.sublist(8, 12), allowInvalid: true) == 'WEBP')) &&
    isKnownImageContainerComplete(data);

int naturalBookOrder(String a, String b) {
  final left = RegExp(r'\d+|\D+')
      .allMatches(_numberedChapter(a))
      .map((e) => e.group(0)!)
      .toList();
  final right = RegExp(r'\d+|\D+')
      .allMatches(_numberedChapter(b))
      .map((e) => e.group(0)!)
      .toList();
  for (var i = 0; i < left.length && i < right.length; i++) {
    final x = BigInt.tryParse(left[i]);
    final y = BigInt.tryParse(right[i]);
    final comparison = x != null && y != null
        ? x.compareTo(y)
        : left[i].compareTo(right[i]);
    if (comparison != 0) return comparison;
  }
  final length = left.length.compareTo(right.length);
  return length == 0 ? a.compareTo(b) : length;
}

String _numberedChapter(String name) => name.toLowerCase().replaceAllMapped(
  RegExp(r'第([〇零一二三四五六七八九十百千万两]+)([章节節话話卷回部篇集])'),
  (m) => '第${_chineseNumber(m[1]!)}${m[2]}',
);

int _chineseNumber(String text) {
  const digits = {
    '〇': 0,
    '零': 0,
    '一': 1,
    '二': 2,
    '两': 2,
    '三': 3,
    '四': 4,
    '五': 5,
    '六': 6,
    '七': 7,
    '八': 8,
    '九': 9,
  };
  if (text.split('').every(digits.containsKey)) {
    return int.parse(text.split('').map((c) => digits[c]).join());
  }
  var result = 0, section = 0, number = 0;
  for (final char in text.split('')) {
    if (digits.containsKey(char)) {
      number = digits[char]!;
    } else if (char == '万') {
      result += (section + number) * 10000;
      section = 0;
      number = 0;
    } else {
      final unit = {'十': 10, '百': 100, '千': 1000}[char]!;
      section += (number == 0 ? 1 : number) * unit;
      number = 0;
    }
  }
  return result + section + number;
}
