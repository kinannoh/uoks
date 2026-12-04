import 'dart:io';

import 'package:excel/excel.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'db.dart';
import 'logic.dart';

/// عناوين أعمدة Excel (بعد التوحيد) -> عمود القاعدة
const Map<String, String> kHeaderMap = {
  'course num': 'course_num',
  'المساق': 'course_name',
  'id': 'student_id',
  'الاسم': 'student_name',
  'class rank': 'class_rank',
  'cr': 'cr',
  'sem reg crd': 'sem_reg_crd',
  'cum pass crd': 'cum_pass_crd',
  'cum gpa': 'cum_gpa',
  'last major': 'last_major',
};

String _norm(String s) =>
    s.trim().toLowerCase().replaceAll('_', ' ').replaceAll(RegExp(r'\s+'), ' ');

String _cell(Data? c) {
  final v = c?.value;
  if (v == null) return '';
  if (v is IntCellValue) return v.value.toString();
  if (v is DoubleCellValue) {
    final d = v.value;
    return d == d.truncateToDouble() ? d.toInt().toString() : d.toString();
  }
  return _spanText((v as dynamic).value).trim();
}

/// يستخرج النص من String أو من TextSpan الخاص بمكتبة excel (نص + أبناء).
String _spanText(dynamic t) {
  if (t == null) return '';
  if (t is String) return t;
  try {
    final dynamic own = t.text;
    final dynamic kids = t.children;
    var out = own is String ? own : '';
    if (kids is List) {
      for (final k in kids) {
        out += _spanText(k);
      }
    }
    return out;
  } catch (_) {
    return t.toString();
  }
}

class ImportResult {
  final int rows;
  final String major;
  ImportResult(this.rows, this.major);
}

