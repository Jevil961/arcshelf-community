import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:arcshelf/services/local_book_parser.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late Directory stage;
  final png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAIAAACQkWg2AAAAIUlEQVR4nGP8z0AaYCJRPcOoBmIAE1GqkMCoBmIAyaEEAEAuAR9UPEsJAAAAAElFTkSuQmCC',
  );
  setUp(() async {
    root = await Directory.systemTemp.createTemp('arcshelf-folder76-');
    stage = await Directory('${root.path}/stage').create();
  });
  tearDown(() => root.delete(recursive: true));
  Future<Map<String, dynamic>> archive(Map<String, List<int>> files) async {
    final zip = Archive();
    for (final entry in files.entries) {
      zip.addFile(ArchiveFile.bytes(entry.key, entry.value));
    }
    final input = await File('${root.path}/book.zip')
        .writeAsBytes(ZipEncoder().encode(zip));
    return parseLocalBook({
      'path': input.path,
      'name': '书名.zip',
      'stage': stage.path,
    });
  }

  Future<Map<String, dynamic>> folder(
    Map<String, List<int>> files, {
    String title = '书名',
    bool reverse = false,
  }) async {
    final input = await Directory('${root.path}/input').create();
    final rows = <Map<String, dynamic>>[];
    var index = 0;
    for (final entry in files.entries) {
      final file = await File('${input.path}/${index++}')
          .writeAsBytes(entry.value);
      rows.add({
        'name': entry.key,
        'file': file.uri.pathSegments.last,
        'size': entry.value.length,
      });
    }
    await File('${input.path}/manifest.json').writeAsString(
      jsonEncode({'files': reverse ? rows.reversed.toList() : rows}),
    );
    return parseLocalBook({
      'path': input.path,
      'name': title,
      'kind': 'directory',
      'stage': stage.path,
    });
  }

  List<Map<String, dynamic>> chapters(Map<String, dynamic> book) =>
      (book['chapters'] as List).cast<Map<String, dynamic>>();
  String text(Map<String, dynamic> chapter) => File(
    '${stage.path}/${sha256.convert(utf8.encode(chapter['id'] as String))}/content.txt',
  ).readAsStringSync();

  test('ZIP text files are independent chapters even with identical internal headings', () async {
    final book = await archive({
      '书名/第十章.txt': utf8.encode('第一章\n只属于十章\n末段十'),
      '书名/第二章.txt': utf8.encode('第一章\n只属于二章\n末段二'),
      '书名/第一章.txt': utf8.encode('第一章\n只属于一章\n末段一'),
    });
    final list = chapters(book);
    expect(book['content_type'], 'novel');
    expect(list.map((c) => c['title']), ['第一章', '第二章', '第十章']);
    expect(list.map((c) => c['id']).toSet().length, 3);
    expect(text(list[1]), '第一章\n只属于二章\n末段二');
    expect(text(list[1]), isNot(contains('末段一')));
  });
  test(
    'book / chapter / content retains chapter boundaries and volume identity',
    () async {
      final book = await folder({
        '卷一/第一章/内容.txt': utf8.encode('卷一开头\n卷一结尾'),
        '卷二/第一章/内容.txt': utf8.encode('卷二开头\n卷二结尾'),
      });
      final list = chapters(book);
      expect(list, hasLength(2));
      expect(list.map((c) => c['title']), ['卷一 · 第一章', '卷二 · 第一章']);
      expect(list[0]['id'], isNot(list[1]['id']));
      expect(text(list[0]), '卷一开头\n卷一结尾');
      expect(text(list[1]), '卷二开头\n卷二结尾');
    },
  );
  test('numbered text parts join only within the same chapter', () async {
    final book = await folder({
      '第1章/内容/10.txt': utf8.encode('尾段'),
      '第1章/内容/2.txt': utf8.encode('首段'),
      '第2章/正文.txt': utf8.encode('另一章'),
    });
    final list = chapters(book);
    expect(list, hasLength(2));
    expect(text(list.first), '首段\n\n尾段');
    expect(text(list.last), '另一章');
  });
  test(
    'root file and same-name chapter directory never overwrite each other',
    () async {
      final book = await folder({
        '第1章.txt': utf8.encode('文件正文'),
        '第1章/内容.txt': utf8.encode('目录正文'),
      });
      final list = chapters(book);
      expect(list, hasLength(2));
      expect(list.map((c) => c['id']).toSet().length, 2);
      expect(list.map(text).toSet(), {'文件正文', '目录正文'});
    },
  );
  test(
    'directory rename and enumeration order preserve work and chapter IDs',
    () async {
      final files = {
        '第二章/内容.txt': utf8.encode('二'),
        '第一章/内容.txt': utf8.encode('一'),
      };
      final first = await folder(files);
      final again = await folder(files, title: '移动后重命名', reverse: true);
      expect(again['work_id'], first['work_id']);
      expect(
        chapters(again).map((c) => c['id']),
        chapters(first).map((c) => c['id']),
      );
      final different = await folder({'第一章/内容.txt': utf8.encode('不同作品')});
      expect(different['work_id'], isNot(first['work_id']));
    },
  );
  test(
    'nested comic content directories keep natural chapter and page order',
    () async {
      final book = await folder({
        '第十话/images/1.png': png,
        '第二话/内容/10.png': png,
        '第二话/内容/2.png': png,
      });
      final list = chapters(book);
      expect(book['content_type'], 'comic');
      expect(list.map((c) => c['title']), ['第二话', '第十话']);
      expect(list.map((c) => c['images']), [2, 1]);
    },
  );
  test(
    'novel cover stays a cover and does not turn the book into a comic',
    () async {
      final book = await folder({
        '封面.jpg': png,
        '第一章.txt': utf8.encode('完整小说'),
      });
      expect(book['content_type'], 'novel');
      expect(book['cover'], startsWith('local://'));
      expect(text(chapters(book).single), '完整小说');
    },
  );
  test('comic root cover remains a readable page', () async {
    final book = await archive({'cover.png': png, '1.png': png});
    expect(chapters(book).single['images'], 2);
  });
  test('mixed formats and unsupported chapters fail instead of silently dropping content', () async {
    await expectLater(
      folder({'第一章.txt': utf8.encode('正文'), '第二章/1.png': png}),
      throwsFormatException,
    );
    await expectLater(
      archive({
        '第一章.txt': utf8.encode('正文'),
        '第二章.html': utf8.encode('<p>不可丢失</p>'),
      }),
      throwsFormatException,
    );
    await expectLater(
      archive({
        '1.png': png,
        '2.gif': [71, 73, 70],
      }),
      throwsFormatException,
    );
  });
  test(
    'a missing or shortened folder member rejects the entire book',
    () async {
      final book = await folder({
        '第一章.txt': utf8.encode('第一章完整内容'),
        '第二章.txt': utf8.encode('第二章完整内容'),
      });
      expect(chapters(book), hasLength(2));
      await File('${root.path}/input/1').writeAsString('少');
      await expectLater(
        parseLocalBook({
          'path': '${root.path}/input',
          'name': '书',
          'kind': 'directory',
          'stage': stage.path,
        }),
        throwsFormatException,
      );
    },
  );
  test('folder manifest aliases and traversal are rejected', () async {
    await folder({'第一章.txt': utf8.encode('内容')});
    final file = File('${root.path}/input/manifest.json');
    final manifest = jsonDecode(await file.readAsString()) as Map;
    final rows = manifest['files'] as List;
    rows.add({...rows.first as Map, 'name': '第二章.txt'});
    await file.writeAsString(jsonEncode(manifest));
    await expectLater(
      parseLocalBook({
        'path': '${root.path}/input',
        'name': '书',
        'kind': 'directory',
        'stage': stage.path,
      }),
      throwsFormatException,
    );
    rows.removeLast();
    (rows.first as Map)['name'] = '../outside.txt';
    await file.writeAsString(jsonEncode(manifest));
    await expectLater(
      parseLocalBook({
        'path': '${root.path}/input',
        'name': '书',
        'kind': 'directory',
        'stage': stage.path,
      }),
      throwsFormatException,
    );
  });
  test('UTF16 chapter files retain all text', () async {
    final data = [
      0xff,
      0xfe,
      for (final unit in '完整正文\n结尾'.codeUnits) ...[unit & 255, unit >> 8],
    ];
    final book = await folder({'第一章/内容.txt': data});
    expect(text(chapters(book).single), '完整正文\n结尾');
  });
}
