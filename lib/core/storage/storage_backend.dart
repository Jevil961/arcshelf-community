import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

String storageId() => List.generate(
  16,
  (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0'),
).join();
Future<String> storageFileHash(String path) async =>
    (await sha256.bind(File(path).openRead()).first).toString();

class StorageWriteCancelled implements Exception {
  const StorageWriteCancelled();
  @override
  String toString() => '下载已取消';
}

String checkedRelative(String path) {
  if (path.isEmpty) return path;
  if (path.startsWith('/') ||
      path.contains('\\') ||
      path.contains('\u0000') ||
      path.split('/').any((s) => s.isEmpty || s == '.' || s == '..')) {
    throw const FormatException('存储路径越界');
  }
  return path;
}

class StorageLocation {
  const StorageLocation({
    required this.id,
    required this.name,
    required this.kind,
    required this.root,
  });
  final String id, name, kind, root;
  bool get documentTree => kind == 'tree';
  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'kind': kind,
    'root': root,
  };
  factory StorageLocation.fromJson(Map<String, dynamic> v) => StorageLocation(
    id: v['id'] as String,
    name: v['name'] as String,
    kind: v['kind'] as String,
    root: v['root'] as String,
  );
}

class StorageRef {
  StorageRef(this.location, String path) : path = checkedRelative(path);
  final String location, path;
  String get encoded =>
      'arcshelf-storage:${base64Url.encode(utf8.encode(jsonEncode([location, path])))}';
  static StorageRef? parse(String value) {
    if (!value.startsWith('arcshelf-storage:')) return null;
    final v =
        jsonDecode(utf8.decode(base64Url.decode(value.substring(17)))) as List;
    return StorageRef(v[0] as String, v[1] as String);
  }
}

abstract class StorageBackend {
  Future<List<Map<String, dynamic>>> list(String path);
  Future<bool> exists(String path);
  Future<File> materialize(String path);
  Future<void> writeFromFile(String path, File file);
  Future<void> delete(String path);
}

class FileStorageBackend implements StorageBackend {
  FileStorageBackend(this.root);
  final String root;
  Future<String> resolve(String relative) async {
    final path = p.join(root, checkedRelative(relative));
    if (relative.isEmpty) return Directory(root).resolveSymbolicLinks();
    if (relative.isNotEmpty &&
        !p.isWithin(p.normalize(root), p.normalize(path)))
      throw StateError('存储路径越界');
    var cursor = File(path).parent;
    while (!await cursor.exists() && cursor.path != cursor.parent.path) {
      cursor = cursor.parent;
    }
    final realRoot = await Directory(root).resolveSymbolicLinks();
    final realParent = await cursor.resolveSymbolicLinks();
    if (realParent != realRoot && !p.isWithin(realRoot, realParent))
      throw StateError('存储目录包含越界链接');
    if (await FileSystemEntity.isLink(path)) throw StateError('不能访问链接文件');
    return path;
  }

  @override
  Future<List<Map<String, dynamic>>> list(String path) async {
    final rows = <Map<String, dynamic>>[];
    await for (final f in Directory(
      await resolve(path),
    ).list(followLinks: false)) {
      if (f is! File && f is! Directory) continue;
      rows.add({
        'name': p.basename(f.path),
        'directory': f is Directory,
        'size': (await f.stat()).size,
      });
    }
    return rows;
  }

  @override
  Future<bool> exists(String path) async =>
      await FileSystemEntity.type(await resolve(path), followLinks: false) !=
      FileSystemEntityType.notFound;
  @override
  Future<File> materialize(String path) async => File(await resolve(path));
  @override
  Future<void> writeFromFile(String path, File file) async {
    final target = File(await resolve(path));
    await target.parent.create(recursive: true);
    final stage = File('${target.path}.partial');
    try {
      await file.openRead().pipe(stage.openWrite());
      await stage.rename(target.path);
    } finally {
      if (await stage.exists()) await stage.delete();
    }
  }

  @override
  Future<void> delete(String path) async {
    if (path.isEmpty) throw StateError('不能删除存储根目录');
    final target = await resolve(path);
    if (await FileSystemEntity.type(target, followLinks: false) ==
        FileSystemEntityType.directory) {
      await Directory(target).delete(recursive: true);
    } else if (await File(target).exists()) {
      await File(target).delete();
    }
  }
}

class DocumentStorageBackend implements StorageBackend {
  DocumentStorageBackend(this.location);
  final StorageLocation location;
  static const channel = MethodChannel('arcshelf/document_storage');
  Future<T?> invoke<T>(String method, String path, [String? file]) =>
      channel.invokeMethod<T>(method, {
        'tree': location.root,
        'path': checkedRelative(path),
        if (file != null) 'file': file,
      });
  @override
  Future<List<Map<String, dynamic>>> list(String path) async =>
      ((await invoke<List<dynamic>>('list', path)) ?? [])
          .map((v) => Map<String, dynamic>.from(v as Map))
          .toList();
  @override
  Future<bool> exists(String path) async =>
      await invoke<bool>('exists', path) ?? false;
  @override
  Future<File> materialize(String path) async {
    final dir = Directory(
      p.join((await getTemporaryDirectory()).path, 'storage-pages'),
    );
    await dir.create(recursive: true);
    final file = File(
      p.join(
        dir.path,
        '${sha256.convert(utf8.encode('${location.id}/$path'))}${p.extension(path)}',
      ),
    );
    if (!await file.exists()) await invoke<num>('readToFile', path, file.path);
    await file.setLastModified(DateTime.now());
    return file;
  }

  @override
  Future<void> writeFromFile(String path, File file) async {
    await invoke<num>('writeFromFile', path, file.path);
  }

