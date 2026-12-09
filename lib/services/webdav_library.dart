import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:xml/xml.dart';

import '../core/crawler/base_provider.dart';
import '../core/crawler/crawler_engine.dart';
import '../core/storage/storage_backend.dart';
import '../models/models.dart';
import 'local_book_parser.dart';

extension DavCancellation on CancelToken {
  void throwIfCancellationRequested() {
    if (isCancelled) throw cancelError!;
  }
}

class WebDavConnection {
  WebDavConnection({
    required this.id,
    required this.name,
    required this.address,
    required this.username,
  });
  final String id, name, address, username;
  Uri get base {
    final uri = Uri.parse(address);
    if (uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        uri.pathSegments.any((s) => s == '..' || s == '.'))
      throw const FormatException('请输入完整 HTTPS WebDAV 目录地址，不要在地址中填写密码');
    return uri.replace(path: '${uri.path.replaceAll(RegExp(r'/+$'), '')}/');
  }

  Uri uri(String path) => base.replace(
    pathSegments: [
      ...base.pathSegments.where((s) => s.isNotEmpty),
      ...checkedRelative(path).split('/').where((s) => s.isNotEmpty),
    ],
  );
  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'address': address,
    'username': username,
  };
  factory WebDavConnection.fromJson(Map<String, dynamic> j) => WebDavConnection(
    id: j['id'] as String,
    name: j['name'] as String,
    address: j['address'] as String,
    username: j['username'] as String? ?? '',
  );
}

class DavEntry {
  DavEntry({
    required this.path,
    required this.name,
    required this.directory,
    this.size = 0,
    this.etag = '',
  });
  final String path, name, etag;
  final bool directory;
  final int size;
}

String davError(Object error) {
  if (error is DioException) {
    if (CancelToken.isCancel(error)) return '操作已暂停，可以稍后继续';
    return switch (error.response?.statusCode) {
      401 => '账号或应用密码不正确，请编辑连接',
      403 => '没有此目录的访问权限，请检查网盘授权',
      404 => '目录或文件不存在，请检查连接路径',
      405 => '服务器不支持此操作，书库仍可只读浏览',
      409 => '目标目录不存在，请重新选择备份目录',
      412 => '远端文件已变化，请刷新后重试',
      507 => '网盘空间不足，请释放空间后继续',
      _ =>
        error.type == DioExceptionType.badCertificate
            ? 'HTTPS 证书校验失败，请修复服务器证书'
            : '暂时无法连接网盘，请检查网络后重试',
    };
  }
  if (error is FormatException) return error.message;
  if (error is PlatformException) return error.message ?? '存储授权不可用，请重新选择目录';
  if (error is FileSystemException) return '文件无法读写，请检查目录授权和可用空间';
  if (error is StateError) return error.message;
  return '操作未完成，请重试';
}

List<Map<String, dynamic>> parseDavEntries(Map<String, String> args) {
  final raw = args['xml']!;
  if (raw.contains('<!DOCTYPE') || raw.contains('<!ENTITY'))
    throw const FormatException('服务器返回了不安全的目录数据');
  final base = Uri.parse(args['base']!);
  final request = Uri.parse(args['request']!);
  final rootSegments = base.pathSegments.where((s) => s.isNotEmpty).toList();
  final currentSegments = request.pathSegments
      .where((s) => s.isNotEmpty)
      .toList();
  final rows = <Map<String, dynamic>>[];
  for (final response
      in XmlDocument.parse(raw).descendants
          .whereType<XmlElement>()
          .where((e) => e.name.local == 'response')) {
    final href = response.childElements
        .where((e) => e.name.local == 'href')
        .firstOrNull
        ?.innerText;
    if (href == null) continue;
    final uri = request.resolve(href);
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    if (uri.origin != base.origin ||
        segments.any(
          (s) => s == '.' || s == '..' || s.contains('/') || s.contains('\\'),
        ) ||
        segments.length != currentSegments.length + 1 ||
        segments.length < rootSegments.length ||
        !listEquals(
          segments.take(rootSegments.length).toList(),
          rootSegments,
        ) ||
        !listEquals(
          segments.take(currentSegments.length).toList(),
          currentSegments,
        ))
      continue;
    final good = response.childElements
        .where((e) => e.name.local == 'propstat')
        .where(
          (e) => e.childElements.any(
            (s) =>
                s.name.local == 'status' &&
                RegExp(r'\s200\s').hasMatch(s.innerText),
          ),
        )
        .toList();
    if (good.isEmpty) continue;
    final properties = good
        .expand((e) => e.descendants.whereType<XmlElement>())
        .toList();
    String prop(String name) =>
        properties.where((e) => e.name.local == name).firstOrNull?.innerText ??
        '';
    rows.add({
      'path': segments.skip(rootSegments.length).join('/'),
      'name': segments.last,
      'directory': properties.any((e) => e.name.local == 'collection'),
      'size': int.tryParse(prop('getcontentlength')) ?? 0,
      'etag': prop('getetag'),
    });
  }
  return rows;
}

