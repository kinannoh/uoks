import 'package:sqflite_common_ffi/sqflite_ffi.dart' show ConflictAlgorithm;

import 'db.dart';

/// شرط "الطالب فعلي في المقرر" حسب نوع المتطلب السابق (r = course_requirements, s = student_data).
///  - لا يوجد متطلب: الجميع.
///  - النوع 1: لم يسجّل الطالب أي مقرر من b1..b3 في الملف (الملف = المتبقي فقط).
///  - النوع 2: الساعات المنجزة + المسجلة >= b1.
///  - النوع 3: الساعات >= b2 ولم يسجّل المقرر b1.
// ===== SQL-BEGIN =====
const String kOkExpr = '''
(
  r.course_num IS NULL
  OR (r.req_type = 1 AND NOT EXISTS (
        SELECT 1 FROM student_data p
        WHERE p.student_id = s.student_id
          AND p.course_num IN (r.b1, r.b2, r.b3)))
  OR (r.req_type = 2 AND s.total_hours >= CAST(r.b1 AS REAL))
  OR (r.req_type = 3 AND s.total_hours >= CAST(r.b2 AS REAL)
        AND NOT EXISTS (
          SELECT 1 FROM student_data p
          WHERE p.student_id = s.student_id AND p.course_num = r.b1))
)''';

/// {TABLE} = course_data | course_data_shared ، {EXTRA} = شرط إضافي (للمشتركة)
const String kRebuildTemplate = '''
INSERT INTO {TABLE} (course_num, course_name, total_students, actual_students)
SELECT s.course_num,
       MIN(s.course_name),
       COUNT(DISTINCT s.student_id),
       COUNT(DISTINCT CASE WHEN {OK} THEN s.student_id END)
FROM student_data s
LEFT JOIN course_requirements r ON r.course_num = s.course_num
WHERE (? IS NULL OR LOWER(TRIM(s.last_major)) = LOWER(TRIM(?))) {EXTRA}
GROUP BY s.course_num''';

const String kStudentsTemplate = '''
SELECT DISTINCT s.student_id, s.student_name, s.class_rank, s.last_major, s.total_hours
FROM student_data s
LEFT JOIN course_requirements r ON r.course_num = s.course_num
WHERE s.course_num = ? AND (? IS NULL OR LOWER(TRIM(s.last_major)) = LOWER(TRIM(?))) AND {OK}
ORDER BY s.student_name''';

const String kGraduatesSql = '''
SELECT student_id,
       MIN(student_name) AS student_name,
       MAX(total_hours) AS total_hours,
       SUM(COALESCE(cr, 0)) AS remaining_credit,
       GROUP_CONCAT(course_num || ' - ' || COALESCE(course_name, '') || ' - ' || COALESCE(cr, 0) || ' س', ' | ') AS remaining_courses
FROM student_data
WHERE total_hours >= ? AND (? IS NULL OR LOWER(TRIM(last_major)) = LOWER(TRIM(?)))
GROUP BY student_id
ORDER BY student_name''';
/// مقررات الجدول مع الفصل والمستوى من خطة الاختصاص (إن وُجدت).
const String kCoursesTemplate = '''
SELECT d.*, p.semester AS semester, p.level AS level
FROM {TABLE} d
LEFT JOIN course_plan p ON p.major_key = ? AND p.course_num = d.course_num
WHERE d.course_num LIKE ? OR d.course_name LIKE ?
ORDER BY d.course_num''';
// ===== SQL-END =====

class Logic {
  static const defaultMajor = 'BS in IT Engineering';

  static Future<String> major() async =>
      (await AppDb.getSetting('major')) ?? defaultMajor;

