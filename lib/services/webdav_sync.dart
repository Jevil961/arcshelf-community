import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/storage/offline_db.dart';
import '../core/storage/offline_store.dart';
import '../core/storage/storage_backend.dart';
import '../core/crawler/base_provider.dart';
import '../core/crawler/crawler_engine.dart';
import '../stores/apk_plugin_store.dart';
import '../stores/json_plugin_store.dart';
import '../models/backup_manifest.dart';
import '../models/models.dart';
import 'reading_progress_cache.dart';
import 'user_data_events.dart';
import 'webdav_library.dart';
import 'content_cache_manager.dart';

Future<String> fileSha256(String path) async =>
    (await sha256.bind(File(path).openRead()).first).toString();
List<int> _encodeState(Map<String, dynamic> value) =>
    utf8.encode(jsonEncode(value));
String _portableCover(String value) {
  if (value.startsWith('file://arcshelf-backup:') ||
      value.startsWith('file://arcshelf-dav:'))
    return value;
  final uri = Uri.tryParse(value);
  if (uri == null ||
      uri.scheme == 'file' ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment)
    return '';
  return value;
}

class BackupProvider extends BaseProvider {
  BackupProvider(super.definition);
  WebDavSync get sync => WebDavSync.instance;
  Iterable<Map<String, dynamic>> get books =>
      sync.cloudBooks.values.where((b) => (b['work'] as Map)['source'] == id);
  @override
  Future<List<Map<String, dynamic>>> search(
    String query, {
    int page = 1,
  }) async => page > 1
      ? []
      : books
            .where(
              (b) => (b['work'] as Map)['title']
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
    final book = books.firstWhere(
      (b) => (b['work'] as Map)['work_id'] == workId,
      orElse: () => throw StateError('备份图书未找到，请同步书目'),
    );
    final chapters =
        (book['chapters'] as List)
            .map((c) => Map<String, dynamic>.from(c as Map))
            .toList()
          ..sort(
            (a, b) => (a['chapter_index'] as int? ?? 0).compareTo(
              b['chapter_index'] as int? ?? 0,
            ),
          );
    return {
      ...Map<String, dynamic>.from(book['work'] as Map),
      if (book['cover'] is Map)
        'cover':
            'file://${sync.blobRef(Map<String, dynamic>.from(book['cover'] as Map))}',
      'chapters': [
        for (final c in chapters)
          {
            'id': c['chapter_id'],
            'title': c['title'],
            'index': c['chapter_index'],
          },
      ],
      'chapter_count': chapters.length,
      'catalogue_state': 'complete',
    };
  }

  @override
  Future<Map<String, dynamic>> getChapter(String chapterId) async {
    for (final book in books) {
      final row = (book['chapters'] as List)
          .whereType<Map>()
          .where((c) => c['chapter_id'] == chapterId)
          .firstOrNull;
      if (row == null) continue;
      final files =
          (row['files'] as List)
              .map((f) => Map<String, dynamic>.from(f as Map))
              .toList()
            ..sort(
              (a, b) => (a['name'] as String).compareTo(b['name'] as String),
            );
      if (row['content_type'] == 'novel') {
        final file = await sync.cachedBlob(sync.blobRef(files.single));
        return {
          'source': id,
          'chapter_id': chapterId,
          'content_type': 'novel',
          'text': await file.readAsString(),
        };
      }
      return {
        'source': id,
        'chapter_id': chapterId,
        'content_type': 'comic',
        'assets': files
            .map((f) => {'url': 'file://${sync.blobRef(f)}'})
            .toList(),
      };
    }
    throw StateError('备份中没有此章节，请刷新目录');
  }

  @override
  Future<Uint8List> downloadAsset(
    String url, {
    CancelToken? cancelToken,
    void Function(int, int)? onReceiveProgress,
  }) async {
    cancelToken?.throwIfCancellationRequested();
    if (!url.startsWith('file://arcshelf-backup:'))
      throw StateError('无效备份图片引用');
    final file = await sync.cachedBlob(url.substring(7));
    cancelToken?.throwIfCancellationRequested();
    final bytes = await file.readAsBytes();
    onReceiveProgress?.call(bytes.length, bytes.length);
    return bytes;
  }
}

