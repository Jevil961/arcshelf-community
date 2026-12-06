import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../core/storage/offline_store.dart';
import '../models/models.dart';
import 'local_book_parser.dart';

class LocalBookImporter {
  LocalBookImporter._() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'importProgress' && busy.value && !_cancelled) {
        final data = Map<Object?, Object?>.from(call.arguments as Map);
        status.value =
            '已读取 ${data['files']} 个文件 · '
            '${((data['bytes'] as num) / (1024 * 1024)).toStringAsFixed(1)} MB';
      }
    });
  }
  static final instance = LocalBookImporter._();
  static const _channel = MethodChannel('arcshelf/local_books');
  final busy = ValueNotifier<bool>(false);
  final status = ValueNotifier<String>('');
  bool _cancelled = false;
  bool _committing = false;
  Isolate? _worker;

  Future<void> cancel() async {
    if (!busy.value || _committing) return;
    _cancelled = true;
    status.value = '正在取消并清理暂存文件';
    _worker?.kill(priority: Isolate.immediate);
    await _channel.invokeMethod<void>('cancel');
  }

  static Future<void> _parseWorker(Map<String, dynamic> message) async {
    final reply = message.remove('reply') as SendPort;
    try {
      final data = await parseLocalBook(message);
      Isolate.exit(reply, {'data': data});
    } catch (e) {
      Isolate.exit(reply, {
        'error': e is FormatException ? e.message : e.toString(),
      });
    }
  }

  Future<Map<String, dynamic>?> _parse(Map<String, dynamic> args) async {
    final responses = ReceivePort();
    final exited = ReceivePort();
    final result = Completer<Map<String, dynamic>?>();
    final closed = Completer<void>();
    // Attach an error listener before a fast worker can fail during spawn.
    unawaited(result.future.then<void>((_) {}, onError: (Object _) {}));
    responses.listen((message) {
      if (result.isCompleted) return;
      if (message is Map && message['data'] is Map) {
        result.complete(Map<String, dynamic>.from(message['data'] as Map));
      } else {
        result.completeError(
          FormatException((message as Map)['error'].toString()),
        );
      }
    });
    exited.listen((_) {
      if (!closed.isCompleted) closed.complete();
      // The final result is posted before the exit notification.
      scheduleMicrotask(() {
        if (!result.isCompleted) {
          if (_cancelled) {
            result.complete(null);
          } else {
            result.completeError(StateError('图书解析意外结束，请重试'));
          }
        }
      });
    });
    try {
      _worker = await Isolate.spawn(_parseWorker, {
        ...args,
        'reply': responses.sendPort,
      }, onExit: exited.sendPort);
      if (_cancelled) _worker!.kill(priority: Isolate.immediate);
      final value = await result.future;
      await closed.future;
      return value;
    } finally {
      // Cleanup must never race a worker still writing into the stage.
      if (_worker != null && !closed.isCompleted) {
        _worker!.kill(priority: Isolate.immediate);
        await closed.future;
      }
      _worker = null;
      responses.close();
      exited.close();
    }
  }

  Future<Work?> pickAndImport({bool directory = false}) async {
    if (busy.value) return null;
    busy.value = true;
    _cancelled = false;
    _committing = false;
    status.value = directory ? '请选择一本书的文件夹' : '请选择图书文件';
    String? path;
    Directory? stage;
    try {
      final picked = await _channel.invokeMapMethod<String, dynamic>(
        directory ? 'pickDirectory' : 'pick',
      );
      if (picked == null) return null;
      path = picked['path'] as String;
      final name = picked['name'] as String;
      if (_cancelled) return null;
      status.value = '正在整理章节与封面';
      final text =
          picked['kind'] != 'directory' &&
              p.extension(name).toLowerCase() == '.txt'
          ? await _channel.invokeMethod<String>('decodeText', {'path': path})
          : null;
      final offline = OfflineStore.instance;
      await offline.init();
      final imports = await Directory(p.join(offline.root.path, '.imports'))
          .create(recursive: true);
      stage = await imports.createTemp('book-');
      final data = await _parse({
        'path': path,
        'name': name,
        'stage': stage.path,
        if (picked['kind'] == 'directory') 'kind': 'directory',
        'platformToken': RootIsolateToken.instance,
        if (text != null) 'text': text,
      });
      if (_cancelled || data == null) return null;
      status.value = '正在保存图书';
      _committing = true;
      return await offline.commitLocalImport(data, stage);
    } catch (_) {
      if (_cancelled) return null;
      rethrow;
    } finally {
      // Both paths belong to this operation; originals are never modified.
      try {
        if (stage != null && await stage.exists()) {
          await stage.delete(recursive: true);
        }
      } catch (_) {
        /* A failed cache cleanup must not hide a committed book. */
      }
      if (path != null) {
        try {
          await _channel.invokeMethod<void>('discard', {'path': path});
        } catch (_) {
          /* cache cleanup can retry later */
        }
      }
      busy.value = false;
      _committing = false;
      status.value = '';
    }
  }
}