class WebDavClient {
  WebDavClient(this.connection, this.password, {Dio? dio})
    : dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 15),
              receiveTimeout: const Duration(seconds: 45),
              sendTimeout: const Duration(seconds: 60),
              followRedirects: false,
            ),
          );
  final WebDavConnection connection;
  final String password;
  final Dio dio;
  final cancel = CancelToken();
  Map<String, String> get auth => {
    'Authorization':
        'Basic ${base64Encode(utf8.encode('${connection.username}:$password'))}',
  };
  Future<Response<ResponseBody>> request(
    String method,
    String path, {
    Object? data,
    Map<String, dynamic>? headers,
    Set<int> allowed = const {200, 201, 204, 207},
  }) async {
    return dio.requestUri<ResponseBody>(
      connection.uri(path),
      data: data,
      cancelToken: cancel,
      options: Options(
        method: method,
        headers: {...auth, ...?headers},
        followRedirects: false,
        responseType: ResponseType.stream,
        validateStatus: (s) => allowed.contains(s),
      ),
    );
  }

  Future<String> text(
    String method,
    String path, {
    Object? data,
    Map<String, dynamic>? headers,
    int limit = 32 * 1024 * 1024,
  }) async {
    final response = await request(method, path, data: data, headers: headers);
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.data!.stream) {
      if (bytes.length + chunk.length > limit) {
        throw const FormatException('目录数据过大，请选择更小的子目录');
      }
      bytes.add(chunk);
    }
    return utf8.decode(bytes.takeBytes());
  }

  Future<List<DavEntry>> list(String path) async {
    final xml = await text(
      'PROPFIND',
      path,
      headers: {'Depth': '1', 'Content-Type': 'application/xml; charset=utf-8'},
      data: '<?xml version="1.0"?><d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/><d:getcontentlength/><d:getetag/></d:prop></d:propfind>',
    );
    final rows = await compute(parseDavEntries, {
      'xml': xml,
      'base': connection.base.toString(),
      'request': connection.uri(path).toString(),
    });
    return rows
        .map(
          (r) => DavEntry(
            path: r['path'] as String,
            name: r['name'] as String,
            directory: r['directory'] as bool,
            size: r['size'] as int,
            etag: r['etag'] as String,
          ),
        )
        .toList()
      ..sort(
        (a, b) => a.directory != b.directory
            ? (a.directory ? -1 : 1)
            : naturalBookOrder(a.name, b.name),
      );
  }

  Future<void> mkdir(String path) async {
    final segments = checkedRelative(path).split('/');
    for (var i = 1; i <= segments.length; i++) {
      final response = await request(
        'MKCOL',
        segments.take(i).join('/'),
        allowed: const {200, 201, 204, 405},
      );
      await response.data!.stream.drain<void>();
    }
  }

  Future<File> download(
    String path,
    File file, {
    String? hash,
    int? size,
    void Function(int, int)? progress,
    int maxBytes = 1024 * 1024 * 1024,
  }) async {
    await file.parent.create(recursive: true);
    final partial = File('${file.path}.partial');
    try {
      final response = await request('GET', path, allowed: const {200});
      final expected = int.tryParse(
        response.headers.value('content-length') ?? '',
      );
      var count = 0;
      final sink = partial.openWrite();
      try {
        await for (final chunk in response.data!.stream) {
          cancel.throwIfCancellationRequested();
          count += chunk.length;
          if (count > maxBytes) throw const FormatException('文件超过可处理大小');
          sink.add(chunk);
          progress?.call(count, expected ?? size ?? 0);
        }
      } finally {
        await sink.close();
      }
      if (count == 0 ||
          (expected != null && count != expected) ||
          (size != null && count != size))
        throw const FormatException('文件下载不完整，请重试');
      if (hash != null && await compute(storageFileHash, partial.path) != hash)
        throw const FormatException('文件完整性校验失败，请重试');
      return await partial.rename(file.path);
    } finally {
      if (await partial.exists()) await partial.delete();
    }
  }

  Future<void> upload(String path, File file) async {
    final r = await request(
      'PUT',
      path,
      data: file.openRead(),
      headers: {
        'Content-Length': await file.length(),
        'Content-Type': 'application/octet-stream',
      },
    );
    await r.data!.stream.drain<void>();
  }

  Future<void> putJson(String path, Map<String, dynamic> json) async {
    final r = await request(
      'PUT',
      path,
      data: await compute(jsonEncode, json),
      headers: {'Content-Type': 'application/json; charset=utf-8'},
    );
    await r.data!.stream.drain<void>();
  }

  Future<void> removeBackup(String path) async {
    if (!path.startsWith('ArcShelf-Backup-v1/') || path.split('/').length < 3)
      throw StateError('不能删除原始网盘文件');
    final r = await request('DELETE', path, allowed: const {200, 204, 404});
    await r.data!.stream.drain<void>();
  }
}