class WebDavSync extends ChangeNotifier with WidgetsBindingObserver {
  static final instance = WebDavSync();
  static const channel = MethodChannel('arcshelf/backup_scheduler');
  static const prefix = 'ArcShelf-Backup-v1';
  String? connectionId;
  bool wifiOnly = true, busy = false, waitingWifi = false;
  bool automatic = true;
  String status = '尚未设置自动备份';
  String? error;
  String? warning;
  DateTime? lastSuccess;
  final Map<String, SyncRecord> records = {};
  final Map<String, List<SyncRecord>> conflicts = {};
  final Map<String, Map<String, dynamic>> cloudBooks = {};
  final Map<String, BackupManifest> snapshots = {};
  final Map<String, Map<String, dynamic>> pluginReferences = {};
  final Map<String, Object?> _observed = {};
  final Map<String, Map<String, dynamic>> _hashes = {};
  String? _lastSignature;
  late Directory _directory;
  late String device;
  WebDavClient? _activeClient;
  final Map<String, Future<File>> _blobRequests = {};
  Timer? _timer, _debounce;
  bool _started = false, _foreground = true;
  bool Function()? isReading;
  Future<void> Function()? onApplied;

  Future<void> start({bool background = false}) async {
    if (_started) return;
    _started = true;
    _directory = Directory(
      p.join((await getApplicationDocumentsDirectory()).path, 'sync'),
    );
    await _directory.create(recursive: true);
    final prefs = await SharedPreferences.getInstance();
    device = prefs.getString('sync_device_v1') ?? storageId();
    await prefs.setString('sync_device_v1', device);
    connectionId = prefs.getString('sync_connection_v1');
    wifiOnly = prefs.getBool('sync_wifi_v1') ?? true;
    automatic = prefs.getBool('sync_automatic_v1') ?? true;
    try {
      await _load();
    } catch (_) {
      warning = '本机同步索引暂不可读，原图书与进度仍保留；重新同步可恢复远端索引';
      final broken = File(p.join(_directory.path, 'state.json'));
      if (await broken.exists())
        await broken.rename(
          '${broken.path}.${DateTime.now().microsecondsSinceEpoch}.recovery',
        );
      records.clear();
      _observed.clear();
      cloudBooks.clear();
      conflicts.clear();
    }
    final pending = File(p.join(_directory.path, 'apply-pending.json'));
    if (await pending.exists()) {
      try {
        final saved = (jsonDecode(await pending.readAsString()) as List)
            .map(
              (v) => SyncRecord.fromJson(Map<String, dynamic>.from(v as Map)),
            )
            .toList();
        if (saved.any((r) => !syncPreferenceKey(r.key)))
          throw const FormatException('恢复日志包含无效配置');
        merge(saved);
        await _apply();
      } catch (_) {
        warning = '上次恢复未完成，恢复日志已保留；请重新同步后重试';
      }
    }
    StorageLocations.instance.backupFileResolver = cachedBlob;
    publishCatalogue();
    if (!background) {
      WidgetsBinding.instance.addObserver(this);
      UserDataEvents.changes.addListener(schedule);
      _timer = Timer.periodic(const Duration(minutes: 1), (_) {
        if (_foreground) schedule();
      });
      channel.setMethodCallHandler((call) async {
        if (call.method == 'runSync') {
          await synchronize();
          return error == null;
        }
        if (call.method == 'cancelSync') {
          pause();
          return true;
        }
        return false;
      });
      schedule();
    }
  }

