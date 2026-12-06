import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:arcshelf/services/local_book_parser.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAIAAACQkWg2AAAAIUlEQVR4nGP8z0AaYCJRPcOoBmIAE1GqkMCoBmIAyaEEAEAuAR9UPEsJAAAAAElFTkSuQmCC',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late Directory stage;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('arcshelf-import75-');
    stage = await Directory('${root.path}/stage').create();
  });
  tearDown(() async {
    await root.delete(recursive: true);
  });

  Future<Map<String, dynamic>> parse(
    String name,
    List<int> data, {
    String? decoded,
  }) async {
    final file = await File('${root.path}/input').writeAsBytes(data);
    return parseLocalBook({
      'path': file.path,
      'name': name,
      'stage': stage.path,
      if (decoded != null) 'text': decoded,
    });
  }

  String textOf(Map<String, dynamic> chapter) => File(
    '${stage.path}/${sha256.convert(utf8.encode(chapter['id'] as String))}/content.txt',
  ).readAsStringSync();
  List<int> zip(Map<String, List<int>> files) {
    final archive = Archive();
    for (final file in files.entries) {
      archive.addFile(ArchiveFile.bytes(file.key, file.value));
    }
    return ZipEncoder().encode(archive);
  }

  Map<String, List<int>> epub({bool missing = false}) => {
    'mimetype': utf8.encode('application/epub+zip'),
    'META-INF/container.xml': utf8.encode(
      '<container><rootfiles><rootfile full-path="OPS/book.opf"/></rootfiles></container>',
    ),
    'OPS/book.opf': utf8.encode(
      '<package xmlns:dc="http://purl.org/dc/elements/1.1/"><metadata><dc:title>测试故事</dc:title><dc:creator>本地作者</dc:creator></metadata><manifest><item id="a" href="chapter10.xhtml" media-type="application/xhtml+xml"/><item id="b" href="chapter2.xhtml#top" media-type="application/xhtml+xml"/></manifest><spine><itemref idref="a"/><itemref idref="b"/></spine></package>',
    ),
    'OPS/chapter10.xhtml': utf8.encode(
      '<html><head><title>开篇</title><style>隐藏样式</style></head><body><h1>第一节</h1><p>完整第一段<br/>第二行</p><p>最后一段</p><script>不可执行()</script></body></html>',
    ),
    if (!missing)
      'OPS/chapter2.xhtml': utf8.encode(
        '<html><body><h1>第二节</h1><p>完整结尾</p></body></html>',
      ),
  };

  test(
    'TXT preserves every paragraph and creates stable chapter IDs',
    () async {
      const original = '序言\r\n这是序言\r\n第一章 开始\r\n完整正文一\r\n第2章 继续\r\n完整正文二\r\n结尾';
      final result = await parse('我的小说.txt', utf8.encode(original));
      final chapters = (result['chapters'] as List)
          .cast<Map<String, dynamic>>();
      expect(chapters.map((c) => c['title']), ['我的小说', '第一章 开始', '第2章 继续']);
      expect(chapters.map(textOf).join(), original.replaceAll('\r\n', '\n'));
      final again = await parse('重命名.txt', utf8.encode(original));
      expect(again['work_id'], result['work_id']);
      expect(
        (again['chapters'] as List).map((c) => c['id']),
        chapters.map((c) => c['id']),
      );
    },
  );
  test(
    'UTF16/GB18030 native-decoded text retains original file identity',
    () async {
      final data = [0xff, 0xfe, 1, 0];
      final result = await parse('编码.txt', data, decoded: '第一章\n完整正文');
      expect(result['work_id'], sha256.convert(data).toString());
      expect(textOf((result['chapters'] as List).first), contains('完整正文'));
    },
  );
  test('empty and binary text files are rejected', () async {
    await expectLater(
      parse('空.txt', utf8.encode('  \n')),
      throwsFormatException,
    );
    await expectLater(parse('二进制.txt', [0, 1, 0, 1]), throwsFormatException);
  });
  test(
    'EPUB follows spine instead of filename order and keeps paragraphs',
    () async {
      final result = await parse('书.epub', zip(epub()));
      final chapters = (result['chapters'] as List)
          .cast<Map<String, dynamic>>();
      expect(result['title'], '测试故事');
      expect(result['author'], '本地作者');
      expect(chapters.map((c) => c['title']), ['开篇', '第二节']);
      expect(textOf(chapters.first), contains('完整第一段\n第二行'));
      expect(textOf(chapters.first), contains('最后一段'));
      expect(textOf(chapters.first), isNot(contains('不可执行')));
      expect(textOf(chapters.last), contains('完整结尾'));
    },
  );
  test('missing EPUB continuation rejects the whole import', () async {
    await expectLater(
      parse('残缺.epub', zip(epub(missing: true))),
      throwsFormatException,
    );
  });
  test('EPUB refuses remote chapters without making a request', () async {
    final files = epub();
    files['OPS/book.opf'] = utf8.encode(
      utf8
          .decode(files['OPS/book.opf']!)
          .replaceFirst('chapter10.xhtml', 'https://example.com/body'),
    );
    await expectLater(parse('外链.epub', zip(files)), throwsFormatException);
  });
  test(
    'CBZ preserves natural chapter and page order with a local cover',
    () async {
      final result = await parse(
        '漫画.cbz',
        zip({'第10话/10.png': _png, '第2话/10.png': _png, '第2话/2.png': _png}),
      );
      final chapters = (result['chapters'] as List)
          .cast<Map<String, dynamic>>();
      expect(chapters.map((c) => c['title']), ['第2话', '第10话']);
      expect(chapters.map((c) => c['images']), [2, 1]);
      expect(result['cover'], startsWith('local://'));
      expect(File('${stage.path}/cover').readAsBytesSync(), _png);
    },
  );
  for (final name in ['../escape.png', 'C:/escape.png', '/escape.png']) {
    test('archive traversal is rejected: $name', () async {
      await expectLater(
        parse('危险.zip', zip({name: _png})),
        throwsFormatException,
      );
      expect(File('${root.path}/escape.png').existsSync(), false);
    });
  }
  test('symlink entries are rejected before decompression', () async {
    final archive = Archive()
      ..addFile(ArchiveFile.symlink('link', '../target'))
      ..addFile(ArchiveFile.bytes('page.png', _png));
    await expectLater(
      parse('link.zip', ZipEncoder().encode(archive)),
      throwsFormatException,
    );
  });
  test('broken image does not register a partial comic', () async {
    await expectLater(
      parse(
        '坏图.zip',
        zip({'1.png': _png, '2.png': utf8.encode('not an image')}),
      ),
      throwsFormatException,
    );
  });
  test(
    'CRC corruption is rejected rather than yielding truncated content',
    () async {
      final data = zip({'1.png': _png});
      data[14] ^= 255;
      for (var i = 0; i + 20 < data.length; i++) {
        if (data[i] == 0x50 &&
            data[i + 1] == 0x4b &&
            data[i + 2] == 1 &&
            data[i + 3] == 2) {
          data[i + 16] ^= 255;
          break;
        }
      }
      await expectLater(
        parse('损坏.zip', data),
        throwsA(isA<ArchiveException>()),
      );
    },
  );
  test('an archive with no readable pages is not accepted as a book', () async {
    await expectLater(
      parse('空.zip', zip({'readme.txt': utf8.encode('not a comic')})),
      throwsFormatException,
    );
  });
}