class WebDavLibrary extends ChangeNotifier {
  static final instance = WebDavLibrary();
  static const secure = FlutterSecureStorage();
  List<WebDavConnection> connections = [];
  final Map<String, Map<String, dynamic>> books = {};
  final Map<String, Future<Map<String, dynamic>>> _preparing = {};
  final Map<String, Future<File>> _files = {};
  final ValueNotifier<(int, int)?> transfer = ValueNotifier(null);
  late Directory _directory;
  Future<void>? _starting;
  void Function()? onChanged;
  Future<void> start() => _starting ??= _start();
  Future<void> _start() async {
    _directory = Directory(
      p.join((await getApplicationDocumentsDirectory()).path, 'webdav'),
    );
    await _directory.create(recursive: true);
    final f = File(p.join(_directory.path, 'library.json'));
    if (await f.exists()) {
      try {
        final j = jsonDecode(await f.readAsString()) as Map;
        connections = (j['connections'] as List)
            .map(
              (v) => WebDavConnection.fromJson(
                Map<String, dynamic>.from(v as Map),
              ),
            )
            .toList();
        books.addAll(
          (j['books'] as Map).map(
            (k, v) =>
                MapEntry(k as String, Map<String, dynamic>.from(v as Map)),
          ),
        );
      } catch (_) {
        await f.rename(
          '${f.path}.${DateTime.now().microsecondsSinceEpoch}.recovery',
        );
        connections.clear();
        books.clear();
      }
    }
    StorageLocations.instance.remoteFileResolver = file;
    apply();
  }

  void apply() {
    CrawlerEngine.instance.applyWebDavConnections([
      for (final c in connections)
        for (final type in ['comic', 'novel'])
          SourceDefinition(
            id: 'dav_${c.id}_$type',
            name: '${c.name} · ${type == 'novel' ? '小说' : '漫画'}',
            contentType: type,
            adapterType: 'webdav',
            capabilities: const ['search', 'discover', 'work', 'chapter'],
            discoverViews: const ['updates'],
            config: {'connection': c.id},
          ),
    ]);
    onChanged?.call();
    notifyListeners();
  }

  Future<void> save() async {
    final f = File(p.join(_directory.path, 'library.json'));
    final tmp = File('${f.path}.partial');
    await tmp.writeAsString(
      jsonEncode({
        'connections': connections.map((c) => c.toJson()).toList(),
        'books': books,
      }),
      flush: true,
    );
    await tmp.rename(f.path);
    notifyListeners();
  }

  Future<void> add(WebDavConnection connection, String? password) async {
    connection.base;
    if (password != null)
      await secure.write(key: 'dav_${connection.id}', value: password);
    final old = connections.where((c) => c.id == connection.id).firstOrNull;
    if (old != null) connections.remove(old);
    connections.add(connection);
    await save();
    apply();
  }

  Future<void> removeConnection(String id) async {
    connections.removeWhere((c) => c.id == id);
    await save();
    await secure.delete(key: 'dav_$id');
    apply();
  }

  Future<WebDavClient> client(String id) async {
    final connection = connections.firstWhere(
      (c) => c.id == id,
      orElse: () => throw StateError('此 WebDAV 连接尚未配置，请在设置中重新连接'),
    );
    final password = await secure.read(key: 'dav_$id');
    if (password == null) throw StateError('请为此 WebDAV 连接输入应用密码');
    return WebDavClient(connection, password);
  }

