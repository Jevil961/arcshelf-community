import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

/// 离线数据库 Schema 与连接管理
///
/// 表结构：
/// - offline_works: 下载的作品元数据
/// - offline_chapters: 下载的章节元数据 + 内容指针
/// - offline_images: 漫画图片文件路径
class OfflineDb {
  OfflineDb._();
  static Database? _db;

  static Future<Database> instance() async {
    if (_db != null) return _db!;
    final dbPath = await getDatabasesPath();
    _db = await openDatabase(
      p.join(dbPath, 'arcshelf_offline.db'),
      version: 1,
      onCreate: (db, v) async {
        await db.execute('''
          CREATE TABLE offline_works (
            source TEXT NOT NULL,
            work_id TEXT NOT NULL,
            title TEXT NOT NULL,
            author TEXT DEFAULT '',
            cover TEXT DEFAULT '',
            status TEXT DEFAULT '',
            description TEXT DEFAULT '',
            tags TEXT DEFAULT '',
            content_type TEXT NOT NULL,
            chapter_count INTEGER DEFAULT 0,
            downloaded_chapters INTEGER DEFAULT 0,
            created_at INTEGER NOT NULL,
            updated_at INTEGER NOT NULL,
            PRIMARY KEY (source, work_id)
          )
        ''');
        await db.execute('''
          CREATE TABLE offline_chapters (
            source TEXT NOT NULL,
            work_id TEXT NOT NULL,
            chapter_id TEXT NOT NULL,
            title TEXT NOT NULL,
            chapter_index INTEGER DEFAULT 0,
            content_type TEXT NOT NULL,
            -- 小说：text_path 指向本地 txt 文件
            -- 漫画：image_dir 指向本地图片目录
            text_path TEXT DEFAULT '',
            image_dir TEXT DEFAULT '',
            image_count INTEGER DEFAULT 0,
            content_text TEXT DEFAULT '',
            downloaded INTEGER DEFAULT 0,
            created_at INTEGER NOT NULL,
            PRIMARY KEY (source, work_id, chapter_id)
          )
        ''');
        await db.execute('''
          CREATE INDEX idx_offline_chapters_work
          ON offline_chapters(source, work_id)
        ''');
      },
    );
    return _db!;
  }
}
