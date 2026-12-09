import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/storage/offline_store.dart';
import '../core/storage/storage_backend.dart';

Future<File?> resolveCoverFile(String value) async {
  final local = OfflineStore.instance.localCoverPath(value);
  if (local != null) return File(local);
  if (value.startsWith('arcshelf-dav:') || value.startsWith('arcshelf-backup:'))
    return StorageLocations.instance.file(value);
  if (!value.startsWith('file://')) return null;
  final path = Uri.parse(value).toFilePath();
  final file = File(path);
  if (!await file.exists()) return null;
  final real = await file.resolveSymbolicLinks();
  final roots = [
    p.join((await getTemporaryDirectory()).path, 'webdav-books'),
    if (OfflineStore.instance.isReady) OfflineStore.instance.rootPath,
    ...StorageLocations.instance.locations
        .where((l) => !l.documentTree)
        .map((l) => l.root),
  ];
  for (final root in roots) {
    if (await Directory(root).exists() &&
        p.isWithin(await Directory(root).resolveSymbolicLinks(), real))
      return file;
  }
  return null;
}