  String ref(String connection, String path, [String etag = '']) =>
      'arcshelf-dav:${base64UrlEncode(utf8.encode(jsonEncode([connection, checkedRelative(path), etag])))}';
  Future<File> file(String raw) => _files.putIfAbsent(
    raw,
    () => _file(raw).whenComplete(() {
      _files.remove(raw);
    }),
  );
  Future<File> _file(String raw) async {
    final data =
        jsonDecode(utf8.decode(base64Url.decode(raw.substring(13)))) as List;
    final key = sha256.convert(utf8.encode(raw)).toString();
    final file = File(p.join((await cacheDirectory()).path, key));
    if (await file.exists()) {
      await file.setLastModified(DateTime.now());
      return file;
    }
    var updated = DateTime.fromMillisecondsSinceEpoch(0);
    return (await client(data[0] as String)).download(
      data[1] as String,
      file,
      maxBytes: 512 * 1024 * 1024,
      progress: (received, total) {
        final now = DateTime.now();
        if (_preparing.isNotEmpty &&
            (received == total ||
                now.difference(updated).inMilliseconds >= 200)) {
          updated = now;
          transfer.value = (received, total);
        }
      },
    );
  }

  Future<Directory> cacheDirectory() async =>
      Directory(p.join((await getTemporaryDirectory()).path, 'webdav-books'))
          .create(recursive: true);
  Future<void> clearCache() async {
    if (_preparing.isNotEmpty || _files.isNotEmpty)
      throw StateError('正在读取网盘图书，请稍后清理');
    final dir = await cacheDirectory();
    await dir.delete(recursive: true);
  }

  Future<Work> addBook(String connection, DavEntry entry) async {
    transfer.value = null;
    final id = sha256
        .convert(utf8.encode('$connection\u0000${entry.path}'))
        .toString();
    final previous = books[id];
    if (previous != null &&
        (previous['etag'] != entry.etag || previous['size'] != entry.size)) {
      final stage = Directory(
        p.join((await cacheDirectory()).path, 'parsed-$id'),
      );
      if (await stage.exists()) await stage.delete(recursive: true);
      final old = ref(
        connection,
        entry.path,
        previous['etag'] as String? ?? '',
      );
      final input = File(
        p.join(
          (await cacheDirectory()).path,
          sha256.convert(utf8.encode(old)).toString(),
        ),
      );
      if (await input.exists()) await input.delete();
    }
    books[id] = {
      'connection': connection,
      'path': entry.path,
      'name': entry.name,
      'directory': entry.directory,
      'etag': entry.etag,
      'size': entry.size,
    };
    await save();
    final data = await prepare(id);
    return Work.fromJson(data);
  }

  Future<Map<String, dynamic>> prepare(String id) {
    final pending = _preparing[id];
    if (pending != null) return pending;
    final op = _prepare(id);
    _preparing[id] = op;
    return op.whenComplete(() => _preparing.remove(id));
  }