  /// إعادة حساب جدولي المقررات (الاختصاص + المشتركة) داخل معاملة واحدة.
  static Future<void> recompute() async {
    final m = await major();
    await AppDb.db.transaction((txn) async {
      await txn.delete('course_data');
      await txn.delete('course_data_shared');
      await txn.rawInsert(
        kRebuildTemplate
            .replaceAll('{TABLE}', 'course_data')
            .replaceAll('{OK}', kOkExpr)
            .replaceAll('{EXTRA}', ''),
        [m, m],
      );
      await txn.rawInsert(
        kRebuildTemplate
            .replaceAll('{TABLE}', 'course_data_shared')
            .replaceAll('{OK}', kOkExpr)
            .replaceAll('{EXTRA}',
                'AND s.course_num IN (SELECT course_num FROM course_shared)'),
        [null, null],
      );
    });
  }

  /// مفتاح خطة الاختصاص: أي اختصاص فيه الكلمة IT (مثل "BS in IT Engineering") يعطي 'it'.
  static String planKey(String major) {
    final m = major.trim().toLowerCase();
    return RegExp(r'\bit\b').hasMatch(m) ? 'it' : m;
  }

  /// هل توجد خطة (فصل ومستوى) للاختصاص المعتمد؟
  static Future<bool> hasPlan() async {
    final key = planKey(await major());
    final r = await AppDb.db.rawQuery(
        'SELECT COUNT(*) AS c FROM course_plan WHERE major_key = ?', [key]);
    return ((r.first['c'] as int?) ?? 0) > 0;
  }

