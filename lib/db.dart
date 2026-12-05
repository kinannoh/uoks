import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'seed.dart';

// ===== SCHEMA-BEGIN =====
const List<String> kSchema = [
  '''
CREATE TABLE IF NOT EXISTS student_data (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  course_num TEXT NOT NULL,
  course_name TEXT,
  student_id TEXT NOT NULL,
  student_name TEXT,
  class_rank TEXT,
  cr REAL,
  sem_reg_crd REAL,
  cum_pass_crd REAL,
  cum_gpa REAL,
  last_major TEXT,
  total_hours REAL
)''',
  'CREATE INDEX IF NOT EXISTS ix_sd_course ON student_data(course_num)',
  'CREATE INDEX IF NOT EXISTS ix_sd_student ON student_data(student_id, course_num)',
  '''
CREATE TABLE IF NOT EXISTS course_requirements (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  course_num TEXT NOT NULL UNIQUE,
  req_type INTEGER NOT NULL CHECK (req_type IN (1,2,3)),
  b1 TEXT, b2 TEXT, b3 TEXT
)''',
  '''
CREATE TABLE IF NOT EXISTS course_shared (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  course_num TEXT NOT NULL UNIQUE,
  course_name TEXT
)''',
  '''
CREATE TABLE IF NOT EXISTS course_data (
  course_num TEXT PRIMARY KEY,
  course_name TEXT,
  total_students INTEGER NOT NULL DEFAULT 0,
  actual_students INTEGER NOT NULL DEFAULT 0
)''',
  '''
CREATE TABLE IF NOT EXISTS course_data_shared (
  course_num TEXT PRIMARY KEY,
  course_name TEXT,
  total_students INTEGER NOT NULL DEFAULT 0,
  actual_students INTEGER NOT NULL DEFAULT 0
)''',
  '''
CREATE TABLE IF NOT EXISTS excel_files (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  file_name TEXT NOT NULL,
  file_path TEXT NOT NULL,
  academic_year TEXT NOT NULL,
  semester TEXT NOT NULL,
  is_active INTEGER NOT NULL DEFAULT 0,
  uploaded_at TEXT NOT NULL DEFAULT (datetime('now','localtime')),
  UNIQUE(file_name, academic_year, semester)
)''',
  '''
CREATE TABLE IF NOT EXISTS course_plan (
  major_key TEXT NOT NULL,
  course_num TEXT NOT NULL,
  semester INTEGER,
  level INTEGER,
  PRIMARY KEY (major_key, course_num)
)''',
  '''
CREATE TABLE IF NOT EXISTS settings (
  k TEXT PRIMARY KEY,
  v TEXT
)''',
];
// ===== SCHEMA-END =====

class AppDb {
  static late Database db;
  static late String dir;
  static late String uploadsDir;
  static late String backupsDir;
  static late String dbPath;
  /// صحيح إن زُرعت المتطلبات الافتراضية في هذا التشغيل (فيُعاد الحساب).
  static bool justSeeded = false;

  static Future<void> init() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final base = await getApplicationSupportDirectory();
    dir = p.join(base.path, 'UOK');
    uploadsDir = p.join(dir, 'uploads');
    backupsDir = p.join(dir, 'backups');
    for (final d in [dir, uploadsDir, backupsDir]) {
      await Directory(d).create(recursive: true);
    }
    dbPath = p.join(dir, 'uok.db');
    await _open();
  }

  /// يزرع متطلبات المقررات من uok.sql مرة واحدة فقط، إن كان الجدول فارغًا.
  static Future<void> _seedOnce() async {
    if (await getSetting('seeded_requirements') != null) return;
    final r = await db.rawQuery('SELECT COUNT(*) AS c FROM course_requirements');
    if (((r.first['c'] as int?) ?? 0) == 0) {
      final b = db.batch();
      for (final row in kSeedRequirements) {
        b.insert('course_requirements', {
          'course_num': row[0],
          'req_type': row[1],
          'b1': row[2],
          'b2': row[3],
          'b3': row[4],
        });
      }
      await b.commit(noResult: true);
      justSeeded = true;
    }
    await setSetting('seeded_requirements', '1');
  }

  /// يزرع خطة اختصاص IT (الفصل والمستوى لكل مقرر) مرة واحدة.
  static Future<void> _seedPlanOnce() async {
    if (await getSetting('seeded_plan_it') != null) return;
    final b = db.batch();
    for (final r in kSeedPlan) {
      b.insert(
        'course_plan',
        {'major_key': 'it', 'course_num': r[0], 'semester': r[1], 'level': r[2]},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await b.commit(noResult: true);
    await setSetting('seeded_plan_it', '1');
  }

  static Future<void> _open() async {
    db = await databaseFactory.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (d, v) async {
          for (final s in kSchema) {
            await d.execute(s);
          }
        },
      ),
    );
    for (final s in kSchema) {
      await db.execute(s); // ترقية هادئة: ينشئ ما ينقص فقط
    }
    await _seedOnce();
    await _seedPlanOnce();
  }

  /// نسخة احتياطية من ملف قاعدة البيانات. تُرجع مسار النسخة.
  static Future<String> backup([String tag = 'manual']) async {
    final stamp = DateTime.now()
        .toIso8601String()
        .replaceAll(':', '-')
        .split('.')
        .first;
    final path = p.join(backupsDir, 'uok_${tag}_$stamp.db');
    await db.rawQuery('PRAGMA wal_checkpoint(FULL)');
    await File(dbPath).copy(path);
    return path;
  }

  /// استرجاع قاعدة البيانات من ملف نسخة احتياطية.
  static Future<void> restore(String path) async {
    await backup('before_restore');
    await db.close();
    await File(path).copy(dbPath);
    await _open();
  }

  static Future<String?> getSetting(String k) async {
    final r = await db.query('settings', where: 'k=?', whereArgs: [k]);
    return r.isEmpty ? null : r.first['v'] as String?;
  }

  static Future<void> setSetting(String k, String v) async {
    await db.insert('settings', {'k': k, 'v': v},
        conflictAlgorithm: ConflictAlgorithm.replace);
  }
}