  Future<Map<String, dynamic>> _prepare(String id) async {
    final book = books[id];
    if (book == null) throw StateError('请重新从网盘添加此书');
    final connection = book['connection'] as String;
    final client = await this.client(connection);
    final title = p.basenameWithoutExtension(book['name'] as String);
    if (book['directory'] == true) {
      final indexed = <Map<String, dynamic>>[];
      final etags = <String, String>{};
      String? cover;
      Future<void> scan(String path, String label, int depth) async {
        if (depth > 12 || indexed.length > 20000)
          throw const FormatException('图书目录层级或章节过多，请选择一本书的目录');
        final entries = await client.list(path);
        for (final e in entries.where((e) => !e.directory)) {
          etags[e.path] = e.etag;
        }
        final coverEntry = entries
            .where(
              (e) =>
                  !e.directory &&
                  RegExp(
                    r'^(cover|封面)\.(jpe?g|png|webp)$',
                    caseSensitive: false,
                  ).hasMatch(e.name),
            )
            .firstOrNull;
        if (coverEntry != null)
          cover ??= ref(connection, coverEntry.path, coverEntry.etag);
        final text = entries
            .where((e) => !e.directory && e.name.toLowerCase().endsWith('.txt'))
            .toList();
        final images = entries
            .where(
              (e) =>
                  !e.directory &&
                  e != coverEntry &&
                  const [
                    '.jpg',
                    '.jpeg',
                    '.png',
                    '.webp',
                    '.gif',
                  ].contains(p.extension(e.name).toLowerCase()),
            )
            .toList();
        final textSegments =
            label.isNotEmpty &&
            text.isNotEmpty &&
            text.every(
              (e) => RegExp(
                r'^(?:\d+|内容|正文|text|content)',
                caseSensitive: false,
              ).hasMatch(e.name),
            );
        if (textSegments)
          indexed.add({
            'id': sha256.convert(utf8.encode(path)).toString(),
            'title': label,
            'paths': text.map((e) => e.path).toList(),
            'type': 'novel',
          });
        else
          for (final e in text) {
            indexed.add({
              'id': sha256.convert(utf8.encode(e.path)).toString(),
              'title': p.basenameWithoutExtension(e.name),
              'paths': [e.path],
              'type': 'novel',
            });
          }
        if (images.isNotEmpty)
          indexed.add({
            'id': sha256.convert(utf8.encode(path)).toString(),
            'title': label.isEmpty ? title : label,
            'paths': images.map((e) => e.path).toList(),
            'type': 'comic',
          });
        for (final folder in entries.where(
          (e) => e.directory && !e.name.startsWith('.'),
        )) {
          final generic = const {
            '内容',
            '正文',
            '图片',
            'text',
            'content',
            'images',
            'pages',
          }.contains(folder.name.toLowerCase());
          await scan(
            folder.path,
            generic && label.isNotEmpty ? label : folder.name,
            depth + 1,
          );
        }
      }

      await scan(book['path'] as String, '', 0);
      if (indexed.isEmpty)
        throw const FormatException('目录中没有支持的正文或漫画图片，请选择一本书的目录');
      if (indexed.map((e) => e['type']).toSet().length != 1)
        throw const FormatException('目录混有小说和漫画，请选择单本书的目录');
      final type = indexed.first['type'] as String;
      for (var i = 0; i < indexed.length; i++) {
        indexed[i]['index'] = i;
      }
      final work = {
        'source': 'dav_${connection}_$type',
        'work_id': id,
        'title': title,
        'cover': cover ?? '',
        'content_type': type,
        'chapters': indexed,
        'chapter_count': indexed.length,
        'catalogue_state': 'complete',
      };
      book['work'] = work;
      book['etags'] = etags;
      await save();
      return work;
    }
    final input = await file(
      ref(connection, book['path'] as String, book['etag'] as String? ?? ''),
    );
    final stage = Directory(
      p.join((await cacheDirectory()).path, 'parsed-$id'),
    );
    final index = File(p.join(stage.path, 'index.json'));
    Map<String, dynamic> parsed;
    if (await index.exists()) {
      parsed = Map<String, dynamic>.from(
        jsonDecode(await index.readAsString()) as Map,
      );
    } else {
      if (await stage.exists()) await stage.delete(recursive: true);
      await stage.create(recursive: true);
      final args = <String, dynamic>{
        'path': input.path,
        'name': book['name'],
        'stage': stage.path,
        'platformToken': RootIsolateToken.instance,
      };
      if (p.extension(book['name'] as String).toLowerCase() == '.txt')
        args['text'] = await const MethodChannel('arcshelf/local_books')
            .invokeMethod<String>('decodeBytes', {
              'bytes': await input.readAsBytes(),
            });
      parsed = await compute(parseLocalBook, args);
      await index.writeAsString(jsonEncode(parsed), flush: true);
    }
    final type = parsed['content_type'] as String;
    final work = {
      ...parsed,
      'source': 'dav_${connection}_$type',
      'work_id': id,
      'chapters': [
        for (final raw in parsed['chapters'] as List)
          {
            ...(raw as Map),
            'archive_id': raw['id'],
            'id': sha256
                .convert(
                  utf8.encode('$id\u0000${raw['index']}\u0000${raw['title']}'),
                )
                .toString(),
          },
      ],
      'cover': await File(p.join(stage.path, 'cover')).exists()
          ? 'file://${p.join(stage.path, 'cover')}'
          : '',
      'catalogue_state': 'complete',
    };
    book['work'] = work;
    book['parsed'] = stage.path;
    book['parsed_id'] = parsed['work_id'];
    await save();
    return work;
  }
}