  /// يحفظ (أو يعدّل) الفصل والمستوى لمقرر ضمن خطة الاختصاص المعتمد.
  static Future<void> savePlan(String courseNum, int semester, int level) async {
    if (semester < 1 || semester > 3) throw 'الفصل يجب أن يكون 1 أو 2 أو 3';
    if (level < 1 || level > 20) throw 'المستوى يجب أن يكون بين 1 و20';
    final key = planKey(await major());
    await AppDb.db.insert(
      'course_plan',
      {
        'major_key': key,
        'course_num': courseNum.trim(),
        'semester': semester,
        'level': level,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// يحذف الفصل والمستوى لمقرر من خطة الاختصاص المعتمد.
  static Future<void> deletePlan(String courseNum) async {
    final key = planKey(await major());
    await AppDb.db.delete('course_plan',
        where: 'major_key = ? AND course_num = ?',
        whereArgs: [key, courseNum.trim()]);
  }

  static Future<List<Map<String, Object?>>> courses(
      {required bool shared, String query = ''}) async {
    final t = shared ? 'course_data_shared' : 'course_data';
    final q = '%${query.trim()}%';
    final key = planKey(await major());
    return AppDb.db
        .rawQuery(kCoursesTemplate.replaceAll('{TABLE}', t), [key, q, q]);
  }

  /// طلاب المقرر مع السنة الدراسية. إن حُددت حدود الترفيع للاختصاص المعتمد
  /// تُحسب السنة من الساعات الكلية (لطلاب هذا الاختصاص)، وإلا تؤخذ من الملف.
  static Future<List<Map<String, Object?>>> students(String courseNum,
      {required bool actualOnly, required bool shared}) async {
    final am = await major();
    final m = shared ? null : am;
    final sql = kStudentsTemplate.replaceAll('{OK}', actualOnly ? kOkExpr : '1');
    final raw = await AppDb.db.rawQuery(sql, [courseNum, m, m]);
    final t = await yearThresholds(am);
    final amKey = am.trim().toLowerCase();
    return [
      for (final r in raw) {...r, ..._yearFields(r, t, amKey)},
    ];
  }

  static Map<String, Object?> _yearFields(
      Map<String, Object?> r, List<int> t, String amKey) {
    final same = '${r['last_major'] ?? ''}'.trim().toLowerCase() == amKey;
    if (t.isNotEmpty && same) {
      final n = yearFromHours((r['total_hours'] as num?)?.toDouble() ?? 0, t);
      return {'year_no': n, 'year_label': yearName(n)};
    }
    return {
      'year_no': yearNum(r['class_rank']),
      'year_label': yearLabel(r['class_rank']),
    };
  }

  // ---- حدود الترفيع (لكل اختصاص) ----
  static String _yearsKey(String m) => 'years:${m.trim().toLowerCase()}';

  /// t[0] = أقل ساعات للسنة الثانية، t[1] للثالثة... (السنة الأولى تبدأ من 0).
  static Future<List<int>> yearThresholds([String? m]) async {
    m ??= await major();
    final v = await AppDb.getSetting(_yearsKey(m));
    if (v == null || v.trim().isEmpty) return [];
    return v
        .split(',')
        .map((e) => int.tryParse(e.trim()))
        .whereType<int>()
        .toList();
  }

  /// قائمة فارغة = إلغاء الحدود (تعود السنة من الملف). يرمي رسالة عربية عند الخطأ.
  static Future<void> saveYearThresholds(String m, List<int> t) async {
    for (var i = 0; i < t.length; i++) {
      if (t[i] <= 0) throw 'عدد الساعات يجب أن يكون أكبر من صفر';
      if (i > 0 && t[i] <= t[i - 1]) {
        throw 'يجب أن تزيد الساعات من سنة إلى التي تليها';
      }
    }
    await AppDb.setSetting(_yearsKey(m), t.join(','));
  }

  static Future<List<Map<String, Object?>>> graduates(int minHours) async {
    final m = await major();
    return AppDb.db.rawQuery(kGraduatesSql, [minHours, m, m]);
  }

  /// عدد الطلاب المختلفين الذين اختصاصهم يطابق النص (دون حساسية لحالة الأحرف).
  static Future<int> majorCount(String m) async {
    final r = await AppDb.db.rawQuery(
        'SELECT COUNT(DISTINCT student_id) AS c FROM student_data WHERE LOWER(TRIM(last_major)) = LOWER(TRIM(?))',
        [m]);
    return (r.first['c'] as int?) ?? 0;
  }

  /// الاختصاصات الموجودة في الملف الحالي مع عدد طلاب كل منها.
  static Future<List<Map<String, Object?>>> majorsWithCount() =>
      AppDb.db.rawQuery(
          "SELECT last_major AS m, COUNT(DISTINCT student_id) AS c FROM student_data WHERE last_major IS NOT NULL AND last_major <> '' GROUP BY last_major ORDER BY c DESC");

  // ---- المتطلبات ----
  static Future<List<Map<String, Object?>>> requirements() =>
      AppDb.db.query('course_requirements', orderBy: 'course_num');

  /// يرمي استثناء برسالة عربية عند خطأ في المدخلات.
  static Future<void> saveRequirement(
      {int? id,
      required String courseNum,
      required int type,
      String b1 = '',
      String b2 = '',
      String b3 = ''}) async {
    courseNum = courseNum.trim();
    b1 = b1.trim();
    b2 = b2.trim();
    b3 = b3.trim();
    if (courseNum.isEmpty) throw 'رمز المقرر مطلوب';
    if (type == 1 && b1.isEmpty) throw 'أدخل مقررًا سابقًا واحدًا على الأقل';
    if (type == 2 && int.tryParse(b1) == null) {
      throw 'عدد الساعات يجب أن يكون رقمًا';
    }
    if (type == 3) {
      if (b1.isEmpty) throw 'أدخل رمز المقرر السابق';
      if (int.tryParse(b2) == null) throw 'عدد الساعات يجب أن يكون رقمًا';
    }
    final row = {
      'course_num': courseNum,
      'req_type': type,
      'b1': b1.isEmpty ? null : b1,
      'b2': b2.isEmpty ? null : b2,
      'b3': b3.isEmpty ? null : b3,
    };
    try {
      if (id == null) {
        await AppDb.db.insert('course_requirements', row);
      } else {
        await AppDb.db
            .update('course_requirements', row, where: 'id=?', whereArgs: [id]);
      }
    } catch (e) {
      if (e.toString().contains('UNIQUE')) {
        throw 'المقرر $courseNum له متطلب مسجّل مسبقًا';
      }
      rethrow;
    }
    await recompute();
  }

  static Future<void> deleteRequirement(int id) async {
    await AppDb.db
        .delete('course_requirements', where: 'id=?', whereArgs: [id]);
    await recompute();
  }

  // ---- المقررات المشتركة ----
  static Future<List<Map<String, Object?>>> sharedList() =>
      AppDb.db.query('course_shared', orderBy: 'course_num');

  static Future<void> addShared(String num, String name) async {
    num = num.trim();
    if (num.isEmpty) throw 'رمز المقرر مطلوب';
    if (name.trim().isEmpty) {
      final r = await AppDb.db.rawQuery(
          'SELECT course_name FROM student_data WHERE course_num=? LIMIT 1',
          [num]);
      if (r.isNotEmpty) name = (r.first['course_name'] ?? '') as String;
    }
    try {
      await AppDb.db
          .insert('course_shared', {'course_num': num, 'course_name': name.trim()});
    } catch (e) {
      if (e.toString().contains('UNIQUE')) throw 'المقرر $num موجود مسبقًا';
      rethrow;
    }
    await recompute();
  }

  static Future<void> deleteShared(int id) async {
    await AppDb.db.delete('course_shared', where: 'id=?', whereArgs: [id]);
    await recompute();
  }
}

String fmtNum(Object? v) {
  if (v == null) return '';
  if (v is num) {
    return v == v.truncate() ? v.truncate().toString() : v.toStringAsFixed(2);
  }
  return v.toString();
}


const _yearNames = {
  1: 'الأولى',
  2: 'الثانية',
  3: 'الثالثة',
  4: 'الرابعة',
  5: 'الخامسة',
  6: 'السادسة',
};

/// رقم السنة من نص مثل "Year 3" (999 إن لم يوجد رقم).
int yearNum(Object? rank) {
  final m = RegExp(r'\d+').firstMatch('${rank ?? ''}');
  return m == null ? 999 : int.parse(m.group(0)!);
}

String yearLabel(Object? rank) {
  final n = yearNum(rank);
  if (n == 999) return '${rank ?? ''}'.trim().isEmpty ? 'غير محدد' : '$rank';
  return 'السنة ${_yearNames[n] ?? n}';
}

String yearName(int n) => 'السنة ${_yearNames[n] ?? n}';

/// السنة الدراسية من الساعات الكلية وحدود الترفيع t.
int yearFromHours(double hours, List<int> t) {
  var year = 1;
  for (var i = 0; i < t.length; i++) {
    if (hours >= t[i]) year = i + 2;
  }
  return year;
}

/// السنة المحسوبة للصف إن وُجدت، وإلا من عمود الملف.
int rowYear(Map<String, Object?> r) =>
    r['year_no'] is int ? r['year_no'] as int : yearNum(r['class_rank']);

String rowYearLabel(Map<String, Object?> r) =>
    (r['year_label'] as String?) ?? yearLabel(r['class_rank']);

/// ترتيب الطلاب حسب السنة ثم الاسم.
List<Map<String, Object?>> sortByYear(List<Map<String, Object?>> rows) {
  final out = [...rows];
  out.sort((a, b) {
    final y = rowYear(a).compareTo(rowYear(b));
    if (y != 0) return y;
    return '${a['student_name'] ?? ''}'.compareTo('${b['student_name'] ?? ''}');
  });
  return out;
}

/// عدد الطلاب في كل سنة دراسية، مرتبًا من الأولى.
List<MapEntry<String, int>> yearStats(List<Map<String, Object?>> rows) {
  final count = <int, int>{};
  final label = <int, String>{};
  for (final r in rows) {
    final n = rowYear(r);
    count[n] = (count[n] ?? 0) + 1;
    label[n] = rowYearLabel(r);
  }
  final keys = count.keys.toList()..sort();
  return [for (final k in keys) MapEntry(label[k]!, count[k]!)];
}
