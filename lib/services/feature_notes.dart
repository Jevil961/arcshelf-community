import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

/// Host-owned notes survive plugin removal. A unique task prevents duplicate effects.
class FeatureNotes {
  FeatureNotes._();
  static final instance = FeatureNotes._();
  Future<Database>? _opening;
  Future<Database> get database => _opening ??= _open();
  Future<Database> _open() async => openDatabase(
    p.join(await getDatabasesPath(), 'feature_notes_v1.db'),
    version: 1,
    onCreate: (db, _) async {
      await db.execute(
        'CREATE TABLE notes (id INTEGER PRIMARY KEY, task TEXT NOT NULL UNIQUE, title TEXT NOT NULL, text TEXT NOT NULL, context TEXT NOT NULL, plugin TEXT NOT NULL, created INTEGER NOT NULL)',
      );
      await db.execute('CREATE INDEX notes_created ON notes(created DESC)');
    },
  );
  Future<void> add({
    required String task,
    required String title,
    required String text,
    required String plugin,
    required Map<String, dynamic> context,
  }) async {
    await (await database).insert('notes', {
      'task': task,
      'title': title,
      'text': text,
      'context': jsonEncode(context),
      'plugin': plugin,
      'created': DateTime.now().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  Future<List<Map<String, Object?>>> list({
    int offset = 0,
    String query = '',
  }) async => (await database).query(
    'notes',
    where: query.isEmpty ? null : 'instr(title, ?) > 0 OR instr(text, ?) > 0',
    whereArgs: query.isEmpty ? null : [query, query],
    orderBy: 'created DESC, id DESC',
    limit: 50,
    offset: offset,
  );
  Future<void> delete(int id) async =>
      (await database).delete('notes', where: 'id = ?', whereArgs: [id]);
}