  Future<void> configure(String? id, {bool? onlyWifi, bool? automatic}) async {
    final prefs = await SharedPreferences.getInstance();
    if (id == null)
      await prefs.remove('sync_connection_v1');
    else
      await prefs.setString('sync_connection_v1', id);
    if (onlyWifi != null) await prefs.setBool('sync_wifi_v1', onlyWifi);
    this.automatic = automatic ?? this.automatic;
    await prefs.setBool('sync_automatic_v1', this.automatic);
    if (id != connectionId) {
      cloudBooks.clear();
      snapshots.clear();
      _lastSignature = null;
    }
    connectionId = id;
    wifiOnly = onlyWifi ?? wifiOnly;
    await _save();
    publishCatalogue();
    try {
      await channel.invokeMethod<void>('schedule', {
        'enabled': id != null && this.automatic,
        'wifiOnly': wifiOnly,
      });
    } on MissingPluginException {
      /* Non-Android tests. */
    }
    notifyListeners();
    schedule();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _debounce?.cancel();
    UserDataEvents.changes.removeListener(schedule);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground) schedule();
  }

  void schedule() {
    if (busy && _foreground && isReading?.call() == true) {
      _activeClient?.cancel.cancel('reading-priority');
      return;
    }
    if (connectionId == null || busy || !automatic) return;
    _debounce?.cancel();
    _debounce = Timer(const Duration(seconds: 4), () {
      unawaited(synchronize());
    });
  }

  void pause() {
    _activeClient?.cancel.cancel('user');
    status = '已暂停，下次同步会继续';
    notifyListeners();
  }

  Future<void> _load() async {
    final file = File(p.join(_directory.path, 'state.json'));
    if (!await file.exists()) return;
    final j = jsonDecode(await file.readAsString()) as Map;
    records
      ..clear()
      ..addAll(
        Map.fromEntries(
          (j['records'] as List? ?? [])
              .map(
                (r) => SyncRecord.fromJson(Map<String, dynamic>.from(r as Map)),
              )
              .map((r) => MapEntry(r.key, r)),
        ),
      );
    _observed
      ..clear()
      ..addAll(Map<String, Object?>.from(j['observed'] as Map? ?? {}));
    cloudBooks
      ..clear()
      ..addAll(
        (j['books'] as Map? ?? {}).map(
          (k, v) => MapEntry(k as String, Map<String, dynamic>.from(v as Map)),
        ),
      );
    conflicts
      ..clear()
      ..addAll(
        (j['conflicts'] as Map? ?? {}).map(
          (k, v) => MapEntry(
            k as String,
            (v as List)
                .map(
                  (r) =>
                      SyncRecord.fromJson(Map<String, dynamic>.from(r as Map)),
                )
                .toList(),
          ),
        ),
      );
    lastSuccess = DateTime.tryParse(j['last_success'] as String? ?? '');
    _lastSignature = j['signature'] as String?;
    _hashes
      ..clear()
      ..addAll(
        (j['hashes'] as Map? ?? {}).map(
          (k, v) => MapEntry(k as String, Map<String, dynamic>.from(v as Map)),
        ),
      );
    pluginReferences.addAll(
      (j['plugins'] as Map? ?? {}).map(
        (k, v) => MapEntry(k as String, Map<String, dynamic>.from(v as Map)),
      ),
    );
  }

  Future<void> _save() async {
    final file = File(p.join(_directory.path, 'state.json'));
    final partial = File('${file.path}.partial');
    await partial.writeAsBytes(
      await compute(_encodeState, {
        'records': records.values.map((r) => r.toJson()).toList(),
        'observed': _observed,
        'books': cloudBooks,
        'conflicts': conflicts.map(
          (k, v) => MapEntry(k, v.map((r) => r.toJson()).toList()),
        ),
        'last_success': lastSuccess?.toIso8601String(),
        'signature': _lastSignature,
        'hashes': _hashes,
        'plugins': pluginReferences,
      }),
      flush: true,
    );
    await partial.rename(file.path);
  }

  void publishCatalogue() {
    final groups = <String, Map<String, dynamic>>{};
    for (final book in cloudBooks.values) {
      final work = Map<String, dynamic>.from(book['work'] as Map);
      groups[work['source'] as String] = work;
    }
    CrawlerEngine.instance.applyBackupCatalogue([
      for (final e in groups.entries)
        SourceDefinition(
          id: e.key,
          name: '备份书库',
          contentType: e.value['content_type'] as String,
          adapterType: 'backup',
          capabilities: const ['search', 'discover', 'work', 'chapter'],
          discoverViews: const ['updates'],
        ),
    ]);
  }

  String blobRef(Map<String, dynamic> file) =>
      'arcshelf-backup:${base64UrlEncode(utf8.encode(jsonEncode(file)))}';
  Future<File> cachedBlob(String raw) => _blobRequests.putIfAbsent(
    raw,
    () => _cachedBlob(raw).whenComplete(() {
      _blobRequests.remove(raw);
    }),
  );
  Future<File> _cachedBlob(String raw) async {
    final data = Map<String, dynamic>.from(
      jsonDecode(utf8.decode(base64Url.decode(raw.substring(16)))) as Map,
    );
    final hash = data['sha256'] as String;
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(hash) ||
        data['size'] is! int ||
        (data['size'] as int) < 1)
      throw const FormatException('备份文件引用无效');
    final file = File(
      p.join(
        (await WebDavLibrary.instance.cacheDirectory()).path,
        'backup-$hash',
      ),
    );
    if (await file.exists() &&
        await file.length() == data['size'] &&
        await compute(storageFileHash, file.path) == hash)
      return file;
    if (connectionId == null) throw StateError('请连接备份网盘后重试');
    return (await WebDavLibrary.instance.client(connectionId!)).download(
      '$prefix/objects/${hash.substring(0, 2)}/$hash',
      file,
      hash: hash,
      size: data['size'] as int,
    );
  }

  Future<void> _publish(WebDavClient client) async {
    final id = '${DateTime.now().toUtc().microsecondsSinceEpoch}_$device';
    final library = WebDavLibrary.instance;
    for (final plugin in ApkPluginStore.instance.installed) {
      pluginReferences['apk:${plugin.package}'] = {
        'kind': 'apk',
        'package': plugin.package,
        'version': plugin.versionName,
      };
    }
    for (final plugin in JsonPluginStore.instance.records) {
      final uri = Uri.tryParse(plugin.origin);
      final safe =
          uri != null &&
          uri.scheme == 'https' &&
          uri.userInfo.isEmpty &&
          !uri.hasQuery &&
          !uri.hasFragment;
      pluginReferences['json:${plugin.rule.name}'] = {
        'kind': 'json',
        'name': plugin.rule.name,
        'origin': safe ? uri.toString() : '',
      };
    }
    final manifest = BackupManifest(
      id: id,
      device: device,
      createdAt: DateTime.now(),
      records: [...records.values, ...conflicts.values.expand((v) => v)],
      books: cloudBooks.values.toList(),
      plugins: pluginReferences.values.toList(),
      webdav: {
        'connections': library.connections.map((c) => c.toJson()).toList(),
        'books': library.books.map(
          (key, value) => MapEntry(key, {
            for (final field in [
              'connection',
              'path',
              'name',
              'directory',
              'etag',
              'size',
              'work',
              'etags',
            ])
              if (value.containsKey(field)) field: value[field],
          }),
        ),
      },
    );
    await client.mkdir('$prefix/snapshots');
    await client.putJson('$prefix/snapshots/$id.json', manifest.toJson());
    snapshots[id] = manifest;
    final ordered = snapshots.values.toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    for (final old in ordered.skip(30)) {
      await client.removeBackup('$prefix/snapshots/${old.id}.json');
      snapshots.remove(old.id);
    }
  }

  Future<void> _importWebDav(BackupManifest snapshot) async {
    final library = WebDavLibrary.instance;
    for (final plugin in snapshot.plugins) {
      final key = '${plugin['kind']}:${plugin['package'] ?? plugin['name']}';
      pluginReferences[key] = plugin;
    }
    var changed = false;
    for (final raw in snapshot.webdav['connections'] as List? ?? []) {
      final connection = WebDavConnection.fromJson(
        Map<String, dynamic>.from(raw as Map),
      );
      connection.base;
      if (!RegExp(r'^[a-f0-9]{32}$').hasMatch(connection.id)) continue;
      if (library.connections.any((c) => c.id == connection.id)) continue;
      final matching = library.connections
          .where(
            (c) =>
                c.base == connection.base && c.username == connection.username,
          )
          .firstOrNull;
      final password = matching == null
          ? null
          : await WebDavLibrary.secure.read(key: 'dav_${matching.id}');
      await library.add(connection, password);
      changed = true;
    }
    for (final entry in (snapshot.webdav['books'] as Map? ?? {}).entries) {
      if (library.books.containsKey(entry.key)) continue;
      final book = Map<String, dynamic>.from(entry.value as Map);
      checkedRelative(book['path'] as String);
      library.books[entry.key as String] = book;
      changed = true;
    }
    if (changed) {
      await library.save();
      library.apply();
    }
  }

  Object? _cleanPreference(String key, Object? value) {
    if (value is! String ||
        (!key.startsWith('preview_') && !key.startsWith('reading_progress_')))
      return value;
    final j = jsonDecode(value) as Map;
    const allowed = {
      'source',
      'work_id',
      'title',
      'author',
      'cover',
      'content_type',
      'status',
      'description',
      'chapter_count',
      'last_read_at',
      'chapter_id',
      'page_index',
      'updated_at',
      'id',
    };
    return jsonEncode({
      for (final e in j.entries)
        if (allowed.contains(e.key))
          e.key: e.key == 'cover' && e.value is String
              ? _portableCover(e.value as String)
              : e.value,
    });
  }

  Future<void> _capture() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final keys = {
      ..._observed.keys,
      ...prefs.getKeys().where(syncPreferenceKey),
    };
    for (final key in keys) {
      final present = prefs.containsKey(key);
      final value = present ? _cleanPreference(key, prefs.get(key)) : null;
      if (_observed.containsKey(key) && _observed[key] == value) continue;
      if (!_observed.containsKey(key) && !present) continue;
      final previous = records[key];
      final clock = {...?previous?.clock};
      clock[device] = (clock[device] ?? 0) + 1;
      records[key] = SyncRecord(
        key: key,
        value: value,
        clock: clock,
        deleted: !present,
      );
      _observed[key] = value;
    }
  }

  void merge(Iterable<SyncRecord> remote) {
    for (final incoming in remote) {
      final current = records[incoming.key];
      if (current == null) {
        records[incoming.key] = incoming;
        continue;
      }
      final chosen = SyncRecord.choose(current, incoming);
      if (chosen == null) {
        final options = [current, ...?conflicts[incoming.key], incoming];
        conflicts[incoming.key] = [
          for (var i = 0; i < options.length; i++)
            if (!options.take(i).any((r) => r.same(options[i]))) options[i],
        ];
      } else {
        records[incoming.key] = chosen;
        if ((conflicts[incoming.key] ?? []).every(
          (r) => r.clock.entries.every(
            (e) => (chosen.clock[e.key] ?? 0) >= e.value,
          ),
        ))
          conflicts.remove(incoming.key);
      }
    }
  }

  Future<void> _apply() async {
    final prefs = await SharedPreferences.getInstance();
    final pending = File(p.join(_directory.path, 'apply-pending.json'));
    final staged = File('${pending.path}.partial');
    await staged.writeAsString(
      jsonEncode(
        records.values
            .where((r) => !conflicts.containsKey(r.key))
            .map((r) => r.toJson())
            .toList(),
      ),
      flush: true,
    );
    await staged.rename(pending.path);
    for (final original in records.values.toList()) {
      var record = original;
      if (conflicts.containsKey(record.key)) continue;
      if (!record.deleted &&
          record.key.startsWith('preview_') &&
          record.value is String) {
        final metadata = Map<String, dynamic>.from(
          jsonDecode(record.value as String) as Map,
        );
        final book =
            cloudBooks['${metadata['source']}\u0000${metadata['work_id']}'];
        if (book?['cover'] is Map) {
          metadata['cover'] =
              'file://${blobRef(Map<String, dynamic>.from(book!['cover'] as Map))}';
          record = SyncRecord(
            key: record.key,
            value: jsonEncode(metadata),
            clock: record.clock,
          );
          records[record.key] = record;
        }
      }
      if (isReading?.call() == true &&
          (record.key.startsWith('reading_progress_') ||
              record.key == 'reader_settings' ||
              record.key.startsWith('reader_work_settings_')))
        continue;
      if (_observed[record.key] == record.value &&
          prefs.containsKey(record.key) != record.deleted)
        continue;
      if (!record.deleted &&
          record.key.startsWith('reading_progress_v2_') &&
          record.value is String) {
        final position = Map<String, dynamic>.from(
          jsonDecode(record.value as String) as Map,
        );
        position['updated_at'] = DateTime.now().toIso8601String();
        record = SyncRecord(
          key: record.key,
          value: jsonEncode(position),
          clock: record.clock,
        );
        records[record.key] = record;
      }
      bool written;
      if (record.deleted) {
        written = await prefs.remove(record.key);
      } else if (record.value is String) {
        written = await prefs.setString(record.key, record.value as String);
      } else if (record.value is bool) {
        written = await prefs.setBool(record.key, record.value as bool);
      } else if (record.value is int) {
        written = await prefs.setInt(record.key, record.value as int);
      } else {
        throw const FormatException('备份配置类型不兼容');
      }
      if (!written) throw StateError('同步结果未能保存，请释放存储后重试');
      _observed[record.key] = record.value;
      if (record.key.startsWith('reading_progress_') &&
          record.value is String &&
          !record.deleted) {
        ReadingProgressCache.changes.value = ReadingProgress.fromJson(
          Map<String, dynamic>.from(jsonDecode(record.value as String) as Map),
        );
      }
    }
    await _save();
    await pending.delete();
    await onApplied?.call();
  }

  Future<void> resolve(String key, SyncRecord selected) async {
    final clock = <String, int>{};
    for (final record in conflicts[key] ?? []) {
      for (final e in record.clock.entries) {
        if (e.value > (clock[e.key] ?? 0)) clock[e.key] = e.value;
      }
    }
    clock[device] = (clock[device] ?? 0) + 1;
    records[key] = SyncRecord(
      key: key,
      value: selected.value,
      clock: clock,
      deleted: selected.deleted,
    );
    conflicts.remove(key);
    await _apply();
    await _save();
    notifyListeners();
    schedule();
  }

  Future<void> synchronize({
    bool force = false,
    bool background = false,
  }) async {
    if (busy || connectionId == null) return;
    if (background && !automatic) return;
    if (!force && !background && _foreground && isReading?.call() == true)
      return;
    busy = true;
    error = null;
    warning = null;
    waitingWifi = false;
    notifyListeners();
    RandomAccessFile? lock;
    var acquired = false;
    try {
      lock = await File(p.join(_directory.path, 'sync.lock'))
          .open(mode: FileMode.append);
      await lock.lock(FileLock.exclusive);
      acquired = true;
      await _load();
      await _capture();
      await _save();
      final client = await WebDavLibrary.instance.client(connectionId!);
      _activeClient = client;
      status = '读取网盘版本';
      notifyListeners();
      List<DavEntry> remote = [];
      try {
        remote = await client.list('$prefix/snapshots');
      } on DioException catch (e) {
        if (e.response?.statusCode != 404) rethrow;
      }
      for (final entry in remote.where(
        (e) => !e.directory && e.name.endsWith('.json'),
      )) {
        client.cancel.throwIfCancellationRequested();
        if (!RegExp(r'^[a-zA-Z0-9_-]{1,120}\.json$').hasMatch(entry.name))
          continue;
        final cache = File(p.join(_directory.path, 'manifests', entry.name));
        BackupManifest snapshot;
        try {
          Map<String, dynamic> json;
          if (await cache.exists()) {
            json = Map<String, dynamic>.from(
              jsonDecode(await cache.readAsString()) as Map,
            );
          } else {
            json = Map<String, dynamic>.from(
              jsonDecode(
                await client.text('GET', entry.path, limit: 128 * 1024 * 1024),
              ) as Map,
            );
            await cache.parent.create(recursive: true);
            await cache.writeAsString(jsonEncode(json));
          }
          snapshot = BackupManifest.fromJson(json);
          if (entry.name != '${snapshot.id}.json')
            throw const FormatException('备份名称不匹配');
        } on DioException {
          rethrow;
        } catch (_) {
          warning = '有备份索引无法读取，其余版本和本机数据已保留';
          if (await cache.exists()) await cache.delete();
          continue;
        }
        await _importWebDav(snapshot);
        snapshots[snapshot.id] = snapshot;
        merge(snapshot.records);
        for (final book in snapshot.books) {
          final work = book['work'] as Map;
          final key = '${work['source']}\u0000${work['work_id']}';
          final old = cloudBooks[key];
          final chapters = {
            for (final c in old?['chapters'] as List? ?? [])
              (c as Map)['chapter_id']: c,
            for (final c in book['chapters'] as List)
              (c as Map)['chapter_id']: c,
          };
          cloudBooks[key] = {...book, 'chapters': chapters.values.toList()};
        }
      }
      publishCatalogue();
      await _apply();
      await _save();
      final db = await OfflineDb.instance();
      final keys = records.keys.toList()..sort();
      final signature = sha256
          .convert(
            utf8.encode(
              jsonEncode({
                'connection': connectionId,
                'records': keys.map((k) => records[k]!.toJson()).toList(),
                'conflicts': conflicts.map(
                  (k, v) => MapEntry(k, v.map((r) => r.toJson()).toList()),
                ),
                'works': await db.query(
                  'offline_works',
                  columns: [
                    'source',
                    'work_id',
                    'updated_at',
                    'downloaded_chapters',
                  ],
                  orderBy: 'source, work_id',
                ),
              }),
            ),
          )
          .toString();
      if (signature == _lastSignature && !force && remote.isNotEmpty) {
        status = conflicts.isEmpty ? '已是最新状态' : '${conflicts.length} 个阅读位置待选择';
        return;
      }
      if (wifiOnly && !force) {
        var wifi = false;
        try {
          wifi = await channel.invokeMethod<bool>('unmetered') ?? false;
        } on MissingPluginException {
          wifi = !Platform.isAndroid;
        }
        if (!wifi) {
          await _publish(client);
          waitingWifi = true;
          status = '管理数据已同步，图书备份等待 Wi-Fi';
          return;
        }
      }
      await client.mkdir('$prefix/snapshots');
      await client.mkdir('$prefix/objects');
      final buckets = <String, Set<String>>{};
      Future<Map<String, dynamic>> upload(File file, String name) async {
        client.cancel.throwIfCancellationRequested();
        final path = file.path;
        final stat = await file.stat();
        final cached = _hashes[path];
        final hash =
            cached?['size'] == stat.size &&
                cached?['modified'] == stat.modified.microsecondsSinceEpoch
            ? cached!['sha256'] as String
            : await compute(fileSha256, path);
        _hashes[path] = {
          'size': stat.size,
          'modified': stat.modified.microsecondsSinceEpoch,
          'sha256': hash,
        };
        final bucket = hash.substring(0, 2);
        if (!buckets.containsKey(bucket)) {
          await client.mkdir('$prefix/objects/$bucket');
          buckets[bucket] = (await client.list('$prefix/objects/$bucket'))
              .where((e) => !e.directory)
              .map((e) => e.name)
              .toSet();
        }
        final receipt = '${hash}_${stat.size}.complete';
        if (!buckets[bucket]!.contains(receipt) ||
            !buckets[bucket]!.contains(hash)) {
          await client.upload('$prefix/objects/$bucket/$hash', file);
          final after = await file.stat();
          if (after.size != stat.size || after.modified != stat.modified)
            throw StateError('备份中的文件发生变化，将在下一次重新备份');
          await client.putJson('$prefix/objects/$bucket/$receipt', {
            'sha256': hash,
            'size': stat.size,
          });
          buckets[bucket]!.add(hash);
          buckets[bucket]!.add(receipt);
        }
        return {'name': name, 'sha256': hash, 'size': await file.length()};
      }

      await OfflineStore.instance.init();
      final works = await OfflineStore.instance.listWorks();
      for (var i = 0; i < works.length; i++) {
        final work = works[i];
        status = '备份图书 ${i + 1}/${works.length} · ${work.title}';
        notifyListeners();
        final chapters = <Map<String, dynamic>>[];
        final rows = await db.query(
          'offline_chapters',
          where: 'source = ? AND work_id = ? AND downloaded = 1',
          whereArgs: [work.source, work.workId],
          orderBy: 'chapter_index ASC',
        );
        for (final row in rows) {
          final files = <Map<String, dynamic>>[];
          for (final (name, file) in await OfflineStore.instance.chapterFiles(
            row,
          )) {
            files.add(await upload(file, name));
          }
          chapters.add({
            for (final k in [
              'chapter_id',
              'title',
              'chapter_index',
              'content_type',
              'image_count',
            ])
              k: row[k],
            'files': files,
          });
        }
        final entry = <String, dynamic>{
          'work': {...work.toJson(), 'cover': _portableCover(work.cover)},
          'chapters': chapters,
        };
        final local = OfflineStore.instance.localCoverPath(work.cover);
        final cover = local != null
            ? File(local)
            : work.cover.startsWith('file://')
            ? File(work.cover.substring(7))
            : (await ContentCacheManager.instance.getFileFromCache(work.cover))
                  ?.file;
        if (cover != null && await cover.exists())
          entry['cover'] = await upload(cover, 'cover');
        cloudBooks['${work.source}\u0000${work.workId}'] = entry;
        await _save();
      }
      await _publish(client);
      publishCatalogue();
      _lastSignature = signature;
      lastSuccess = DateTime.now();
      await _save();
      status = conflicts.isEmpty
          ? '同步完成 · ${cloudBooks.length} 部图书已备份'
          : '同步完成 · ${conflicts.length} 个阅读位置待选择';
    } catch (e) {
      if (e is DioException &&
          CancelToken.isCancel(e) &&
          e.error == 'reading-priority') {
        error = null;
        status = '阅读优先，备份将在退出阅读后继续';
      } else {
        error = davError(e);
        status = '同步未完成，本机数据已保留';
      }
    } finally {
      _activeClient = null;
      busy = false;
      try {
        if (acquired) await lock?.unlock();
      } finally {
        await lock?.close();
      }
      notifyListeners();
    }
  }

  Future<void> restoreBook(Map<String, dynamic> book) async {
    if (busy) throw StateError('请先暂停当前同步任务');
    if (connectionId == null) throw StateError('请先连接备份网盘');
    busy = true;
    error = null;
    notifyListeners();
    try {
      final client = await WebDavLibrary.instance.client(connectionId!);
      _activeClient = client;
      var work = Work.fromJson(Map<String, dynamic>.from(book['work'] as Map));
      final offline = OfflineStore.instance;
      await offline.init();
      if (book['cover'] is Map) {
        final cover = await cachedBlob(
          blobRef(Map<String, dynamic>.from(book['cover'] as Map)),
        );
        final directory = (await offline.chapterDirectory(
          work.source,
          work.workId,
          'cover',
        )).parent;
        await directory.create(recursive: true);
        final target = File(p.join(directory.path, 'cover'));
        await cover.copy(target.path);
        work = work.copyWith(cover: 'file://${target.path}');
      }
      await offline.saveWork(work);
      for (final c in book['chapters'] as List) {
        final chapter = Map<String, dynamic>.from(c as Map);
        final ref = ChapterRef(
          id: chapter['chapter_id'] as String,
          title: chapter['title'] as String,
          index: chapter['chapter_index'] as int? ?? 0,
        );
        if (await offline.isChapterDownloaded(work.source, work.workId, ref.id))
          continue;
        status = '恢复 ${work.title} · ${ref.title}';
        notifyListeners();
        final dir = await offline.chapterDirectory(
          work.source,
          work.workId,
          ref.id,
        );
        final partial = Directory('${dir.path}.partial');
        await partial.create(recursive: true);
        try {
          for (final f in chapter['files'] as List) {
            final item = Map<String, dynamic>.from(f as Map);
            final hash = item['sha256'] as String;
            await client.download(
              '$prefix/objects/${hash.substring(0, 2)}/$hash',
              File(p.join(partial.path, item['name'] as String)),
              hash: hash,
              size: item['size'] as int,
            );
          }
          if (work.contentType == ContentType.novel) {
            await offline.saveNovelChapter(
              source: work.source,
              workId: work.workId,
              chapter: ref,
              text: await File(p.join(partial.path, 'content.txt'))
                  .readAsString(),
            );
          } else {
            if (await dir.exists()) await dir.delete(recursive: true);
            await partial.rename(dir.path);
            final images =
                await dir
                      .list()
                      .where((f) => f is File)
                      .map((f) => f.path)
                      .toList()
                  ..sort();
            await offline.saveComicChapter(
              source: work.source,
              workId: work.workId,
              chapter: ref,
              images: images,
            );
          }
        } finally {
          if (await partial.exists()) await partial.delete(recursive: true);
        }
      }
      status = '已恢复 ${work.title}';
      await onApplied?.call();
    } catch (e) {
      error = davError(e);
      rethrow;
    } finally {
      busy = false;
      _activeClient = null;
      notifyListeners();
    }
  }

  Future<void> restoreAll() async {
    for (final book in cloudBooks.values.toList()) {
      await restoreBook(book);
    }
  }

  Future<void> restoreSnapshot(BackupManifest snapshot) async {
    if (busy || isReading?.call() == true) throw StateError('请先退出阅读并暂停同步');
    await _capture();
    await _save();
    final before = File(p.join(_directory.path, 'state.json'));
    await before.copy(
      p.join(
        _directory.path,
        'before-restore-${DateTime.now().microsecondsSinceEpoch}.json',
      ),
    );
    final oldCopies = await _directory
        .list()
        .where(
          (f) => p.basename(f.path).startsWith('before-restore-') && f is File,
        )
        .cast<File>()
        .toList();
    oldCopies.sort((a, b) => b.path.compareTo(a.path));
    for (final old in oldCopies.skip(30)) {
      await old.delete();
    }
    // Give an explicit restoration a new causal version instead of letting an
    // older snapshot silently overwrite newer devices on the next sync.
    for (final old in snapshot.records) {
      final clock = {...?records[old.key]?.clock, ...old.clock};
      for (final e
          in records[old.key]?.clock.entries ?? <MapEntry<String, int>>[]) {
        if (e.value > (clock[e.key] ?? 0)) clock[e.key] = e.value;
      }
      clock[device] = (clock[device] ?? 0) + 1;
      records[old.key] = SyncRecord(
        key: old.key,
        value: old.value,
        clock: clock,
        deleted: old.deleted,
      );
    }
    await _apply();
    await _save();
    notifyListeners();
    schedule();
  }
}