class Importer {
  /// يقرأ ملف Excel ويعيد الصفوف جاهزة للإدراج. يرمي رسالة عربية عند أي خلل.
  static List<Map<String, Object?>> parse(String path) {
    final bytes = File(path).readAsBytesSync();
    final Excel book;
    try {
      book = Excel.decodeBytes(bytes);
    } catch (_) {
      throw 'تعذّر فتح الملف. تأكد أنه بصيغة xlsx سليمة.';
    }
    if (book.tables.isEmpty) throw 'الملف لا يحتوي أي ورقة.';
    final sheet = book.tables.values.first; // أول ورقة بغض النظر عن اسمها
    final rows = sheet.rows;
    if (rows.length < 2) throw 'الملف فارغ أو لا يحتوي بيانات.';

    final idx = <String, int>{};
    for (var i = 0; i < rows.first.length; i++) {
      final col = kHeaderMap[_norm(_cell(rows.first[i]))];
      if (col != null) idx[col] = i;
    }
    final missing = kHeaderMap.entries
        .where((e) => !idx.containsKey(e.value))
        .map((e) => e.key)
        .toList();
    if (missing.isNotEmpty) {
      throw 'أعمدة ناقصة في الملف: ${missing.join('، ')}';
    }

    String get(List<Data?> r, String col) {
      final i = idx[col]!;
      return i < r.length ? _cell(r[i]) : '';
    }

    double num_(String s) => double.tryParse(s) ?? 0;
    String clean(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim();

    final out = <Map<String, Object?>>[];
    final seen = <String>{};
    for (var n = 1; n < rows.length; n++) {
      final r = rows[n];
      final num = get(r, 'course_num').trim();
      final sid = get(r, 'student_id').trim();
      if (num.isEmpty || sid.isEmpty) continue;
      if (!seen.add('$sid|$num')) continue; // تجاهل التكرار
      final sem = num_(get(r, 'sem_reg_crd'));
      final cum = num_(get(r, 'cum_pass_crd'));
      out.add({
        'course_num': num,
        'course_name': clean(get(r, 'course_name')),
        'student_id': sid,
        'student_name': clean(get(r, 'student_name')),
        'class_rank': clean(get(r, 'class_rank')),
        'cr': num_(get(r, 'cr')),
        'sem_reg_crd': sem,
        'cum_pass_crd': cum,
        'cum_gpa': double.parse(num_(get(r, 'cum_gpa')).toStringAsFixed(2)),
        'last_major': clean(get(r, 'last_major')),
        'total_hours': sem + cum,
      });
    }
    if (out.isEmpty) throw 'لم يُعثر على صفوف صالحة في الملف.';
    return out;
  }

  static Future<void> _load(DatabaseExecutor txn, List<Map<String, Object?>> data) async {
    await txn.delete('student_data');
    final b = txn.batch();
    for (final r in data) {
      b.insert('student_data', r);
    }
    await b.commit(noResult: true);
  }

  /// استيراد ملف جديد وتفعيله. كل شيء داخل معاملة واحدة: إما ينجح كله أو لا يتغير شيء.
  static Future<ImportResult> importFile(
      String src, String year, String semester) async {
    year = year.trim();
    semester = semester.trim();
    if (year.isEmpty || semester.isEmpty) {
      throw 'السنة الدراسية والفصل مطلوبان.';
    }
    final name = p.basename(src);
    final dup = await AppDb.db.query('excel_files',
        where: 'file_name=? AND academic_year=? AND semester=?',
        whereArgs: [name, year, semester]);
    if (dup.isNotEmpty) throw 'هذا الملف مستورد مسبقًا لنفس السنة والفصل.';

    final data = parse(src); // يفشل هنا قبل أي تغيير
    await AppDb.backup('before_import');
    final stored = p.join(
        AppDb.uploadsDir, '${DateTime.now().millisecondsSinceEpoch}_$name');
    await File(src).copy(stored);

    try {
      await AppDb.db.transaction((txn) async {
        await _load(txn, data);
        await txn.update('excel_files', {'is_active': 0});
        await txn.insert('excel_files', {
          'file_name': name,
          'file_path': stored,
          'academic_year': year,
          'semester': semester,
          'is_active': 1,
        });
      });
    } catch (e) {
      await File(stored).delete().catchError((_) => File(stored));
      rethrow;
    }
    final major = await _detectMajor();
    await Logic.recompute();
    return ImportResult(data.length, major);
  }

  /// تفعيل ملف سبق استيراده.
  static Future<ImportResult> activate(int id) async {
    final r = await AppDb.db.query('excel_files', where: 'id=?', whereArgs: [id]);
    if (r.isEmpty) throw 'لم يتم العثور على الملف.';
    final path = r.first['file_path'] as String;
    if (!File(path).existsSync()) {
      throw 'ملف المصدر غير موجود على الجهاز. احذف السجل واستورده من جديد.';
    }
    final data = parse(path);
    await AppDb.backup('before_activate');
    await AppDb.db.transaction((txn) async {
      await _load(txn, data);
      await txn.update('excel_files', {'is_active': 0});
      await txn.update('excel_files', {'is_active': 1},
          where: 'id=?', whereArgs: [id]);
    });
    final major = await _detectMajor();
    await Logic.recompute();
    return ImportResult(data.length, major);
  }

  /// حذف ملف. إن كان نشطًا تُحذف البيانات المبنية منه معًا.
  static Future<void> delete(int id) async {
    final r = await AppDb.db.query('excel_files', where: 'id=?', whereArgs: [id]);
    if (r.isEmpty) return;
    final active = (r.first['is_active'] as int) == 1;
    final path = r.first['file_path'] as String;
    await AppDb.backup('before_delete');
    await AppDb.db.transaction((txn) async {
      await txn.delete('excel_files', where: 'id=?', whereArgs: [id]);
      if (active) {
        await txn.delete('student_data');
        await txn.delete('course_data');
        await txn.delete('course_data_shared');
      }
    });
    final f = File(path);
    if (f.existsSync()) f.deleteSync();
  }

  /// أول استيراد فقط: الاختصاص الأكثر تكرارًا يصبح المعتمد. بعدها يحدده المستخدم من الإعدادات.
  static Future<String> _detectMajor() async {
    final cur = await AppDb.getSetting('major');
    if (cur != null && cur.trim().isNotEmpty) return cur;
    final r = await AppDb.db.rawQuery(
        'SELECT last_major m, COUNT(*) c FROM student_data GROUP BY last_major ORDER BY c DESC LIMIT 1');
    final m = r.isEmpty ? Logic.defaultMajor : (r.first['m'] as String);
    await AppDb.setSetting('major', m);
    return m;
  }
}