class WebDavProvider extends BaseProvider {
  WebDavProvider(super.definition);
  WebDavLibrary get library => WebDavLibrary.instance;
  @override
  Future<List<Map<String, dynamic>>> search(
    String query, {
    int page = 1,
  }) async => page > 1
      ? []
      : library.books.values
            .where(
              (b) =>
                  b['connection'] == definition.config['connection'] &&
                  (b['work'] as Map?)?['content_type'] == contentType &&
                  ((b['work'] as Map?)?['title'] ?? '')
                      .toString()
                      .toLowerCase()
                      .contains(query.toLowerCase()),
            )
            .map((b) => Map<String, dynamic>.from(b['work'] as Map))
            .toList();
  @override
  Future<List<Map<String, dynamic>>> discover({
    String view = 'updates',
    int page = 1,
    String? genre,
    String? status,
    String? region,
    String? sort,
  }) => search('', page: page);
  @override
  Future<Map<String, dynamic>> getWork(String workId) async {
    final cached = library.books[workId]?['work'];
    return cached is Map
        ? Map<String, dynamic>.from(cached)
        : library.prepare(workId);
  }

  @override
  Future<Map<String, dynamic>> getChapter(String chapterId) async {
    for (final entry in library.books.entries) {
      final book = entry.value;
      if (book['connection'] != definition.config['connection']) continue;
      final work = book['work'] as Map?;
      var chapter = (work?['chapters'] as List? ?? [])
          .whereType<Map>()
          .where((c) => c['id'] == chapterId)
          .firstOrNull;
      if (chapter == null) continue;
      final files = <String>[];
      if (book['directory'] == true) {
        files.addAll(
          (chapter['paths'] as List).cast<String>().map(
            (path) => library.ref(
              book['connection'] as String,
              path,
              (book['etags'] as Map?)?[path] as String? ?? '',
            ),
          ),
        );
      } else {
        final stage = Directory(
          p.join((await library.cacheDirectory()).path, 'parsed-${entry.key}'),
        );
        if (!await File(p.join(stage.path, 'index.json')).exists()) {
          final refreshed = await library.prepare(entry.key);
          chapter = (refreshed['chapters'] as List)
              .whereType<Map>()
              .where((c) => c['id'] == chapterId)
              .firstOrNull;
          if (chapter == null) throw StateError('图书目录已更新，请返回详情刷新目录');
        }
        final dir = Directory(
          p.join(
            stage.path,
            sha256
                .convert(
                  utf8.encode(chapter['archive_id'] as String? ?? chapterId),
                )
                .toString(),
          ),
        );
        final list =
            await dir.list().where((f) => f is File).cast<File>().toList()
              ..sort((a, b) => a.path.compareTo(b.path));
        files.addAll(list.map((f) => f.path));
      }
      if (contentType == 'novel') {
        final chunks = <String>[];
        var textBytes = 0;
        for (final value in files) {
          final f = value.startsWith('arcshelf-dav:')
              ? await library.file(value)
              : File(value);
          textBytes += await f.length();
          if (textBytes > 32 * 1024 * 1024)
            throw const FormatException('单章正文超过 32 MiB，请拆分文件后重试');
          chunks.add(
            (await const MethodChannel('arcshelf/local_books')
                    .invokeMethod<String>('decodeBytes', {
                      'bytes': await f.readAsBytes(),
                    })) ??
                '',
          );
        }
        return {
          'source': id,
          'chapter_id': chapterId,
          'content_type': 'novel',
          'text': chunks.join('\n\n'),
        };
      }
      return {
        'source': id,
        'chapter_id': chapterId,
        'content_type': 'comic',
        'assets': files.map((f) => {'url': 'file://$f'}).toList(),
      };
    }
    throw StateError('网盘章节不在当前目录中，请刷新图书目录');
  }

  @override
  Future<Uint8List> downloadAsset(
    String url, {
    CancelToken? cancelToken,
    void Function(int, int)? onReceiveProgress,
  }) async {
    cancelToken?.throwIfCancellationRequested();
    if (!url.startsWith('file://')) throw StateError('无效网盘图片引用');
    final path = url.substring(7);
    final file = path.startsWith('arcshelf-dav:')
        ? await library.file(path)
        : File(path);
    cancelToken?.throwIfCancellationRequested();
    final bytes = await file.readAsBytes();
    onReceiveProgress?.call(bytes.length, bytes.length);
    return bytes;
  }
}