  @override
  Future<void> delete(String path) async {
    if (path.isEmpty) throw StateError('不能删除授权目录');
    await invoke<bool>('delete', path);
  }
}

class StorageLocations extends ChangeNotifier {
  static final instance = StorageLocations();
  List<StorageLocation> locations = [];
  String currentId = 'internal';
  bool busy = false, cancelled = false;
  String status = '';
  Future<void>? _starting;
  Future<File> Function(String)? remoteFileResolver;
  Future<File> Function(String)? backupFileResolver;
  StorageLocation get current => locations.firstWhere(
    (l) => l.id == currentId,
    orElse: () => locations.first,
  );
  Future<void> start() => _starting ??= _start();
  Future<void> _start() async {
    final prefs = await SharedPreferences.getInstance();
    final defaultRoot = p.join(
      (await getApplicationDocumentsDirectory()).path,
      'arcshelf_offline',
    );
    locations = [
      StorageLocation(
        id: 'internal',
        name: '应用内存储',
        kind: 'file',
        root: defaultRoot,
      ),
    ];
    final ext = Platform.isAndroid ? await getExternalStorageDirectory() : null;
    if (ext != null)
      locations.add(
        StorageLocation(
          id: 'external',
          name: '外部应用目录',
          kind: 'file',
          root: p.join(ext.path, 'arcshelf_offline'),
        ),
      );
    final raw = prefs.getString('storage_locations_v1');
    if (raw != null)
      locations.addAll(
        (jsonDecode(raw) as List)
            .map(
              (v) =>
                  StorageLocation.fromJson(Map<String, dynamic>.from(v as Map)),
            )
            .where((l) => l.id != 'internal' && l.id != 'external'),
      );
    final legacy = prefs.getString('pref_download_path') ?? '';
    if (legacy.isNotEmpty && !locations.any((l) => l.root == legacy))
      locations.add(
        StorageLocation(
          id: 'legacy',
          name: '原下载目录',
          kind: 'file',
          root: legacy,
        ),
      );
    currentId =
        prefs.getString('storage_current_v1') ??
        (legacy.isEmpty
            ? 'internal'
            : locations.firstWhere((l) => l.root == legacy).id);
    for (final l in locations.where((l) => !l.documentTree)) {
      try {
        await Directory(l.root).create(recursive: true);
      } on FileSystemException {
        if (l.id == 'internal') rethrow;
      }
    }
  }

  StorageBackend backend(String id) {
    final location = locations.firstWhere(
      (l) => l.id == id,
      orElse: () => throw StateError('原存储位置未连接，请重新授权'),
    );
    return location.documentTree
        ? DocumentStorageBackend(location)
        : FileStorageBackend(location.root);
  }

  Future<bool> available(StorageLocation location) async {
    try {
      if (location.documentTree) {
        await DocumentStorageBackend(location)
            .invoke<Map<dynamic, dynamic>>('check', '');
        return true;
      }
      return await Directory(location.root).exists();
    } catch (_) {
      return false;
    }
  }

  Future<StorageLocation?> pick() async {
    final v = await DocumentStorageBackend.channel
        .invokeMapMethod<String, dynamic>('pick');
    if (v == null) return null;
    final uri = v['uri'] as String;
    final old = locations.where((l) => l.root == uri).firstOrNull;
    if (old != null) {
      notifyListeners();
      return old;
    }
    final l = StorageLocation(
      id: storageId(),
      name: '${v['name']} / ArcShelf',
      kind: 'tree',
      root: uri,
    );
    locations.add(l);
    await _save();
    return l;
  }

  Future<void> select(StorageLocation location) async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setString('storage_current_v1', location.id))
      throw StateError('保存位置失败');
    currentId = location.id;
    await prefs.setBool('download_location_confirmed_v1', true);
    notifyListeners();
  }

  Future<void> revoke(StorageLocation location) async {
    if (!location.documentTree || busy) return;
    await DocumentStorageBackend(location).invoke<bool>('revoke', '');
    notifyListeners();
  }

  Future<void> _save() async {
    await (await SharedPreferences.getInstance()).setString(
      'storage_locations_v1',
      jsonEncode(locations.map((l) => l.toJson()).toList()),
    );
  }

  Future<File> file(String encoded) async {
    if (encoded.startsWith('arcshelf-backup:')) {
      if (backupFileResolver == null) throw StateError('备份网盘尚未连接');
      return backupFileResolver!(encoded);
    }
    if (encoded.startsWith('arcshelf-dav:')) {
      if (remoteFileResolver == null) throw StateError('WebDAV 尚未连接');
      return remoteFileResolver!(encoded);
    }
    final ref = StorageRef.parse(encoded);
    return ref == null
        ? File(encoded)
        : backend(ref.location).materialize(ref.path);
  }

  Future<void> trimCache({bool all = false}) async {
    final dir = Directory(
      p.join((await getTemporaryDirectory()).path, 'storage-pages'),
    );
    if (!await dir.exists()) return;
    final files = await dir
        .list()
        .where((f) => f is File)
        .cast<File>()
        .toList();
    final stats = await Future.wait(files.map((f) => f.stat()));
    final indices = List.generate(files.length, (i) => i)
      ..sort((a, b) => stats[a].modified.compareTo(stats[b].modified));
    var total = stats.fold<int>(0, (n, s) => n + s.size);
    for (final i in indices) {
      if (!all && total <= 256 * 1024 * 1024) break;
      if (!all && DateTime.now().difference(stats[i].modified).inMinutes < 10)
        continue;
      await files[i].delete();
      total -= stats[i].size;
    }
  }
}
